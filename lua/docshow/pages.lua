-- The buffer has one empty line per display row, so native scrolling works
-- over the whole document. Only nearby pages own image data and extmarks.
local api = vim.api
local image = require("fibrous.image")
local kitty = require("fibrous.image.kitty")
local ns = api.nvim_create_namespace("docshow.pages")
local M = {}

local function release(page, buf)
  if api.nvim_buf_is_valid(buf) then
    for _, mark in ipairs(page.marks) do
      api.nvim_buf_del_extmark(buf, ns, mark)
    end
  end
  image.release(page.spec)
end

function M.clear(s)
  for _, page in pairs(s.visible) do
    release(page, s.body)
  end
  s.visible = {}
end

local function resize(buf, wanted)
  local count = api.nvim_buf_line_count(buf)
  if wanted == count then
    return
  end
  local extra = {}
  for i = 1, wanted - count do
    extra[i] = ""
  end
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, math.min(count, wanted), -1, false, extra)
  vim.bo[buf].modifiable = false
end

local function place(buf, top, spec)
  local marks = {}
  image.retain(spec)
  for row = 0, spec.rows - 1 do
    local cells = {}
    for col = 0, spec.cols - 1 do
      cells[#cells + 1] = kitty.cell(row, col)
    end
    marks[#marks + 1] = api.nvim_buf_set_extmark(buf, ns, top + row, 0, {
      virt_text = { { table.concat(cells), spec.hl } },
      virt_text_pos = "overlay",
    })
  end
  return { spec = spec, marks = marks }
end

function M.draw(s)
  local win = vim.fn.win_findbuf(s.body)[1]
  if not win or s.closed then
    return
  end
  s.body_win = win
  local result = s.result
  if image.provider().provider ~= "kitty" or not result then
    M.clear(s)
    resize(s.body, 1)
    return
  end
  local cols = math.min(296, api.nvim_win_get_width(win))
  local cell = image.cell_px()
  local rows =
    math.max(1, math.min(296, math.floor(result.px.h / result.px.w * cols * cell.w / cell.h + 0.5)))
  local stride = rows + 1
  resize(s.body, #result.pages * stride - 1)
  s.rows = rows
  local top = vim.fn.getwininfo(win)[1].topline
  local first = math.floor((top - 1) / stride) + 1
  local last = math.min(#result.pages, math.floor((top + api.nvim_win_get_height(win) - 2) / stride) + 2)
  for index, page in pairs(s.visible) do
    if index < first or index > last then
      release(page, s.body)
      s.visible[index] = nil
    end
  end
  for index = first, last do
    local prev = s.visible[index]
    local path = result.pages[index]
    if not prev or prev.path ~= path or prev.spec.cols ~= cols or prev.spec.rows ~= rows then
      local file = assert(io.open(path, "rb"))
      local bytes = file:read("*a")
      file:close()
      local spec = assert(image.spec({ data = bytes, cols = cols, rows = rows }))
      if not prev or prev.spec.id ~= spec.id or prev.spec.b64 ~= spec.b64 then
        local page = place(s.body, (index - 1) * stride, spec)
        if prev then
          release(prev, s.body)
        end
        s.visible[index] = page
      end
      s.visible[index].path = path
    end
  end
end

return M
