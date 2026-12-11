local api = vim.api
local image = require("fibrous.image")
local mount = require("fibrous.inline.mount")
local render = require("docshow.render")
local pages = require("docshow.pages")
local view = require("docshow.view")
local config = require("docshow.config")
local settings = require("docshow.settings")
local M = { setup = config.setup }
local sessions = {}
local page_buffers = {}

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
    local session = sessions[win] or page_buffers[api.nvim_win_get_buf(win)]
    if session then
      return session
    end
    win = vim.w[win].fibrous_anchor or api.nvim_win_get_config(win).win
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
  local defaults = config.defaults()
  local s = {
    source = source,
    buf = srcbuf,
    pane = pane,
    body = body,
    cwd = cwd,
    lock = defaults.lock_scrolling,
    paper = defaults.paper,
    style = defaults.style,
    status = "Waiting to render",
    visible = {},
    revision = 0,
    timer = assert(vim.uv.new_timer()),
  }
  local group = api.nvim_create_augroup("DocshowPreview" .. source, { clear = true })
  sessions[source], sessions[pane], page_buffers[body] = s, s, s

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

  -- WinScrolled reports input and programmatic scrolls asynchronously. Remember the
  -- actual destination topline so its follow-up event cannot drive the other pane back.
  local expected = {}
  local leader = source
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
    if driver == body_win then
      target, line = source, render.line(s.result, top)
    else
      target, line = body_win, render.row(s.result, top)
    end
    local info = vim.fn.getwininfo(target)[1]
    line = math.min(line, api.nvim_buf_line_count(api.nvim_win_get_buf(target)))
    if line == info.topline then
      return
    end
    expected[target] = api.nvim_win_call(target, function()
      local v = vim.fn.winsaveview()
      -- Keep the editing cursor when it can stay on screen. Otherwise move it
      -- just far enough for Neovim to accept the new viewport.
      v.lnum = math.max(line, math.min(v.lnum, line + info.height - 1))
      v.topline, v.skipcol, v.topfill = line, 0, 0
      vim.fn.winrestview(v)
      -- line("w0") validates the restored view, including scrolloff and wraps.
      -- getwininfo() here can still report the requested row until redraw.
      return vim.fn.line("w0")
    end)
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
    return render.options(math.min(296, api.nvim_win_get_width(pane)), image.cell_px(), s.paper, s.style)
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
    s.layout = layout()
    local text = table.concat(lines, "\n") .. "\n"
    local geometry = vim.deepcopy(s.layout)
    geometry.effects = nil
    local reuse = s.result and not vim.deep_equal(s.layout.effects, s.result.effects)
      and s.result.source_text == text and s.result.base_dir == directory
      and vim.deep_equal(s.result.geometry, geometry) and s.result or nil
    local seed = name ~= "" and name or tostring(srcbuf)
    local previous = not reuse and s.layout.effects and not s.layout.dynamic and s.result
      and s.result.seed == seed and vim.deep_equal(s.result.geometry, geometry)
      and vim.deep_equal(s.result.effects, s.layout.effects) and s.result.dir or nil
    s.running, s.status = true, "Queued"
    s.redraw()
    s.cancel = render.start(
      {
        text = text, cwd = directory, layout = s.layout, reuse = reuse, previous = previous,
        allow_raw = true, remote_images = defaults.remote_images, seed = seed,
      },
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
          result.source_text, result.geometry, result.base_dir = text, geometry, directory
          result.seed, result.effects = seed, s.layout.effects
          local restore
          if old and leader == s.body_win and s.lock and not vim.deep_equal(old.geometry, geometry)
              and s.body_win and api.nvim_win_is_valid(s.body_win) then
            restore = render.line(old, vim.fn.getwininfo(s.body_win)[1].topline)
          end
          result.lines = #lines
          s.result = result
          if restore then
            pages.draw(s)
            api.nvim_win_call(s.body_win, function()
              local row = render.row(result, restore)
              vim.fn.winrestview({topline = row, lnum = row})
            end)
          end
          s.status = ("%d %s · %d ms"):format(
            #result.pages,
            #result.pages == 1 and "page" or "pages",
            math.floor((vim.uv.hrtime() - started) / 1e6)
          )
        end
        s.redraw()
        if result then
          s.sync()
          pages.draw(s)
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
    pages.draw(s)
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
