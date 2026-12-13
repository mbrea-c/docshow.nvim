local api = vim.api
local uv = vim.uv
local render = require("docshow.render")
local paper = require("fibrous.typeset.paper")
local M = {}

function M.path(name)
  if name == "" then return nil end
  name = vim.fs.normalize(vim.fs.abspath(name))
  return uv.fs_realpath(name) or name
end

local function in_root(path, root)
  return path and vim.startswith(path, root == "/" and root or root .. "/")
end

local function from_cwd(path, cwd)
  path = vim.fs.normalize(path)
  return M.path(path:sub(1, 1) == "/" and path or vim.fs.joinpath(cwd, path))
end

function M.project(buf, cwd, entry, root)
  entry = entry and from_cwd(entry, cwd) or M.path(api.nvim_buf_get_name(buf))
  assert(entry and entry:match("%.typ$"), "Docshow needs a named .typ entry file")
  root = root and from_cwd(root, cwd) or vim.fs.dirname(entry)
  local info = root and uv.fs_stat(root)
  assert(info and info.type == "directory", "The Typst project root must be a directory")
  assert(in_root(entry, root), "The Typst entry must be inside its project root")
  local stat = uv.fs_stat(entry)
  local loaded = vim.iter(api.nvim_list_bufs()):any(function(candidate)
    return api.nvim_buf_is_loaded(candidate) and M.path(api.nvim_buf_get_name(candidate)) == entry
  end)
  assert((stat and stat.type == "file") or loaded, "Typst entry not found: " .. entry)
  return { entry = entry, root = root, dependencies = { [entry] = true } }
end

function M.options(cols, cell, style)
  return {
    cols = cols,
    width = cols * cell.w * 2,
    editor = style.colors == "Editor" and require("docshow.viewer").editor() or nil,
    row_px = cell.h * 2,
    effects = style.colors == "Paper" and paper.settings(style.paper_effects) or nil,
  }
end

