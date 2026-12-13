local api = vim.api
local pages = require("docshow.pages")
local M = {}

-- Physical pages may occupy several terminal images. All page commands and
-- resize anchors refer to the physical sheet, never to a tile.
local function origin(result, page)
  if result.origins then
    return result.origins[page].row
  end
  return result.offsets[page] + 1
end

function M.count(result)
  if not result then
    return 0
  end
  return result.origins and #result.origins or #result.pages
end

local function page_at(result, row)
  local low, high = 1, M.count(result)
  while low < high do
    local mid = math.ceil((low + high) / 2)
    if origin(result, mid) <= row then
      low = mid
    else
      high = mid - 1
    end
  end
  return low
end

function M.anchor(s)
  if not s.result or not s.body_win or not api.nvim_win_is_valid(s.body_win) then
    return
  end
  local row = vim.fn.getwininfo(s.body_win)[1].topline
  local index = page_at(s.result, row)
  local first = origin(s.result, index)
  local last = index < M.count(s.result) and origin(s.result, index + 1) or s.result.total_rows + 1
  return { index = index, fraction = (row - first) / (last - first) }
end

function M.restore(s, anchor)
  if not anchor or not s.body_win or not s.result then
    return
  end
  local page = math.min(M.count(s.result), anchor.index)
  local first = origin(s.result, page)
  local last = page < M.count(s.result) and origin(s.result, page + 1) or s.result.total_rows + 1
  s.scroll(first + math.floor((last - first) * anchor.fraction))
end

function M.dynamic(s)
  return s.capabilities.papers and s.paper == "Dynamic"
end

function M.width(s, cell, aspect)
  local cols = api.nvim_win_get_width(s.pane)
  if not M.dynamic(s) then
    if s.fit == "Fit page" and aspect then
      local height = s.body_win and api.nvim_win_is_valid(s.body_win) and api.nvim_win_get_height(s.body_win)
        or math.max(1, api.nvim_win_get_height(s.pane) - 2)
      cols = math.min(cols, math.floor(height * cell.h / (aspect * cell.w)))
    else
      cols = math.floor(cols * s.zoom / 100 + 0.5)
    end
  end
  return math.max(1, math.min(296, cols))
end

function M.editor(preserve)
  local normal = require("docshow.render").editor_colors()
  local light = vim.o.background == "light"
  local function rgb(n)
    return { math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256 }
  end
  return {
    fg = rgb(normal.fg or (light and 0x202020 or 0xdedede)),
    bg = rgb(normal.bg or (light and 0xffffff or 0x202020)),
    preserve_images = preserve,
  }
end

function M.init(s, capabilities)
  s.capabilities = capabilities
  s.fit, s.zoom, s.center, s.pan = "Fit width", 100, true, 0
  s.page = 1

  function s.change_zoom(value)
    if type(value) == "number" then
      local current = s.zoom
      if s.fit == "Fit page" and s.result then
        current = math.floor(100 * s.result.cols / api.nvim_win_get_width(s.pane) + 0.5)
      end
      s.zoom = math.max(25, math.min(300, current + value))
      s.fit = s.zoom == 100 and "Fit width" or s.zoom .. "%"
    else
      s.fit, s.zoom = value, 100
    end
    s.pan = 0
    s.request()
    s.redraw()
  end

  function s.go(page)
    if s.closed or not s.result or not s.body_win or not page then
      return
    end
    local count = M.count(s.result)
    s.scroll(origin(s.result, math.max(1, math.min(count, math.floor(page)))))
  end

  function s.move(key, count)
    if not s.body_win or not api.nvim_win_is_valid(s.body_win) then
      return
    end
    local win = s.body_win
    local top = vim.fn.getwininfo(win)[1].topline
    local step = math.max(1, count)
    if key == "+" or key == "-" then
      s.change_zoom((key == "+" and 10 or -10) * step)
    elseif key == "=" then
      s.change_zoom("Fit width")
    elseif key == "gg" or key == "G" then
      if count > 0 and not M.dynamic(s) then
        s.go(count)
      elseif key == "gg" then
        s.scroll(1)
      elseif s.result then
        s.scroll(math.max(1, s.result.total_rows - api.nvim_win_get_height(win) + 1))
      end
    elseif key == "h" or key == "l" then
      local extra = s.result and s.result.cols - api.nvim_win_get_width(win) or 0
      s.pan = math.max(0, math.min(extra, s.pan + step * (key == "l" and 4 or -4)))
      pages.draw(s)
    elseif key == "<Tab>" then
      -- The page itself is a large widget that begins in column zero.
      -- Enter the toolbar on the first control, inside its text bounds.
      api.nvim_win_set_cursor(s.app.winid, { 1, 2 })
      s.app.focus()
    else
      if key == "<C-u>" or key == "<C-d>" then
        step = count > 0 and count or math.max(1, math.floor(api.nvim_win_get_height(win) / 2))
      end
      s.scroll(top + ((key == "k" or key == "<C-u>") and -step or step))
    end
  end
end

function M.bind(s)
  local function map(key, callback)
    vim.keymap.set("n", key, callback, { buffer = s.body, nowait = true })
  end
  for _, key in ipairs({ "+", "-", "=", "<Tab>" }) do
    map(key, function()
      s.move(key, vim.v.count)
    end)
  end
  for _, key in ipairs({ "gg", "G", "h", "l" }) do
    map(key, function()
      local wide = s.result and s.result.cols > api.nvim_win_get_width(s.body_win)
      if ((key == "gg" or key == "G") and not M.dynamic(s)) or ((key == "h" or key == "l") and wide) then
        s.move(key, vim.v.count)
      else
        vim.cmd.normal({ args = { (vim.v.count > 0 and tostring(vim.v.count) or "") .. key }, bang = true })
      end
    end)
  end
end

function M.draw(s)
  pages.draw(s)
  if s.result and s.body_win and api.nvim_win_is_valid(s.body_win) then
    local page = page_at(s.result, vim.fn.getwininfo(s.body_win)[1].topline)
    if page ~= s.page then
      s.page = page
      if s.app then
        s.app.set_props({ session = s })
      end
    end
  end
end

return M
