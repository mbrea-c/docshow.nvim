local api = vim.api
local image = require("fibrous.image")
local mount = require("fibrous.inline.mount")
local render = require("docshow.render")
local typst = require("docshow.typst")
local pages = require("docshow.pages")
local view = require("docshow.view")
local viewer = require("docshow.viewer")
local config = require("docshow.config")
local settings = require("docshow.settings")
local M = { setup = config.setup }
local sessions = {}
local page_buffers = {}

-- Buffer callbacks stay installed until Neovim unloads the source. Keep one
-- subscription per buffer and drop its reference to a preview as soon as it closes.
local sources = {}
local function watch_source(session, buf)
  local previews = sources[buf]
  if not previews then
    previews = {}
    sources[buf] = previews
    local function changed()
      for preview in pairs(previews) do
        preview.source_changed()
      end
    end
    api.nvim_buf_attach(buf, false, {
      on_lines = changed,
      on_reload = changed,
      on_detach = function()
        sources[buf] = nil
        for preview in pairs(previews) do
          if preview.source_detached then
            vim.schedule(function() preview.source_detached(buf) end)
          else
            vim.schedule(preview.close)
          end
        end
      end,
    })
  end
  previews[session] = true
  return function()
    previews[session] = nil
  end
end

function M.current()
  local win = api.nvim_get_current_win()
  while win and win ~= 0 do
    local session = require("docshow.pdf").current(win) or sessions[win] or page_buffers[api.nvim_win_get_buf(win)]
    if session then
      return session
    end
    win = vim.w[win].fibrous_anchor or api.nvim_win_get_config(win).win
  end
end

