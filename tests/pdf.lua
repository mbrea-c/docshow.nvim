vim.opt.runtimepath:prepend(vim.env.FIBROUS_PATH or "../fibrous.nvim")
vim.opt.runtimepath:prepend(vim.env.DOCSHOW_PATH or ".")
vim.o.termguicolors, vim.o.columns, vim.o.lines = true, 132, 34
local api = vim.api
local image = require("fibrous.image")
image.config.provider = "kitty"
image.config.cell_px = { w = 6, h = 12 }
image.config.writer = function() end
vim.cmd("runtime plugin/docshow.lua")
local docshow = require("docshow")
local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
local path = root .. "/many pages.PDF"
local output = vim
  .system({ require("docshow.render").tool("typst"), "compile", "-", path, "--format", "pdf" }, {
    stdin = [[
#set page(width: 120pt, height: 160pt, margin: 10pt)
#for i in range(2000) [
  #if i > 0 { pagebreak() }
  Page #(i + 1)
]
]],
  })
  :wait()
assert(output.code == 0, output.stderr)
local function wait(check, msg)
  assert(
    vim.wait(10000, function()
      local s = docshow.current()
      if s and s.error then
        error(s.error)
      end
      return check()
    end, 15),
    msg
  )
end
local function ready()
  wait(function()
    local s = docshow.current()
    return s and s.result and s.visible[s.page]
  end, "PDF did not display")
  return docshow.current()
end
local function keys(input)
  api.nvim_feedkeys(vim.keycode(input), "xt", false)
end
local function run()
  api.nvim_buf_set_name(0, root .. "/source.txt")
  local original = api.nvim_get_current_buf()
  -- This produces 544.5 pixels at the test window width. Inkgrain rounds
  -- ties to even, so requesting 545 pixels would go past the last scanline.
  local fractional = root .. "/fractional.pdf"
  local fixture = vim
    .system({ require("docshow.render").tool("typst"), "compile", "-", fractional }, {
      stdin = ("#set page(width: %dpt, height: 544.5pt, margin: 0pt)\nHello"):format(api.nvim_win_get_width(0) * 12),
    })
    :wait()
  assert(fixture.code == 0, fixture.stderr)
  api.nvim_buf_set_lines(original, 0, -1, false, { fractional })
  vim.bo.modified = false
  keys("gf")
  local opened = ready()
  assert(opened.path == fractional and opened.result.tiles[1].height == 544)
  keys("q")
  wait(function()
    return opened.closed and api.nvim_get_current_buf() == original
  end, "q did not return to the referring buffer")
  local broken = root .. "/broken.pdf"
  vim.fn.writefile({ "invalid PDF" }, broken)
  vim.cmd.edit(broken)
  assert(
    vim.wait(3000, function()
      local failed = docshow.current()
      return failed and failed.error ~= nil
    end),
    "A malformed PDF did not report a diagnostic"
  )
  vim.cmd.buffer(original)
  vim.cmd.edit(vim.fn.fnameescape(path))
  local buf = api.nvim_get_current_buf()
  local s = ready()
  assert(vim.bo.filetype == "pdf" and vim.bo.readonly and not vim.bo.modifiable)
  assert(api.nvim_buf_get_name(buf) == path and vim.bo.buflisted and api.nvim_buf_line_count(buf) == 1)
  assert(not pcall(vim.cmd, "write!"))
  assert(#s.result.origins == 2000 and s.style.colors == "Original")
  assert(vim.tbl_count(s.result.cached) <= 3)
  keys("<Tab>")
  assert(api.nvim_get_current_win() == s.app.winid and api.nvim_win_get_cursor(0)[1] == 1)
  keys("<Esc>")
  assert(api.nvim_get_current_win() == s.pane)
  keys("1942G")
  wait(function()
    return s.page == 1942 and s.visible[1942]
  end, "page jump failed")
  assert(vim.tbl_count(s.result.cached) <= 5)
  keys("<C-d>")
  assert(vim.fn.getwininfo(s.body_win)[1].topline > s.result.origins[1942].row)
  keys("<C-u>")
  vim.cmd.vsplit()
  local second = ready()
  assert(second ~= s and second.doc == s.doc and second.body ~= s.body)
  keys("42G")
  wait(function()
    return second.visible[42]
  end, "second pane did not jump")
  assert(s.page == 1942 and second.page == 42)
  keys("+")
  wait(function()
    return second.result.cols > api.nvim_win_get_width(second.pane) and second.visible[42]
  end, "zoom")
  assert(s.zoom == 100 and second.zoom == 110)
  keys("l")
  assert(second.result.left < 0)
  second.change_zoom("Fit page")
  wait(function()
    return second.result.left > 0 and second.visible[42]
  end, "fit page")
  assert(second.result.heights[42] <= api.nvim_win_get_height(second.body_win))
  local function appearance(name)
    local before = second.visible[42].spec.b64
    second.style.colors = name
    second.request()
    wait(function()
      return second.visible[42] and second.visible[42].spec.b64 ~= before
    end, name)
    assert(second.page == 42)
  end
  appearance("Editor")
  appearance("Paper")
  second.open_settings()
  local fields = table.concat(api.nvim_buf_get_lines(second.popup.bufnr, 0, -1, false))
  assert(fields:find("Printer DPI") and not fields:find("Body font"))
  keys("q")
  keys("<Esc>")
  assert(api.nvim_get_current_buf() == buf)
  vim.cmd.close()
  wait(function()
    return second.closed
  end, "closed pane leaked")
  assert(docshow.current() == s and s.page == 1942)
  vim.cmd.tabedit(vim.fn.fnameescape(path))
  local tab = ready()
  assert(tab ~= s and tab.doc == s.doc)
  keys("4G")
  wait(function()
    return tab.page == 4 and tab.visible[4]
  end, "tab page jump")
  keys("q")
  wait(function()
    return tab.closed and docshow.current() == s
  end, "tab close")
  assert(s.page == 1942)
  local dir = s.doc.dir
  vim.cmd.buffer(original)
  wait(function()
    return s.closed and not vim.uv.fs_stat(dir)
  end, "hidden PDF leaked")
  vim.cmd.buffer(buf)
  local reopened = ready()
  assert(reopened.page == 1942)
  vim.cmd("edit!")
  wait(function()
    return reopened.closed
  end, "reload retained a stale viewer")
  ready()
  vim.cmd("bdelete!")
  wait(function()
    return docshow.current() == nil
  end, "deleted PDF leaked")
  docshow.setup({ pdf = { auto_open = false } })
  local other = root .. "/other.pdf"
  assert(vim.uv.fs_copyfile(path, other))
  vim.cmd.edit(other)
  assert(not vim.b.docshow_pdf and api.nvim_buf_line_count(0) > 1)
  vim.cmd("Docshow pdf open " .. vim.fn.fnameescape(path))
  local explicit = ready()
  vim.cmd("edit!")
  wait(function()
    return explicit.closed
  end, "explicit PDF did not reload")
  ready()
  keys("q")
  wait(function()
    return docshow.current() == nil
  end, "q did not dismiss the viewer")
end
local ok, err = xpcall(run, debug.traceback)
vim.fn.delete(root, "rf")
assert(ok, err)
print("Docshow PDF tests passed")