local function buffers(root)
  local named = {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" then
      local path = M.path(api.nvim_buf_get_name(buf))
      if in_root(path, root) then named[path] = buf end
    end
  end
  return named
end

local function snapshot(project)
  local overlays, versions = vim.empty_dict(), {}
  for path, buf in pairs(buffers(project.root)) do
    if vim.bo[buf].modified or (path == project.entry and not uv.fs_stat(path)) then
      local text = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
      overlays[path] = vim.bo[buf].endofline and text .. "\n" or text
      versions[path] = { buf, api.nvim_buf_get_changedtick(buf) }
    end
  end
  return overlays, versions
end

-- A dependency can be edited before the compiler first discovers its path.
local function overlays_changed(root, paths, before)
  local live = buffers(root)
  for _, name in ipairs(paths) do
    local path = M.path(name)
    local buf = live[path]
    local old = before[path]
    if old then
      if old[1] ~= buf or old[2] ~= api.nvim_buf_get_changedtick(buf) then return true end
    elseif buf and vim.bo[buf].modified then
      return true
    end
  end
  return false
end

-- Watch only paths the compiler opened, including missing imports. Watching
-- their directories also catches atomic writes and the creation of new files.
function M.watch_files(changed)
  local watches = {}
  return function(paths)
    local dirs = {}
    for path in pairs(paths or {}) do
      local dir, name = vim.fs.dirname(path), vim.fs.basename(path)
      while dir and not uv.fs_stat(dir) do
        name, dir = vim.fs.basename(dir), vim.fs.dirname(dir)
      end
      if dir then
        dirs[dir] = dirs[dir] or {}
        dirs[dir][name] = true
      end
    end
    for dir, watch in pairs(watches) do
      if dirs[dir] then
        watch.names = dirs[dir]
        dirs[dir] = nil
      else
        watch.handle:close()
        watches[dir] = nil
      end
    end
    for dir, names in pairs(dirs) do
      local handle = uv.new_fs_event()
      if handle then
        local watch = { handle = handle, names = names }
        local started = handle:start(dir, {}, vim.schedule_wrap(function(err, name)
          if watches[dir] ~= watch then return end
          if err then
            watch.handle:close()
            watches[dir] = nil
          end
          if err or not name or watch.names[name] then changed() end
        end))
        if started then watches[dir] = watch else handle:close() end
      end
    end
  end
end

local function lower_bound(items, needle, key)
  local first, last = 1, #items + 1
  while first < last do
    local mid = math.floor((first + last) / 2)
    if items[mid][key] < needle then first = mid + 1 else last = mid end
  end
  return first
end

local function nearby(items, needle, key)
  local index = lower_bound(items, needle, key)
  return items[index - 1], items[index]
end

local function closest(before, after, needle, key)
  if not before then return after end
  if not after or needle - before[key] <= after[key] - needle then return before end
  return after
end

function M.to_preview(result, path, line, current_row)
  local lines = result.by_file[path]
  if not lines then return end
  local before, after = nearby(lines, line, "line")
  local group = closest(before, after, line, "line")
  local function rendered(entry)
    local first, last = nearby(entry.occurrences, current_row, "row")
    return closest(first, last, current_row, "row").row
  end
  -- Equally near source lines should also use the closest rendered occurrence.
  local row = rendered(group)
  if before and after and line - before.line == after.line - line then
    local alternative = rendered(after)
    if math.abs(alternative - current_row) < math.abs(row - current_row) then row = alternative end
  end
  return row
end

local function page_at(result, row)
  local first, next_page = nearby(result.origins, row, "row")
  return next_page and next_page.row == row and next_page or first
end

function M.resized_row(old, result, row)
  local page = page_at(old, row)
  local origin = page and result.origins[page.index]
  if not origin then return math.min(row, result.total_rows) end
  local old_next = old.origins[page.index + 1]
  local new_next = result.origins[page.index + 1]
  local old_height = old_next and old_next.row - page.row or old.total_rows - page.row + 1
  local new_height = new_next and new_next.row - origin.row or result.total_rows - origin.row + 1
  return origin.row + math.floor((row - page.row) * new_height / old_height)
end

function M.to_source(result, row)
  local origin = page_at(result, row)
  if not origin then return end
  local items = result.by_page[origin.index] or {}
  local before, after = nearby(items, row, "row")
  return closest(before, after, row, "row")
end

local function index_anchors(result, report, manifest)
  for index, origin in ipairs(manifest.origins) do
    result.origins[index] = { row = origin.top + 1, index = index }
  end
  local canonical, per_line = {}, {}
  for _, raw in ipairs(report.anchors) do
    local file = canonical[raw.file] or M.path(raw.file)
    canonical[raw.file] = file
    local page = manifest.origins[raw.page]
    local bottom = manifest.origins[raw.page + 1]
    local row = page.top + math.floor(raw.y * page.rows_per_pt + 0.5) + 1
    row = math.min(row, bottom and bottom.top or manifest.total_rows)
    local anchor = { file = file, row = row, line = raw.line, col = raw.col }
    result.by_page[raw.page] = result.by_page[raw.page] or {}
    table.insert(result.by_page[raw.page], anchor)
    per_line[file] = per_line[file] or {}
    local lines = per_line[file]
    lines[raw.line] = lines[raw.line] or { line = raw.line, occurrences = {} }
    table.insert(lines[raw.line].occurrences, anchor)
  end
  local function row_order(a, b) return a.row < b.row end
  for _, anchors in pairs(result.by_page) do table.sort(anchors, row_order) end
  for file, lines in pairs(per_line) do
    local index = {}
    for _, line in pairs(lines) do
      table.sort(line.occurrences, row_order)
      index[#index + 1] = line
    end
    table.sort(index, function(a, b) return a.line < b.line end)
    result.by_file[file] = index
  end
end

function M.tool()
  return api.nvim_get_runtime_file("bin/docshow-typst", false)[1] or "docshow-typst"
end

function M.start(opts, done, started)
  local project, layout, reuse = opts.project, opts.layout, opts.reuse
  local dir = vim.fn.tempname()
  local job, stopped

  local function finish(result, err)
    if not result then vim.fn.delete(dir, "rf") end
    vim.schedule(function() done(result, err) end)
  end

  local function run(args, payload, callback)
    local executable = vim.fn.exepath(args[1])
    assert(executable ~= "", "Missing preview executable: " .. args[1])
    args[1] = vim.fs.abspath(executable)
    job = vim.system(args, { cwd = project.root, stdin = vim.json.encode(payload), text = true },
      vim.schedule_wrap(function(process)
        job = nil
        if stopped then return finish(nil, "Preview closed") end
        if process.code ~= 0 then
          return finish(nil, vim.trim(process.stderr or "") ~= "" and process.stderr or args[1] .. " failed")
        end
        local ok, err = pcall(function() callback(vim.json.decode(process.stdout)) end)
        if not ok then finish(nil, tostring(err)) end
      end))
  end

  local function paint(report)
    -- Very tall authored pages use row tiles to stay below the Kitty placement limit.
    local tall = report.max_aspect_ratio * layout.width / layout.row_px > 296
    run({ render.tool("inkgrain"), "paint", dir }, {
      width = layout.width, row_px = layout.row_px, cols = layout.cols,
      dynamic = tall, effects = layout.effects, editor = layout.editor, seed = project.entry,
      previous = opts.previous,
    }, function(manifest)
      local result = {
        dir = dir, pages = {}, cols = layout.cols, heights = manifest.heights,
        offsets = manifest.offsets, total_rows = manifest.total_rows,
        px = { w = layout.width, h = manifest.pixel_height },
        vectors = manifest.vectors, bytes = manifest.bytes, report = report,
        by_file = {}, by_page = {}, origins = {},
      }
      for i = 1, #manifest.heights do result.pages[i] = dir .. "/page-" .. i .. ".png" end
      index_anchors(result, report, manifest)
      finish(result)
    end)
  end

  vim.schedule(function()
    if stopped then return finish(nil, "Preview closed") end
    started()
    local ok, err = pcall(function()
      assert(vim.fn.mkdir(dir, "p", 448) == 1, "Could not create preview directory")
      if reuse then
        for i = 1, reuse.vectors do
          local sheet = "/sheet-" .. i .. ".svg"
          assert(uv.fs_link(reuse.dir .. sheet, dir .. sheet))
        end
        return paint(reuse.report)
      end
      assert(vim.fn.executable(M.tool()) == 1, "Install docshow-typst to preview Typst files")
      local overlays, versions = snapshot(project)
      run({ M.tool(), dir }, { entry = project.entry, root = project.root, overlays = overlays }, function(report)
        opts.on_dependencies(report.dependencies, report.error ~= nil)
        if not opts.is_current() then return finish(nil) end
        if overlays_changed(project.root, report.dependencies, versions) then
          opts.on_source_change()
          return finish(nil)
        end
        if report.error then return finish(nil, report.error) end
        paint(report)
      end)
    end)
    if not ok then finish(nil, tostring(err)) end
  end)
  return function()
    stopped = true
    if job then pcall(job.kill, job, 15) end
  end
end

return M