local function open(format, entry, root)
  local source = api.nvim_get_current_win()
  local srcbuf = api.nvim_win_get_buf(source)
  local cwd = api.nvim_win_call(source, vim.fn.getcwd)
  if not format then
    format = api.nvim_buf_get_name(srcbuf):match("%.typ$") and "typst" or "markdown"
  end
  local project = format == "typst" and typst.project(srcbuf, cwd, entry, root) or nil
  vim.cmd("rightbelow vnew")
  local pane = api.nvim_get_current_win()
  local backing = api.nvim_win_get_buf(pane)
  vim.bo[backing].buftype = "nofile"
  vim.bo[backing].bufhidden = "hide"
  vim.bo[backing].swapfile = false
  vim.bo[backing].buflisted = false
  local body = api.nvim_create_buf(false, true)
  vim.bo[body].modifiable = false
  local defaults = config.defaults()
  local s = {
    source = source,
    buf = srcbuf,
    pane = pane,
    body = body,
    cwd = cwd,
    project = project,
    source_revision = project and 0 or nil,
    lock = defaults.lock_scrolling,
    paper = defaults.paper,
    style = defaults.style,
    status = "Waiting to render",
    visible = {},
    revision = 0,
    timer = assert(vim.uv.new_timer()),
  }
  if project and s.style.colors ~= "Paper" then s.style.colors = "Original" end
  viewer.init(s, {
    source = true, typography = not project, papers = not project and config.papers or nil,
    colors = project and config.authored_colors or config.colors,
  })
  local group = api.nvim_create_augroup("DocshowPreview" .. source, { clear = true })
  sessions[source], sessions[pane], page_buffers[body] = s, s, s

  function s.redraw()
    if s.closed or not api.nvim_win_is_valid(pane) then
      return
    end
    s.center = s.paper ~= "Dynamic" or project ~= nil
    s.unsupported = image.provider().provider ~= "kitty"
    if s.app then
      s.app.set_props({ session = s })
      viewer.draw(s)
    end
  end

  -- WinScrolled reports input and programmatic scrolls asynchronously. Remember the
  -- actual destination topline so its follow-up event cannot drive the other pane back.
  local expected = {}
  local leader = source
  local function scroll_to(win, line, anchor)
    local info = vim.fn.getwininfo(win)[1]
    local buf = api.nvim_win_get_buf(win)
    line = math.min(line, api.nvim_buf_line_count(buf))
    if not anchor and line == info.topline then return end
    expected[win] = api.nvim_win_call(win, function()
      local v = vim.fn.winsaveview()
      -- Move the editing cursor only if needed to keep the requested viewport.
      v.lnum = anchor and line or math.max(line, math.min(v.lnum, line + info.height - 1))
      if anchor then
        local text = api.nvim_buf_get_lines(buf, line - 1, line, false)[1]
        v.col = math.min(anchor.col - 1, #text)
        v.coladd = 0
      end
      v.topline, v.skipcol, v.topfill = line, 0, 0
      vim.fn.winrestview(v)
      -- line("w0") validates the restored view, including scrolloff and wraps.
      return vim.fn.line("w0")
    end)
  end

  local function source_path()
    return typst.path(api.nvim_buf_get_name(api.nvim_win_get_buf(source)))
  end

  function s.sync(driver)
    local body_win = s.body_win
    if
      not s.lock
      or not s.result
      or s.closed
      or not body_win
      or not api.nvim_win_is_valid(body_win)
      or not api.nvim_win_is_valid(source)
    then
      return
    end
    if driver then
      leader = driver
    end
    driver = leader == body_win and body_win or source
    local target, line
    local top = vim.fn.getwininfo(driver)[1].topline
    if project and driver == body_win then
      local anchor = typst.to_source(s.result, top)
      if anchor and anchor.file == source_path() then target, line = source, anchor.line end
    elseif project then
      local current_top = vim.fn.getwininfo(body_win)[1].topline
      target, line = body_win, typst.to_preview(s.result, source_path(), top, current_top)
    elseif driver == body_win then
      target, line = source, render.line(s.result, top)
    else
      target, line = body_win, render.row(s.result, top)
    end
    if line then scroll_to(target, line) end
  end

  function s.scroll(line)
    if not s.body_win then return end
    leader = s.body_win
    scroll_to(s.body_win, math.max(1, line))
    viewer.draw(s)
    s.sync()
  end

  if not project then
    function s.jump_source()
      if not s.result or not s.body_win then return end
      local row = vim.fn.getwininfo(s.body_win)[1].topline
      local line = math.min(api.nvim_buf_line_count(srcbuf), math.max(1, render.line(s.result, row)))
      api.nvim_set_current_win(source)
      api.nvim_win_set_cursor(source, { line, 0 })
    end
  else
    function s.jump_source()
      if not s.result or not s.body_win then return end
      local row = vim.fn.getwininfo(s.body_win)[1].topline
      if api.nvim_get_current_win() == s.body_win then row = api.nvim_win_get_cursor(s.body_win)[1] end
      local anchor = typst.to_source(s.result, row)
      if not anchor then
        vim.notify("No source location for this Typst page", vim.log.levels.INFO)
        return
      end
      local buf = vim.fn.bufadd(anchor.file)
      s.source_buf = buf
      api.nvim_win_call(source, function()
        vim.cmd.buffer({ args = { tostring(buf) }, mods = { hide = true } })
      end)
      api.nvim_set_current_win(source)
      leader = s.body_win
      scroll_to(source, anchor.line, anchor)
    end
  end

  local function scrolled(win)
    local change = win and vim.v.event[tostring(win)]
    if not change or change.topline == 0 or not api.nvim_win_is_valid(win) then
      return false
    end
    local echo = expected[win] ~= nil and expected[win] == vim.fn.getwininfo(win)[1].topline
    expected[win] = nil
    return not echo
  end

  local function layout()
    local cell = image.cell_px()
    local aspect = project and s.result and s.result.report.max_aspect_ratio
      or ({ A4 = 297/210, A5 = 210/148, Letter = 11/8.5 })[s.paper]
    local width = viewer.width(s, cell, aspect)
    if project then return typst.options(width, cell, s.style) end
    local style = s.style
    if viewer.dynamic(s) and s.zoom ~= 100 then
      style = vim.tbl_extend("force", style, { font_size = (style.font_size or cell.h * 0.6) * s.zoom / 100 })
    end
    return render.options(width, cell, s.paper, style)
  end
  local function start()
    if s.closed or s.running or not api.nvim_win_is_valid(pane) then
      return
    end
    if not project and not api.nvim_buf_is_valid(srcbuf) then
      return
    end
    s.due = false
    if image.provider().provider ~= "kitty" then
      s.status = "Waiting for image support"
      s.redraw()
      return
    end
    local rev, source_rev = s.revision, s.source_revision
    local started = vim.uv.hrtime()
    s.layout = layout()
    local geometry = vim.deepcopy(s.layout)
    geometry.effects = nil
    local opts, launch, line_count
    local old = s.result
    if project then
      launch = typst.start
      opts = {
        project = project,
        layout = s.layout,
        reuse = old and old.source_revision == source_rev and old or nil,
        previous = old and old.dir,
        is_current = function() return not s.closed and rev == s.revision end,
        on_source_change = s.source_changed,
        on_dependencies = function(paths, failed)
          if s.source_revision == source_rev then s.set_dependencies(paths, failed) end
        end,
      }
    else
      launch = render.start
      local lines = api.nvim_buf_get_lines(srcbuf, 0, -1, false)
      line_count = #lines
      local name = api.nvim_buf_get_name(srcbuf)
      local directory = name ~= "" and vim.fs.dirname(name) or cwd
      local text = table.concat(lines, "\n") .. "\n"
      local seed = name ~= "" and name or tostring(srcbuf)
      local same_geometry = old and vim.deep_equal(old.geometry, geometry)
      local same_effects = old and vim.deep_equal(s.layout.effects, old.effects)
      local reuse = same_geometry and not same_effects and old.source_text == text
        and old.base_dir == directory and old or nil
      opts = {
        text = text, cwd = directory, layout = s.layout, reuse = reuse,
        previous = not reuse and s.layout.effects and not s.layout.dynamic and same_geometry
          and same_effects and old.seed == seed and old.dir or nil,
        allow_raw = true, remote_images = defaults.remote_images, seed = seed,
      }
    end
    s.running, s.status = true, "Queued"
    s.redraw()
    s.cancel = launch(
      opts,
      function(result, err)
        s.running, s.cancel = false, nil
        if s.closed or rev ~= s.revision then
          if result then
            vim.fn.delete(result.dir, "rf")
          end
          if not s.closed and s.due then
            start()
          end
          return
        end
        s.error = err
        if result then
          result.source_text, result.geometry, result.base_dir = opts.text, geometry, opts.cwd
          result.seed, result.effects, result.lines = opts.seed, s.layout.effects, line_count
          result.source_revision = source_rev
          local row
          if old and (project or leader == s.body_win or not s.lock) and not vim.deep_equal(old.geometry, geometry)
              and s.body_win and api.nvim_win_is_valid(s.body_win) then
            local top = vim.fn.getwininfo(s.body_win)[1].topline
            row = project and typst.resized_row(old, result, top) or render.row(result, render.line(old, top))
          end
          s.result = result
          if row then
            viewer.draw(s)
            scroll_to(s.body_win, row)
          end
          local count = project and result.vectors or #result.pages
          s.status = ("%d %s · %d ms"):format(
            count,
            count == 1 and "page" or "pages",
            math.floor((vim.uv.hrtime() - started) / 1e6)
          )
        end
        s.redraw()
        if result then
          s.sync()
          viewer.draw(s)
        end
        if result and old then
          vim.fn.delete(old.dir, "rf")
        end
      end,
      function()
        started = vim.uv.hrtime()
        if not s.closed and rev == s.revision then
          s.status = "Rendering…"
          s.redraw()
        end
      end
    )
  end
  function s.request()
    if s.closed then
      return
    end
    s.revision = s.revision + 1
    s.due = false
    local requested = s.revision
    s.timer:start(
      200,
      0,
      vim.schedule_wrap(function()
        if s.closed or requested ~= s.revision then
          return
        end
        s.due = true
        start()
      end)
    )
  end

  function s.source_changed()
    if project then s.source_revision = s.source_revision + 1 end
    s.request()
  end

  function s.close()
    if s.closed then
      return
    end
    s.closed = true
    if s.popup then
      s.popup.unmount()
    end
    sessions[source], sessions[pane], page_buffers[body] = nil, nil, nil
    s.timer:stop()
    s.timer:close()
    api.nvim_del_augroup_by_id(group)
    s.unwatch()
    if s.unsubscribe then
      s.unsubscribe()
    end
    if s.cancel then
      s.cancel()
    end
    pages.clear(s)
    if s.result then
      vim.fn.delete(s.result.dir, "rf")
    end
    if s.app then
      s.app.unmount()
    end
    if api.nvim_win_is_valid(pane) and api.nvim_win_get_buf(pane) == backing then
      pcall(api.nvim_win_close, pane, true)
    end
    if api.nvim_buf_is_valid(backing) then
      api.nvim_buf_delete(backing, { force = true })
    end
    if api.nvim_buf_is_valid(body) then
      api.nvim_buf_delete(body, { force = true })
    end
  end
  function s.open_settings()
    if s.popup then
      s.popup.focus()
      return
    end
    s.popup = settings.open(s, function()
      sessions[s.popup.winid] = nil
      s.popup = nil
    end)
    sessions[s.popup.winid] = s
  end
  s.diagnostics = function()
    view.diagnostics(s)
  end
  s.redraw()
  s.app = mount.buffer(view.component, { session = s }, {
    winid = pane,
    mode = "fixed",
    on_unmount = function()
      vim.schedule(s.close)
    end,
  })
  viewer.bind(s)
  s.unsubscribe = image.on_change(function()
    if s.closed then
      return
    end
    s.redraw()
    s.request()
  end)

  local function event(names, opts)
    opts.group = group
    api.nvim_create_autocmd(names, opts)
  end
  if project then
    local watched = {}
    local watch_files = typst.watch_files(s.source_changed)
    local function update_buffers()
      for buf, remove in pairs(watched) do
        if not api.nvim_buf_is_loaded(buf) or not project.dependencies[typst.path(api.nvim_buf_get_name(buf))] then
          remove()
          watched[buf] = nil
        end
      end
      for _, buf in ipairs(api.nvim_list_bufs()) do
        if not watched[buf] and api.nvim_buf_is_loaded(buf)
            and project.dependencies[typst.path(api.nvim_buf_get_name(buf))] then
          watched[buf] = watch_source(s, buf)
        end
      end
    end

    function s.set_dependencies(paths, failed)
      local dependencies = failed and project.dependencies or { [project.entry] = true }
      for _, path in ipairs(paths) do
        dependencies[path] = true
        dependencies[typst.path(path)] = true
      end
      project.dependencies = dependencies
      watch_files(dependencies)
      update_buffers()
    end

    function s.source_detached(buf)
      if not s.closed and watched[buf] then
        watched[buf] = nil
        s.source_changed()
      end
    end

    s.unwatch = function()
      for _, remove in pairs(watched) do remove() end
      watch_files(nil)
    end
    s.source_buf = srcbuf
    s.set_dependencies({}, false)

    event({ "BufEnter", "BufWinEnter", "BufReadPost" }, {
      callback = function(ev)
        vim.schedule(function()
          if s.closed or not api.nvim_win_is_valid(source) then return end
          local buf = api.nvim_win_get_buf(source)
          if ev.buf == buf or (api.nvim_buf_is_valid(ev.buf)
              and project.dependencies[typst.path(api.nvim_buf_get_name(ev.buf))]) then
            update_buffers()
          end
          if buf ~= s.source_buf then
            s.source_buf = buf
            s.sync(source)
          end
        end)
      end,
    })
    event({ "BufFilePost", "BufWritePost" }, {
      callback = function(ev)
        if watched[ev.buf] or project.dependencies[typst.path(api.nvim_buf_get_name(ev.buf))] then
          update_buffers()
          s.source_changed()
        end
      end,
    })
  else
    s.unwatch = watch_source(s, srcbuf)
    event("BufFilePost", { buffer = srcbuf, callback = s.request })
    event("BufWinLeave", {
      buffer = srcbuf,
      callback = function()
        vim.schedule(function()
          if not s.closed and (not api.nvim_win_is_valid(source) or api.nvim_win_get_buf(source) ~= srcbuf) then
            s.close()
          end
        end)
      end,
    })
  end
  event("WinClosed", {
    pattern = tostring(source),
    callback = function()
      vim.schedule(s.close)
    end,
  })
  -- Finish the scroll notification before moving the follower. In a burst only
  -- the latest driver and its current viewport matter, including on wheel reversal.
  local scroll_queued, sync_due = false, false
  local function flush_scroll()
    scroll_queued = false
    if s.closed then
      return
    end
    if sync_due then
      sync_due = false
      s.sync()
    end
    viewer.draw(s)
  end
  event("WinScrolled", {
    callback = function(ev)
      if s.closed then
        return
      end
      local from_source, from_body = scrolled(source), scrolled(s.body_win)
      if s.lock and s.result and (from_source or from_body) then
        if from_body and (not from_source or tonumber(ev.match) == s.body_win) then
          leader = s.body_win
        else
          leader = source
        end
        sync_due = true
      end
      if not scroll_queued and (sync_due or vim.v.event[tostring(s.body_win)]) then
        scroll_queued = true
        vim.schedule(flush_scroll)
      end
    end,
  })
  event({ "WinResized", "ColorScheme" }, {
    callback = function()
      vim.schedule(function()
        if s.closed or not api.nvim_win_is_valid(pane) then
          return
        end
        if not vim.deep_equal(s.layout, layout()) then
          s.request()
        end
        s.redraw()
      end)
    end,
  })
  event("VimLeavePre", { callback = s.close })
  api.nvim_set_current_win(source)
  s.request()
  return s
end

function M.toggle(format, entry, root)
  local current = M.current()
  if current then
    if current.dismiss then current.dismiss() else current.close() end
    return
  end
  if not format and api.nvim_buf_get_name(0):lower():match("%.pdf$") then
    return require("docshow.pdf").open(api.nvim_buf_get_name(0))
  end
  return open(format, entry, root)
end

function M.jump_source()
  local session = M.current()
  assert(session and session.jump_source, "No Typst preview in this window")
  session.jump_source()
end

function M.scratch()
  vim.cmd("tabnew")
  vim.bo.buftype = "nofile"
  vim.bo.bufhidden = "hide"
  vim.bo.swapfile = false
  vim.bo.filetype = "markdown"
  return open("markdown")
end

return M
