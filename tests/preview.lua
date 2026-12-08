-- Run from the plugin checkout with Pandoc and Typst on PATH.
vim.opt.runtimepath:prepend(vim.env.FIBROUS_PATH or "../fibrous.nvim")
vim.opt.runtimepath:prepend(vim.env.DOCSHOW_PATH or ".")
vim.o.termguicolors = true
local image = require("fibrous.image")
image.config.provider = "kitty"
image.config.cell_px = { w = 10, h = 20 }
local writes = {}
image.config.writer = function(data)
  writes[#writes + 1] = data
end
vim.cmd("runtime plugin/docshow.lua")
local function wait(f)
  assert(vim.wait(20000, f, 20), "timed out")
end
local function ready(s)
  wait(function()
    return s.result or s.error
  end)
  assert(not s.error, s.error)
end
vim.cmd("Docshow markdown scratch")
local source = vim.api.nvim_get_current_win()
local s = assert(require("docshow").current())
assert(s.source == source and vim.bo.filetype == "markdown")
local lines = { "# One", "", "First paragraph.", "", "- Nested list", "  - child", "", "```lua" }
for i = 1, 120 do
  lines[#lines + 1] = "print(" .. i .. ")"
end
vim.list_extend(lines, { "```", "", "# Last", "", "Unsaved text." })
vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
ready(s)
assert(#s.result.pages > 1, "expected a paginated document")
assert(#s.result.anchors >= 5, vim.inspect(s.result.anchors))
assert(s.result.anchors[1].line == 1 and s.result.anchors[1].page == 1, "unexpected leading page")
assert(s.result.anchors[#s.result.anchors].page > 1)
assert(table.concat(writes):find("a=T,U=1", 1, true), "visible PNG was never transmitted")
local first = s.result
local first_id = assert(s.visible[1]).spec.id
local first_count = #writes
local row = require("docshow.render").row
local last_row = row(first, #lines, s.rows, #lines)
assert(last_row > s.rows, "source locations on later pages mapped back to the first page")
assert(vim.tbl_count(s.visible) < #first.pages, "the initial viewport transmitted every page")
vim.api.nvim_buf_set_lines(0, -2, -1, false, { "![missing](missing-docshow-test.png)" })
wait(function()
  return s.error
end)
assert(s.result == first, "render error discarded the last good preview")
vim.api.nvim_buf_set_lines(0, -2, -1, false, { "Fixed." })
wait(function()
  return s.result ~= first and not s.error
end)
assert(s.visible[1].spec.id == first_id, "unchanged first page changed identity")
for i = first_count + 1, #writes do
  assert(
    not (writes[i]:find("a=T", 1, true) and writes[i]:find("i=" .. first_id .. ",", 1, true)),
    "unchanged first page was transmitted again"
  )
end
for _, paper in ipairs({ "A4", "A5", "Letter" }) do
  local previous = s.result
  s.paper, s.colors = paper, "Print"
  s.request()
  wait(function()
    return s.result ~= previous or s.error
  end)
  assert(not s.error, s.error)
end
local path = s.result.dir
vim.cmd("Docshow markdown toggle")
assert(not require("docshow").current())
assert(not vim.api.nvim_win_is_valid(s.pane), "preview pane leaked")
wait(function()
  return not vim.uv.fs_stat(path)
end)
assert(vim.api.nvim_get_current_win() == source)
image.config.provider = "text"
vim.cmd("Docshow markdown toggle")
local unsupported = assert(require("docshow").current())
wait(function()
  return unsupported.status == "Waiting for image support"
end)
assert(unsupported.unsupported and not unsupported.running and not unsupported.result)
vim.cmd("Docshow markdown toggle")
print("Docshow preview passed")
