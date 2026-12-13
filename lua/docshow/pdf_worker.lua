-- One process per open document. Each view publishes its current visible range.
-- Recompute the next request after every reply so a scroll never leaves a queue
-- of obsolete renders ahead of the new viewport.
local uv = vim.uv
local M = {}

local function geometry(sizes, layout)
  local result = {
    cols = layout.cols,
    pages = {},
    heights = {},
    offsets = {},
    origins = {},
    total_rows = 0,
    tiles = {},
    cached = {},
    failed = {},
    layout = layout,
  }
  -- Bound the pixels per transport image as well as Kitty's row limit.
  local stride = math.max(1, math.min(296, math.floor(8000000 / layout.width / layout.row_px)))
  for page, size in ipairs(sizes) do
    assert(size[1] > 0 and size[2] > 0, "Invalid PDF page dimensions")
    -- Match Inkgrain's round_ties_even, including half-pixel page sizes.
    local exact = size[2] * layout.width / size[1]
    local base = math.floor(exact)
    local pixels = math.max(1, exact - base == 0.5 and base + base % 2 or math.floor(exact + 0.5))
    local rows = math.max(1, math.floor(pixels / layout.row_px + 0.5))
    assert(pixels <= 2000000 and result.total_rows + rows <= 5000000, "Document exceeds the preview size limit")
    result.origins[page] = { index = page, row = result.total_rows + 1 }
    for row = 0, rows - 1, stride do
      local index = #result.tiles + 1
      local height = math.min(stride, rows - row)
      local top = math.floor(row * pixels / rows)
      result.tiles[index] = {
        page = page,
        width = layout.width,
        top = top,
        height = math.floor((row + height) * pixels / rows) - top,
        editor = layout.editor,
        effects = layout.effects,
      }
      result.pages[index], result.heights[index], result.offsets[index] = false, height, result.total_rows
      result.total_rows = result.total_rows + height
    end
    if page < #sizes then
      result.total_rows = result.total_rows + 1
    end
  end
  return result
end

local function discard(result, index)
  uv.fs_unlink(result.pages[index])
  result.pages[index], result.cached[index] = false, nil
end

function M.release(s)
  if not s.result then
    return
  end
  for index in pairs(s.result.cached) do
    discard(s.result, index)
  end
  s.result = nil
end

local function send(doc, s, i)
  local result = s.result
  if not result.tiles[i] or result.pages[i] or result.failed[i] then
    return false
  end
  doc.pending = { session = s, result = result, index = i }
  doc.job:write(vim.json.encode(result.tiles[i]) .. "\n")
  return true
end

local function pump(doc)
  if doc.closed or doc.error or doc.pending or not doc.job then
    return
  end
  for s in pairs(doc.views) do
    local r = s.result
    if r and r.first then
      for i = r.first, r.last do
        if send(doc, s, i) then
          return
        end
      end
    end
  end
  for s in pairs(doc.views) do
    local r = s.result
    if r and r.first and (send(doc, s, r.last + 1) or send(doc, s, r.first - 1)) then
      return
    end
  end
end

function M.layout(doc, s, layout)
  local result = geometry(doc.sizes, layout)
  function result.request(first, last)
    result.first, result.last = first, last
    for i in pairs(result.cached) do
      if i < first - 2 or i > last + 2 then
        discard(result, i)
      end
    end
    if not s.restoring then
      pump(doc)
    end
  end
  M.release(s)
  s.result = result
end

local function receive(doc, message)
  if message.pages then
    assert(#message.pages > 0, "PDF has no pages")
    doc.sizes = message.pages
    for s in pairs(doc.views) do
      s.configure()
    end
    return
  end
  local pending = assert(doc.pending, "Unexpected PDF response")
  doc.pending = nil
  local s, r, i = pending.session, pending.result, pending.index
  local path
  if message.file then
    assert(message.file:match("^page%-[%w_-]+%.png$"), "Invalid PDF image path")
    path = doc.dir .. "/" .. message.file
  end
  if s.result ~= r or i < r.first - 2 or i > r.last + 2 then
    if path then
      uv.fs_unlink(path)
    end
  elseif message.error then
    r.failed[i] = message.error
    s.error = "Page " .. r.tiles[i].page .. ": " .. message.error
    s.redraw()
  else
    r.pages[i], r.cached[i] = assert(path), true
    require("docshow.viewer").draw(s)
  end
  pump(doc)
end

function M.open(path)
  local doc = { views = {}, dir = vim.fn.tempname() }
  local function fail(err)
    if doc.closed or doc.error then
      return
    end
    doc.error = err
    for s in pairs(doc.views) do
      s.error = err
      s.redraw()
    end
  end
  function doc.close()
    if doc.closed then
      return
    end
    doc.closed = true
    if doc.job then
      pcall(doc.job.kill, doc.job, 15)
    end
    vim.fn.delete(doc.dir, "rf")
  end
  local fragment = ""
  local function output(err, chunk)
    if doc.closed or doc.error then
      return
    end
    if err then
      return fail(tostring(err))
    end
    if not chunk then
      return
    end
    fragment = fragment .. chunk
    while true do
      local nl = fragment:find("\n", 1, true)
      if not nl then
        break
      end
      local line = fragment:sub(1, nl - 1)
      fragment = fragment:sub(nl + 1)
      local ok, reason = pcall(function()
        receive(doc, vim.json.decode(line))
      end)
      if not ok then
        fail(tostring(reason))
      end
    end
  end
  local tool = require("docshow.render").tool("inkgrain")
  local ok, job = pcall(function()
    assert(vim.fn.mkdir(doc.dir, "p", 448) == 1, "Cannot create PDF cache")
    return vim.system(
      { tool, "view", path, doc.dir },
      {
        text = true,
        stdin = true,
        stdout = vim.schedule_wrap(output),
      },
      vim.schedule_wrap(function(process)
        doc.job = nil
        local err = vim.trim(process.stderr or "")
        fail(err ~= "" and err or "PDF renderer exited")
      end)
    )
  end)
  if ok then
    doc.job = job
  else
    fail("Cannot start Inkgrain: " .. tostring(job))
  end
  return doc
end

return M
