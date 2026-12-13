-- Run from the plugin checkout with Pandoc, Typst and Inkgrain available.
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
local docshow = require("docshow")
assert(vim.fn.executable(require("docshow.render").tool("inkgrain")) == 1, "Inkgrain is missing")
local defaults = {
  paper = "Dynamic",
  style = {
    body_font = "Libertinus Serif",
    heading_font = "DejaVu Sans Mono",
    code_font = "DejaVu Sans Mono",
    font_size = 13.5,
  },
}
vim.api.nvim_set_hl(0, "@number.lua", { fg = 0x2593ab })
vim.api.nvim_set_hl(0, "@markup.raw.markdown_inline", { fg = 0xd19973 })
docshow.setup(defaults)
defaults.style.font_size = 7
assert(not pcall(docshow.setup, { style = { font_size = -1 } }))
assert(not pcall(docshow.setup, { style = { heading_numbering = "yes" } }))
assert(not pcall(docshow.setup, { style = { page_numbering = 1 } }))
vim.cmd("Docshow markdown scratch")
local source = vim.api.nvim_get_current_win()
local s = assert(require("docshow").current())
assert(s.source == source and vim.bo.filetype == "markdown")
local lines = { "# One", "", "[site](https://example.org/a) and `inline`. [End](#last). " .. string.rep("A long wrapped paragraph. ", 28), "", "- Nested list", "  - child", "", "```lua" }
for i = 1, 120 do
  lines[#lines + 1] = "print(" .. i .. ")"
end
vim.list_extend(lines, { "```", "", "# Last", "", "![missing](missing-docshow-test.png)", "", "Unsaved text." })
vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
ready(s)
local function svg_has(color)
  return table.concat(vim.fn.readfile(s.result.dir .. "/sheet-1.svg"), "\n"):lower():find(color, 1, true)
end
assert(svg_has("#2593ab"), "Lua numbers did not use the editor highlight")
assert(svg_has("#d19973"), "inline code did not use the Markdown highlight")
local function exercise_links()
  local result, link, heading = s.result
  for _, box in ipairs(result.links[1]) do
    if box.url == "https://example.org/a" then link = box end
    if box.url == "#last" then heading = box end
  end
  assert(link and heading, "missing links on the first page")
  local opened, saved = {}, vim.ui.open
  vim.ui.open = function(url) opened[#opened + 1] = url end
  vim.api.nvim_set_current_win(s.body_win)
  vim.fn.setpos(".", {0, link.y + 1, 1, link.x})
  vim.api.nvim_feedkeys(vim.keycode("<CR>"), "xt", false)
  assert(vim.deep_equal(opened, {link.url}), "Enter must open the link at the preview cursor")
  -- The pointer and the keyboard cursor can be on different links.
  local getmousepos = vim.fn.getmousepos
  vim.fn.getmousepos = function()
    return { winid = s.body_win, line = heading.y + 1, wincol = heading.x + 1 }
  end
  vim.fn.maparg("<LeftRelease>", "n", false, true).callback()
  vim.fn.getmousepos = getmousepos
  vim.ui.open = saved
  assert(vim.fn.line(".") == require("docshow.render").row(result, result.link_data.headings.last),
    "click must jump to the heading on the displayed document")
  vim.fn.winrestview({lnum = 1, col = 0, topline = 1})
  vim.api.nvim_set_current_win(source)
end
exercise_links()
local before_scheme = s.result
vim.api.nvim_set_hl(0, "@number.lua", { fg = 0xab5737 })
vim.api.nvim_exec_autocmds("ColorScheme", {})
wait(function() return s.result ~= before_scheme or s.error end)
assert(not s.error and svg_has("#ab5737") and not svg_has("#2593ab"), "stale syntax palette")
assert(s.style.font_size == 13.5, "preview did not copy setup defaults")
for _, rule in ipairs({
  'font: "Libertinus Serif"',
  "size: 13.5pt",
  '#show heading: set text(font: "DejaVu Sans Mono")',
  '#show raw: set text(font: "DejaVu Sans Mono")',
}) do
  assert(s.layout.settings:find(rule, 1, true), "missing rendered style: " .. rule)
end
assert(#s.result.pages > 1, "expected a paginated document")
assert(#s.result.anchors >= 5, vim.inspect(s.result.anchors))
assert(s.result.anchors[1].line == 1 and s.result.anchors[1].page == 1, "unexpected leading page")
assert(s.result.anchors[#s.result.anchors].page > 1)
assert(table.concat(writes):find("a=T,U=1", 1, true), "visible PNG was never transmitted")
-- A published dynamic bitmap keeps its original geometry during a split drag.
local pane_width = vim.api.nvim_win_get_width(s.pane)
local original = assert(s.visible[1]).spec
vim.api.nvim_win_set_width(s.pane, pane_width - 8)
s.app.relayout()
s.redraw()
assert(s.visible[1].spec == original, "resize scaled the previous dynamic image")
vim.api.nvim_win_set_width(s.pane, pane_width)
s.app.relayout()
s.redraw()
local first = s.result
local first_id = assert(s.visible[1]).spec.id
local first_count = #writes
local row = require("docshow.render").row
local last_row = row(first, #lines)
assert(last_row > first.rows, "source locations on later pages mapped back to the first page")
assert(vim.tbl_count(s.visible) < #first.pages, "the initial viewport transmitted every page")
local function scroll_preview(top)
  vim.api.nvim_win_call(s.body_win, function()
    vim.fn.winrestview({ lnum = top, topline = top })
  end)
end
local function assert_quiet_reversal()
  local boundary = first.offsets[2] + 1 -- first row of the second slice
  local pages = require("docshow.pages")
  scroll_preview(boundary)
  pages.draw(s)
  scroll_preview(boundary - 1)
  pages.draw(s)
  local warmed = #writes
  for _ = 1, 4 do
    scroll_preview(boundary)
    pages.draw(s)
    scroll_preview(boundary - 1)
    pages.draw(s)
  end
  assert(#writes == warmed, "reversing at a page boundary retransmitted images")
  scroll_preview(1)
  pages.draw(s)
end
assert_quiet_reversal()
vim.api.nvim_buf_set_lines(0, -2, -1, false, { "```{=typst}", "#panic(\"broken document\")", "```" })
wait(function() return s.error end)
assert(s.result == first, "render error discarded the last good preview")
vim.api.nvim_buf_set_lines(0, -4, -1, false, { "Fixed." })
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
-- Several preview rows can map to one source line. Finishing a render must
-- leave the preview at the exact row the reader chose, even between anchors.
local function assert_driver_survives_render()
  local before = s.result
  local render = require("docshow.render")
  for top = 2, vim.api.nvim_buf_line_count(s.body) do
    if render.row(before, render.line(before, top)) ~= top then
      scroll_preview(top)
      s.sync(s.body_win)
      s.request()
      wait(function() return s.result ~= before or s.error end)
      assert(not s.error, s.error)
      assert(vim.fn.getwininfo(s.body_win)[1].topline == top, "render completion moved the scroll driver")
      s.sync(source)
      return
    end
  end
  error("expected a preview row between mapped source lines")
end
assert_driver_survives_render()
for _, paper in ipairs({ "A4", "A5", "Letter" }) do
  local previous = s.result
  s.paper, s.style.colors = paper, "Print"
  s.request()
  wait(function()
    return s.result ~= previous or s.error
  end)
  assert(not s.error, s.error)
  if paper == "A4" then
    assert(#s.result.pages > 1)
    s.go(2)
    assert(s.page == 2, "toolbar did not follow the page jump")
    s.app.focus()
    s.jump_source()
    assert(vim.api.nvim_get_current_win() == source, "Source did not return to Markdown")
    s.go(1)
    local initial = s.result
    vim.api.nvim_win_set_width(s.pane, pane_width + 12)
    vim.api.nvim_exec_autocmds("WinResized", {})
    wait(function()
      return s.result ~= initial
    end)
    local target_px = vim.api.nvim_win_get_width(s.pane) * image.cell_px().w
    assert(s.result.px.w > initial.px.w and s.result.px.w >= target_px, "A4 bitmap did not gain pixels")
    assert(#s.result.pages == #initial.pages, "resizing changed A4 pagination")
    vim.api.nvim_win_set_width(s.pane, pane_width)
  end
end
docshow.setup({
  paper = "Letter",
  lock_scrolling = false,
  style = {
    colors = "Print",
    body_font = "New Computer Modern",
    heading_numbering = true,
    page_numbering = true,
  },
})
assert(s.lock and s.style.body_font == "Libertinus Serif", "setup changed an open preview")
assert(not s.style.heading_numbering and s.style.page_numbering == false)
local defaults_render = require("fibrous.typeset.render")
local function headings(colors, override)
  local options = defaults_render.options(40, {w=8, h=16}, "A5", {colors=colors, heading_numbering=override})
  return options.settings:find('heading(numbering: "1.1")', 1, true) ~= nil
end
assert(headings("Paper") and not headings("Paper", false) and not headings("Editor"))
local paper_defaults = require("fibrous.typeset.paper").settings()
assert(paper_defaults.coffee.count == 24 and paper_defaults.crease.count == 24)
-- Each font rule must reach the actual Pandoc/Typst output.
local previous = s.result
vim.api.nvim_buf_set_lines(
  s.buf,
  0,
  -1,
  false,
  { "# Heading", "", "Body with `inline code`.", "", "```", "code block", "```" }
)
wait(function()
  return s.result ~= previous
end)
for _, key in ipairs({ "body_font", "heading_font", "code_font" }) do
  local png = s.visible[1].spec.b64
  previous = s.result
  s.style[key] = "New Computer Modern"
  s.request()
  wait(function()
    return s.result ~= previous or s.error
  end)
  assert(not s.error, s.error)
  assert(s.visible[1].spec.b64 ~= png, key .. " did not change the rendered page")
end
-- All three generic choices must render identically to their resolved families.
local families, matches
require("docshow.render").fonts(function(list, resolved)
  families, matches = list, resolved
end)
wait(function()
  return families ~= nil
end)
assert(matches, "no generic font families were resolved")
local aliases = { body_font = "serif", heading_font = "sans-serif", code_font = "monospace" }
for role, alias in pairs(aliases) do
  assert(matches[alias] and vim.tbl_contains(families, matches[alias]), "unavailable family for " .. alias)
  s.style[role] = alias
end
local function font_page()
  local before = s.result
  s.request()
  wait(function()
    return s.result ~= before or s.error
  end)
  assert(not s.error, s.error)
  return s.visible[1].spec.b64
end
local generic_page = font_page()
for role, alias in pairs(aliases) do
  assert(s.style[role] == alias, "render changed the selected alias")
  s.style[role] = matches[alias]
end
assert(font_page() == generic_page, "generic and named fonts produced different pages")
-- Both numbering options change the rendered document independently.
local markdown = { "# First", "## Nested", "### Leaf", "# Aside {.unnumbered}", "# Last" }
previous = s.result
vim.api.nvim_buf_set_lines(s.buf, 0, -1, false, markdown)
wait(function()
  return s.result ~= previous
end)
local plain = s.visible[1].spec.b64
local function numbered(headings, pages)
  previous = s.result
  s.style.heading_numbering, s.style.page_numbering = headings, pages
  s.request()
  wait(function()
    return s.result ~= previous or s.error
  end)
  assert(not s.error, s.error)
  assert(vim.deep_equal(vim.api.nvim_buf_get_lines(s.buf, 0, -1, false), markdown))
  assert(#s.result.anchors == #markdown, "lost heading scroll anchors")
  return s.visible[1].spec.b64
end
local sections = numbered(true, false)
assert(sections ~= plain, "heading numbering did not reach the rendered page")
local footer = numbered(false, true)
assert(footer ~= plain and footer ~= sections, "page numbering did not render independently")
local both = numbered(true, true)
assert(both ~= sections and both ~= footer)
assert(numbered(false, false) == plain, "disabling numbering did not restore the original page")
-- Paper edits repaint the cached layout while Settings remains open. Cancel
-- must invalidate pending draft paints and restore the original bytes.
s.paper, s.style.colors = "Dynamic", "Paper"
s.style.paper_effects = require("fibrous.typeset.paper").settings()
local paper = font_page()
local layout_inode = assert(vim.uv.fs_stat(s.result.dir .. "/sheet-1.svg")).ino
local default_dpi = s.style.paper_effects.printer_dpi
s.style.paper_effects.printer_dpi = 96
assert(font_page() ~= paper, "the print head did not change resolution")
assert(vim.uv.fs_stat(s.result.dir .. "/sheet-1.svg").ino == layout_inode, "changing printer DPI recompiled the page")
s.style.paper_effects.printer_dpi = default_dpi
assert(font_page() == paper, "switching back changed the print")
local editor_lines, editor_columns = vim.o.lines, vim.o.columns
vim.o.lines = 60
s.open_settings()
assert(table.concat(vim.api.nvim_buf_get_lines(s.popup.bufnr, 0, -1, false)):find("Page size"),
  "Markdown Settings should offer page size")
local function check_fit()
  local popup = s.popup
  local rows = vim.api.nvim_buf_line_count(popup.bufnr)
  local frame = vim.api.nvim_win_get_config(popup.winid)
  local usable = vim.o.lines - vim.o.cmdheight
  assert(frame.height == math.min(rows, usable - 2),
    ("settings height %d for %d rows with %d usable"):format(frame.height, rows, usable))
  assert(frame.row == math.floor((usable - frame.height - 2) / 2))
  assert(frame.col == math.floor((vim.o.columns - frame.width - 2) / 2))
  return rows
end
local function resize_settings(lines, columns)
  vim.o.lines, vim.o.columns = lines, columns
  vim.api.nvim_exec_autocmds("VimResized", {})
  return check_fit()
end
local expanded = check_fit()
assert(resize_settings(16, 28) > expanded, "narrow settings should stack the fields")
assert(vim.api.nvim_buf_line_count(s.popup.bufnr) > vim.api.nvim_win_get_height(s.popup.winid))
vim.api.nvim_win_call(s.popup.winid, function() vim.cmd("normal! Gzb") end)
assert(vim.fn.getwininfo(s.popup.winid)[1].topline > 1, "small settings should scroll")
assert(resize_settings(60, editor_columns) == expanded)
assert(vim.fn.getwininfo(s.popup.winid)[1].topline == 1, "expanded settings still hide the first fields")
local function activate(label)
  assert(vim.fn.search(label, "w") > 0, label)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>",true,false,true),"xt",false)
end
previous = s.result
activate("Fibre texture")
wait(function() return s.result ~= previous or s.error end)
assert(not s.error, s.error)
assert(not s.style.paper_effects.grain.on and s.visible[1].spec.b64 ~= paper)
assert(check_fit() < expanded, "settings did not shrink when a strength control disappeared")
assert(assert(vim.uv.fs_stat(s.result.dir .. "/sheet-1.svg")).ino == layout_inode, "paper recompiled")
previous = s.result
activate("Ink bleed")
vim.api.nvim_feedkeys("q", "xt", false)
wait(function() return s.result ~= previous or s.error end)
assert(not s.error, s.error)
assert(s.style.paper_effects.grain.on and s.style.paper_effects.bleed.on)
assert(s.visible[1].spec.b64 == paper, "Cancel left a stale draft paint")
vim.o.lines = editor_lines
vim.api.nvim_exec_autocmds("VimResized", {})
s.open_settings()
activate("Creases")
activate("Apply")
assert(not s.popup and not s.style.paper_effects.crease.on)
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
assert(unsupported.paper == "Letter" and not unsupported.lock)
assert(vim.deep_equal(unsupported.style, {
  colors = "Print",
  body_font = "New Computer Modern",
  heading_numbering = true,
  page_numbering = true,
}))
unsupported.open_settings()
local popup = unsupported.popup.winid
unsupported.open_settings()
assert(unsupported.popup.winid == popup and docshow.current() == unsupported)
vim.cmd("Docshow markdown toggle")
assert(not vim.api.nvim_win_is_valid(popup), "closing the preview leaked its settings popup")
print("Docshow preview passed")
