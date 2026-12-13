local api = vim.api
local config = require("docshow.config")
local M = {}
local windows, documents = {}, {}
local group = api.nvim_create_augroup("DocshowPdf", { clear = true })
local reader
local function event(name, opts)
  opts.group = group
  api.nvim_create_autocmd(name, opts)
end

function M.current(win)
  local s = windows[win]
  if s and api.nvim_win_is_valid(s.pane) and api.nvim_win_get_buf(s.pane) == s.buf and not s.doc.stale then
    return s
  end
end

local function show(s)
  local viewer = require("docshow.viewer")
  local worker = require("docshow.pdf_worker")
  local image = require("fibrous.image")
  local pages = require("docshow.pages")
  local view = require("docshow.view")
  local pane, doc = s.pane, s.doc
  local function layout()
    local cell = image.cell_px()
    local cols = viewer.width(s, cell, doc.aspect)
    return {
      cols = cols,
      width = cols * cell.w * 2,
      row_px = cell.h * 2,
      effects = s.style.colors == "Paper" and require("fibrous.typeset.paper").settings(s.style.paper_effects) or nil,
      editor = s.style.colors == "Editor" and viewer.editor(s.style.preserve_images) or nil,
    }
  end

  function s.scroll(row)
    if not s.result or not s.body_win or not api.nvim_win_is_valid(s.body_win) then
      return
    end
    row = math.max(1, math.min(s.result.total_rows, row))
    api.nvim_win_call(s.body_win, function()
      vim.fn.winrestview({ topline = row, lnum = row, col = 0, coladd = 0 })
    end)
    viewer.draw(s)
  end

  function s.redraw()
    if s.closed or not api.nvim_win_is_valid(pane) then
      return
    end
    s.unsupported = image.provider().provider ~= "kitty"
    if s.app then
      s.app.set_props({ session = s })
      viewer.draw(s)
    end
  end

  function s.configure()
    if s.closed or not api.nvim_win_is_valid(pane) then
      return
    end
    if not doc.sizes or image.provider().provider ~= "kitty" then
      return s.redraw()
    end
    if not doc.aspect then
      doc.aspect = 0
      for _, size in ipairs(doc.sizes) do
        doc.aspect = math.max(doc.aspect, size[2] / size[1])
      end
    end
    local next_layout = layout()
    if s.result and vim.deep_equal(next_layout, s.result.layout) then
      return s.redraw()
    end
    local anchor = viewer.anchor(s) or s.saved
    local ok, reason = pcall(worker.layout, doc, s, next_layout)
    if not ok then
      s.error = tostring(reason)
      s.redraw()
      return
    end
    s.saved, s.error, s.status = nil, nil, vim.fs.basename(s.path)
    -- Resizing the backing buffer changes its topline. Restore the page
    -- before scheduling work so a zoom near the end never renders page one.
    s.restoring = anchor ~= nil
    s.redraw()
    s.restoring = false
    viewer.restore(s, anchor)
  end

  function s.request()
    if s.closed then
      return
    end
    s.timer:start(80, 0, vim.schedule_wrap(s.configure))
  end

  function s.open_settings()
    if s.popup then
      return s.popup.focus()
    end
    s.popup = require("docshow.settings").open(s, function()
      windows[s.popup.winid] = nil
      s.popup = nil
    end)
    windows[s.popup.winid] = s
  end
  function s.diagnostics()
    view.diagnostics(s)
  end
  function s.dismiss()
    if s.closed or not api.nvim_win_is_valid(pane) then
      return
    end
    api.nvim_set_current_win(pane)
    local other_pane = vim.iter(api.nvim_tabpage_list_wins(0)):any(function(win)
      return win ~= pane and api.nvim_win_get_config(win).relative == ""
    end)
    if other_pane or #api.nvim_list_tabpages() > 1 then
      api.nvim_win_close(pane, false)
    elseif vim.fn.bufnr("#") > 0 and vim.fn.bufnr("#") ~= s.buf and vim.fn.buflisted(vim.fn.bufnr("#")) == 1 then
      vim.cmd("buffer #")
    else
      vim.cmd("enew")
    end
  end

  function s.close()
    if s.closed then
      return
    end
    s.closed = true
    if api.nvim_win_is_valid(pane) and api.nvim_buf_is_valid(s.buf) then
      doc.positions[tostring(pane)] =
        { anchor = viewer.anchor(s), fit = s.fit, zoom = s.zoom, pan = s.pan, style = s.style }
    end
    if s.popup then
      s.popup.unmount()
    end
    windows[pane], windows[s.app.winid], doc.views[s] = nil, nil, nil
    s.timer:close()
    s.unsubscribe()
    pages.clear(s)
    worker.release(s)
    s.app.unmount()
    if api.nvim_buf_is_valid(s.body) then
      api.nvim_buf_delete(s.body, { force = true })
    end
  end

  s.redraw()
  s.app = require("fibrous.inline.mount").window(view.component, { session = s }, {
    winid = pane,
    mode = "fixed",
    forward_focus = false,
    on_unmount = function()
      vim.schedule(s.close)
    end,
  })
  windows[s.app.winid] = s
  vim.wo[s.app.winid].winfixbuf = true
  local function focus_page()
    if not s.closed and api.nvim_win_is_valid(pane) then
      api.nvim_set_current_win(pane)
    end
  end
  for _, buf in ipairs({ s.app.bufnr, s.body }) do
    vim.keymap.set("n", "q", s.dismiss, { buffer = buf })
    vim.keymap.set("n", "<Tab>", focus_page, { buffer = buf, nowait = true })
  end
  vim.keymap.set("n", "<Esc>", focus_page, { buffer = s.app.bufnr, nowait = true })
  -- The real pane owns :edit, :split and the alternate file. A click on the
  -- image should keep those commands operating on that pane.
  api.nvim_create_autocmd("WinEnter", {
    buffer = s.body,
    callback = function()
      vim.schedule(function()
        if api.nvim_get_current_buf() == s.body then
          focus_page()
        end
      end)
    end,
  })
  s.unsubscribe = image.on_change(s.request)
  s.configure()
