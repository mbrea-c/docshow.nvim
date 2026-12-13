vim.opt.runtimepath:prepend(vim.env.FIBROUS_PATH or "../fibrous.nvim")
vim.opt.runtimepath:prepend(vim.env.DOCSHOW_PATH or ".")
vim.o.termguicolors = true
vim.o.columns = 132
vim.o.lines = 34
vim.o.scrolloff = 0

local api = vim.api
local image = require("fibrous.image")
image.config.provider = "kitty"
image.config.cell_px = { w = 10, h = 20 }
image.config.writer = function() end
vim.cmd("runtime plugin/docshow.lua")
local docshow = require("docshow")
local typst = require("docshow.typst")
assert(vim.fn.executable(typst.tool()) == 1, "docshow-typst is missing")
local temporary = vim.fn.tempname()
local root = vim.fs.joinpath(typst.path(vim.fs.dirname(temporary)), vim.fs.basename(temporary) .. " typst project")
local entry, first, second = root .. "/book/report.typ", root .. "/chapters/first.typ", root .. "/chapters/second.typ"
local dependency = root .. "/assets/title.txt"

local function wait(condition, message)
  assert(vim.wait(20000, condition, 20), message or "Timed out")
end

local function open_file(path)
  vim.cmd.edit(vim.fn.fnameescape(path))
  return api.nvim_get_current_buf()
end

local function top(win)
  return vim.fn.getwininfo(win)[1].topline
end

local function scroll(win, row)
  api.nvim_win_call(win, function()
    vim.fn.winrestview({topline = row, lnum = row})
  end)
end

local function assert_ready(s)
  wait(function() return s.result or s.error end, "No preview result")
  assert(not s.error, s.error)
end

local function await_revision(s, old)
  wait(function() return s.result ~= old or s.error end, "No revised preview")
  assert(s.result ~= old and not s.error, s.error)
end

local function svg(s, page)
  return table.concat(vim.fn.readfile(s.result.dir .. "/sheet-" .. page .. ".svg"), "\n")
end

