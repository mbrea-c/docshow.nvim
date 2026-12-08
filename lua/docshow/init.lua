local api = vim.api
local image = require("fibrous.image")
local mount = require("fibrous.inline.mount")
local render = require("docshow.render")
local pages = require("docshow.pages")
local view = require("docshow.view")
local M = {}
local sessions = {}

-- Buffer callbacks stay installed until Neovim unloads the source. Keep one
-- subscription per buffer and drop its reference to a preview as soon as it closes.
local sources = {}
local function watch_source(session)
  local buf = session.buf
  local previews = sources[buf]
  if not previews then
    previews = {}
    sources[buf] = previews
    local function changed()
      for preview in pairs(previews) do
        preview.request()
      end
    end
    api.nvim_buf_attach(buf, false, {
      on_lines = changed,
      on_reload = changed,
      on_detach = function()
        sources[buf] = nil
        for preview in pairs(previews) do
          vim.schedule(preview.close)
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
    if sessions[win] then
      return sessions[win]
    end
    win = api.nvim_win_get_config(win).win
  end
end

local function open()
  local source = api.nvim_get_current_win()
  local srcbuf = api.nvim_win_get_buf(source)
  local cwd = api.nvim_win_call(source, vim.fn.getcwd)
  vim.cmd("rightbelow vnew")
  local pane = api.nvim_get_current_win()
  local backing = api.nvim_win_get_buf(pane)
  vim.bo[backing].buftype = "nofile"
  vim.bo[backing].bufhidden = "hide"
  vim.bo[backing].swapfile = false
  vim.bo[backing].buflisted = false
  local body = api.nvim_create_buf(false, true)
  vim.bo[body].modifiable = false
  local s = {
    source = source,
    buf = srcbuf,
    pane = pane,
    body = body,
    cwd = cwd,
    lock = true,
    paper = "Dynamic",
    colors = "Editor",
    status = "Waiting to render",
    visible = {},
    revision = 0,
    timer = assert(vim.uv.new_timer()),
  }
  local group = api.nvim_create_augroup("DocshowPreview" .. source, { clear = true })
  sessions[source], sessions[pane] = s, s

  function s.redraw()
    if s.closed or not api.nvim_win_is_valid(pane) then
      return
    end
    s.unsupported = image.provider().provider ~= "kitty"
    s.narrow = api.nvim_win_get_width(pane) < 41
    if s.app then
      s.app.set_props({ session = s })
      pages.draw(s)
    end
  end

  function s.sync()
    if
      not s.lock
      or not s.result
      or not s.rows
      or not s.body_win
      or s.closed
      or not api.nvim_win_is_valid(s.body_win)
      or not api.nvim_win_is_valid(source)
    then
      return
    end
    local info = vim.fn.getwininfo(source)[1]
    local row = render.row(s.result, info.topline, s.rows, s.result.lines)
    api.nvim_win_call(s.body_win, function()
      vim.fn.winrestview({ topline = row, lnum = row, col = 0 })
    end)
    pages.draw(s)
  end

  local function layout()
    return render.options(math.min(296, api.nvim_win_get_width(pane)), image.cell_px(), s.paper, s.colors)
  end
  local function start()
    if s.closed or s.running or not api.nvim_win_is_valid(pane) or not api.nvim_buf_is_valid(srcbuf) then
      return
    end
    s.due = false
    if image.provider().provider ~= "kitty" then
      s.status = "Waiting for image support"
      s.redraw()
      return
    end
    local rev = s.revision
    local lines = api.nvim_buf_get_lines(srcbuf, 0, -1, false)
    local name = api.nvim_buf_get_name(srcbuf)
    local directory = name ~= "" and vim.fs.dirname(name) or cwd
    local started = vim.uv.hrtime()
    s.settings = layout()
    s.running, s.status = true, "Rendering…"
    s.redraw()
    s.cancel = render.start(
      { text = table.concat(lines, "\n") .. "\n", cwd = directory, settings = s.settings },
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
        local old = s.result
        s.error = err
        if result then
          result.lines = #lines
          s.result = result
          s.status = ("%d %s · %d ms"):format(
            #result.pages,
            #result.pages == 1 and "page" or "pages",
            math.floor((vim.uv.hrtime() - started) / 1e6)
          )
        end
        s.redraw()
        s.sync()
        if result and old then
          vim.fn.delete(old.dir, "rf")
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

  function s.close()
    if s.closed then
      return
    end
    s.closed = true
    sessions[source], sessions[pane] = nil, nil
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
  s.unsubscribe = image.on_change(function()
    if s.closed then
      return
    end
    s.redraw()
    s.request()
  end)
  s.unwatch = watch_source(s)
  local function event(names, opts)
    opts.group = group
    api.nvim_create_autocmd(names, opts)
  end
  event("BufFilePost", { buffer = srcbuf, callback = s.request })
  event("WinClosed", {
    pattern = tostring(source),
    callback = function()
      vim.schedule(s.close)
    end,
  })
  event("BufWinLeave", {
    buffer = srcbuf,
    callback = function()
      vim.schedule(function()
        if
          not s.closed and (not api.nvim_win_is_valid(source) or api.nvim_win_get_buf(source) ~= srcbuf)
        then
          s.close()
        end
      end)
    end,
  })
  event("WinScrolled", {
    callback = function()
      if s.closed then
        return
      end
      if vim.v.event[tostring(source)] then
        s.sync()
      end
      pages.draw(s)
    end,
  })
  event({ "WinResized", "ColorScheme" }, {
    callback = function()
      vim.schedule(function()
        if s.closed or not api.nvim_win_is_valid(pane) then
          return
        end
        if s.settings ~= layout() then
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

function M.toggle()
  local current = M.current()
  if current then
    current.close()
    return
  end
  return open()
end

function M.scratch()
  vim.cmd("tabnew")
  vim.bo.buftype = "nofile"
  vim.bo.bufhidden = "hide"
  vim.bo.swapfile = false
  vim.bo.filetype = "markdown"
  return open()
end

return M