end

local function attach(buf, pane)
  local path = api.nvim_buf_get_name(buf)
  local doc = documents[buf]
  if not doc then
    doc = require("docshow.pdf_worker").open(path)
    doc.positions = vim.b[buf].docshow_positions or {}
    documents[buf] = doc
  end
  local defaults = config.defaults()
  local s = {
    buf = buf,
    path = path,
    pane = pane,
    body = api.nvim_create_buf(false, true),
    timer = vim.uv.new_timer(),
    visible = {},
    doc = doc,
    error = doc.error,
    status = "Opening PDF…",
    style = {
      colors = defaults.pdf.colors,
      preserve_images = defaults.pdf.preserve_images,
      paper_effects = defaults.style.paper_effects,
    },
  }
  vim.bo[s.body].modifiable = false
  vim.bo[s.body].undolevels = -1
  require("docshow.viewer").init(s, { colors = config.authored_colors })
  local old = doc.positions[tostring(pane)]
  if old then
    s.saved, s.fit, s.zoom, s.pan, s.style = old.anchor, old.fit, old.zoom, old.pan, old.style
  end
  windows[pane], doc.views[s] = s, true
  show(s)
end

local function reconcile()
  for buf, doc in pairs(documents) do
    for s in pairs(doc.views) do
      if doc.stale or not api.nvim_win_is_valid(s.pane) or api.nvim_win_get_buf(s.pane) ~= buf then
        s.close()
      end
    end
    if not next(doc.views) then
      if api.nvim_buf_is_valid(buf) then
        vim.b[buf].docshow_positions = doc.positions
      end
      doc.close()
      documents[buf] = nil
    end
  end
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if not windows[win] and api.nvim_win_get_config(win).relative == "" then
      local buf = api.nvim_win_get_buf(win)
      if vim.b[buf].docshow_pdf then
        attach(buf, win)
      end
    end
  end