local function run()
  for _, dir in ipairs({ "book", "chapters", "assets" }) do
    vim.fn.mkdir(root .. "/" .. dir, "p")
  end
  vim.fn.writefile({ "Hello" }, dependency)
  vim.fn.writefile({
    "#set page(width: 160pt, height: 230pt, margin: 10pt)",
    '#set text(fill: rgb("#441122"))',
    "#read(\"/assets/title.txt\")",
    "#pagebreak()",
    '#include "/chapters/first.typ"',
    "#pagebreak()",
    '#include "/chapters/second.typ"',
    "#pagebreak()",
    '#include "/chapters/first.typ"',
    "#pagebreak()",
    "End.",
  }, entry)
  vim.fn.writefile({ "// comment", "= First chapter", "", "Body" }, first)
  vim.fn.writefile({ "= Second chapter", "", "More body" }, second)
  local first_buf = open_file(first)
  local source = api.nvim_get_current_win()

  local outside = pcall(docshow.toggle, "typst", entry, root .. "/chapters")
  assert(not outside and not docshow.current(), "Invalid roots must be rejected before opening the preview")
  vim.cmd("Docshow typst toggle " .. vim.fn.fnameescape(entry) .. " " .. vim.fn.fnameescape(root))
  local s = assert(docshow.current())
  assert_ready(s)
  assert(s.project.entry == entry and s.project.root == root)
  assert(s.project.dependencies[dependency] and s.project.dependencies[first] and s.project.dependencies[second])
  assert(vim.api.nvim_get_current_win() == source and api.nvim_win_get_buf(source) == first_buf)
  assert(s.result.vectors == 5, "Authored page breaks must be preserved")
  assert(svg(s, 1):find('viewBox="0 0 160 230"', 1, true), "Authored page size was changed")
  assert(svg(s, 1):find("#441122", 1, true), "Authored text color was changed")

  local origins = s.result.origins
  local first_row = typst.to_preview(s.result, first, 2, origins[2].row)
  local repeat_row = typst.to_preview(s.result, first, 2, origins[4].row)
  assert(first_row >= origins[2].row and first_row < origins[3].row, "Missing first include")
  assert(repeat_row >= origins[4].row and repeat_row < origins[5].row, "Missing repeated include")
  assert(typst.to_source(s.result, repeat_row).line == 2, "Incorrect source line for repeated include")

  local second_row = typst.to_preview(s.result, second, 1, origins[3].row)
  scroll(s.body_win, second_row)
  local source_top = top(source)
  s.sync(s.body_win)
  assert(api.nvim_win_get_buf(source) == first_buf and top(source) == source_top,
    "Preview scrolling must leave other source files in place")
  vim.cmd("Docshow typst source")
  local second_buf = api.nvim_win_get_buf(source)
  assert(api.nvim_buf_get_name(second_buf) == second and api.nvim_win_get_cursor(source)[1] == 1,
    "Source jump must open the chapter at the preview position")

  local old = s.result
  open_file(first)
  wait(function() return s.source_buf == first_buf end, "Source pane did not follow the new buffer")
  assert(docshow.current() == s and s.result == old, "Changing source buffers changed the pinned document")
  scroll(s.body_win, origins[4].row)
  s.sync(source)
  assert(top(s.body_win) >= origins[4].row and top(s.body_win) < origins[5].row,
    "Source scrolling did not follow the nearby occurrence")

  api.nvim_buf_set_lines(second_buf, 0, 1, false, { "#undefined-preview-test" })
  wait(function() return s.error end, "An error in an unsaved chapter was missed")
  assert(s.result == old and s.error:find("second.typ", 1, true), "Keep the last good preview and show the error")
  assert(vim.fn.readfile(second)[1] == "= Second chapter", "Preview saved the chapter")
  s.error = nil
  api.nvim_buf_set_lines(second_buf, 0, 1, false, { '#text(fill: rgb("#377ccf"))[Unsaved]' })
  await_revision(s, old)
  assert(svg(s, 3):find("#377ccf", 1, true), "Unsaved text was not rendered")

  old = s.result
  local previous_svg = svg(s, 1)
  vim.fn.writefile({ "Written without a buffer" }, dependency)
  await_revision(s, old)
  assert(svg(s, 1) ~= previous_svg, "External changes to a dependency did not render")

  assert(s.style.colors == "Original")
  old = s.result
  local original = vim.fn.readblob(old.pages[1])
  s.style.colors = "Editor"
  s.request()
  await_revision(s, old)
  assert(s.result.report == old.report, "Editor colors recompiled the document")
  assert(vim.fn.readblob(s.result.pages[1]) ~= original, "Editor colors did not change the page")
  old = s.result
  s.style.colors = "Paper"
  s.request()
  await_revision(s, old)
  assert(s.result.report == old.report, "Paper effects caused the Typst document to compile again")
  assert(s.result.vectors == 5, "Paper effects changed authored page count")
  s.close()

  open_file(entry)
  vim.cmd("Docshow toggle")
  local single = assert(docshow.current())
  assert(single.project.root == vim.fs.dirname(entry), "A .typ file must default to its parent root")
  single.close()

  local tall = root .. "/long.typ"
  local lines = { "#set page(width: 120pt, height: 2600pt, margin: 10pt)", "= Tall page" }
  vim.fn.writefile(lines, tall)
  open_file(tall)
  vim.cmd("Docshow typst toggle")
  local large = assert(docshow.current())
  assert_ready(large)
  assert(large.result.vectors == 1 and #large.result.pages > 1,
    "Tall pages must be tiled without changing the document's pagination")
  large.close()
end

local ok, err = xpcall(run, debug.traceback)
vim.fn.delete(root, "rf")
assert(ok, err)
print("docshow Typst preview passed")