end

local queued
local function schedule()
  if queued then
    return
  end
  queued = true
  vim.schedule(function()
    queued = false
    reconcile()
  end)
end

local function read(ev)
  local buf = ev.buf
  if documents[buf] then
    documents[buf].stale = true
  end
  local bo = vim.bo[buf]
  bo.buftype, bo.swapfile, bo.buflisted = "nowrite", false, true
  bo.modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, { "" })
  bo.modified, bo.readonly, bo.modifiable = false, true, false
  vim.b[buf].docshow_pdf = true
  bo.filetype = "pdf"
  for _, key in ipairs({ "j", "k", "h", "l", "<C-d>", "<C-u>", "gg", "G", "+", "-", "=", "<Tab>", "q" }) do
    vim.keymap.set("n", key, function()
      local s = windows[api.nvim_get_current_win()]
      if not s then
        return
      end
      if key == "q" then
        s.dismiss()
      else
        s.move(key, vim.v.count)
      end
    end, { buffer = buf, nowait = true })
  end
  schedule()
end

function M.register(enabled)
  if reader then
    api.nvim_del_autocmd(reader)
    reader = nil
  end
  if enabled then
    reader = api.nvim_create_autocmd("BufReadCmd", {
      group = group,
      pattern = "*.[pP][dD][fF]",
      callback = read,
    })
  end
end

function M.open(path)
  path = vim.fs.abspath(vim.fs.normalize(path))
  assert(vim.fn.filereadable(path) == 1, "Cannot read PDF: " .. path)
  if not path:lower():match("%.pdf$") then
    local file = assert(io.open(path, "rb"))
    local header = file:read(1024)
    file:close()
    assert(header and header:find("%PDF-", 1, true), "Expected a PDF file")
  end
  local buf = vim.fn.bufadd(path)
  assert(not vim.bo[buf].modified, "Save changes before opening this buffer as a PDF")
  -- Explicitly opened PDFs keep :edit! support even with auto-open disabled.
  if not (reader and path:lower():match("%.pdf$")) and not vim.b[buf].docshow_explicit then
    event("BufReadCmd", {
      buffer = buf,
      callback = function(ev)
        if not reader or not ev.file:lower():match("%.pdf$") then
          read(ev)
        end
      end,
    })
    vim.b[buf].docshow_explicit = true
  end
  local s = M.current(api.nvim_get_current_win())
  if s then
    api.nvim_set_current_win(s.pane)
  end
  vim.cmd.buffer(buf)
  if not vim.b[buf].docshow_pdf then
    read({ buf = buf })
  end
  schedule()
end

event({ "BufWinEnter", "BufWinLeave", "BufEnter", "WinEnter", "WinNew", "TabEnter" }, {
  callback = function(ev)
    if next(documents) or vim.b[ev.buf].docshow_pdf then
      schedule()
    end
  end,
})
event("WinClosed", {
  callback = function(ev)
    if windows[tonumber(ev.match)] then
      schedule()
    end
  end,
})
event("WinScrolled", {
  callback = function()
    for _, doc in pairs(documents) do
      for s in pairs(doc.views) do
        if vim.v.event[tostring(s.body_win)] then
          vim.schedule(function()
            if not s.closed then
              require("docshow.viewer").draw(s)
            end
          end)
        end
      end
    end
  end,
})
event({ "WinResized", "VimResized", "ColorScheme" }, {
  callback = function()
    for _, doc in pairs(documents) do
      for s in pairs(doc.views) do
        s.request()
      end
    end
  end,
})
event("VimLeavePre", {
  callback = function()
    for _, doc in pairs(documents) do
      for s in pairs(doc.views) do
        s.close()
      end
      doc.close()
    end
  end,
})
return M
