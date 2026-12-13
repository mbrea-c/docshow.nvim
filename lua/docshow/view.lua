local ui = require("fibrous.inline.components")
local viewer = require("docshow.viewer")
local M = {}

local function button(label, action)
  return { comp = ui.button, props = { label = label, on_press = action } }
end

local function menu(value, options, width, select)
  return {
    comp = ui.dropdown,
    key = "menu:" .. value,
    props = { value = value, options = options, width = width, on_select = select },
  }
end

local function row(children)
  return { comp = ui.row, props = { gap = 1 }, children = children }
end

local function label(text, hl)
  return { comp = ui.label, props = { text = text, grow = 1, height = 1, wrap = false, style = { text_hl = hl } } }
end

function M.component(_, props)
  local s = props.session
  local width = vim.api.nvim_win_get_width(s.pane)
  local compact = width < 56
  local controls = {}
  if width >= 34 then
    table.insert(
      controls,
      menu(s.style.colors, s.capabilities.colors, 11, function(value)
        s.style.colors = value
        s.request()
        s.redraw()
      end)
    )
  end
  table.insert(controls, button("Settings", s.open_settings))
  local rows = { row(controls) }
  if compact then
    table.insert(
      controls,
      button(s.more and "Less" or "More", function()
        s.more = not s.more
        s.redraw()
      end)
    )
  end
  local navigation = {}
  if s.capabilities.source then
    local source = {
      {
        comp = ui.checkbox,
        props = {
          label = "Lock scrolling",
          checked = s.lock,
          on_toggle = function(checked)
            s.lock = checked
            s.redraw()
            s.sync(s.source)
          end,
        },
      },
      button("Source", s.jump_source),
    }
    if width >= 56 then
      vim.list_extend(controls, source)
    elseif not compact or s.more then
      table.insert(rows, row(source))
    end
  end

  local count = viewer.count(s.result)
  local dynamic = viewer.dynamic(s)
  if count > 0 and not dynamic then
    navigation = {
      button("‹", function()
        s.go(s.page - 1)
      end),
      button(("%d/%d"):format(s.page, count), function()
        vim.ui.input({ prompt = "Page number " }, function(value)
          s.go(tonumber(value))
        end)
      end),
      button("›", function()
        s.go(s.page + 1)
      end),
    }
  end

  if not compact or s.more then
    local zoom = {
      button("-", function()
        s.change_zoom(-10)
      end),
      menu(s.fit, dynamic and { "Fit width" } or { "Fit width", "Fit page" }, 12, s.change_zoom),
      button("+", function()
        s.change_zoom(10)
      end),
    }
    if compact then
      table.insert(rows, row(zoom))
    else
      vim.list_extend(navigation, zoom)
    end
  end
  local status = s.status
  if s.error then
    status = s.error:match("[^\r\n]+") or "Render failed"
    local details = button("Details", s.diagnostics)
    if width >= (s.capabilities.source and 68 or 48) then
      table.insert(controls, details)
    else
      table.insert(rows, row({ details }))
    end
  elseif s.project then
    status = vim.fs.basename(s.project.entry) .. " · " .. status
  end
  if width >= (s.capabilities.source and 114 or 86) then
    vim.list_extend(controls, navigation)
    navigation = {}
    table.insert(controls, label(status, s.error and "DiagnosticError" or "Comment"))
  elseif not s.error and width >= (s.capabilities.source and 80 or 52) then
    table.insert(controls, label(status, "Comment"))
  else
    table.insert(navigation, label(status, s.error and "DiagnosticError" or "Comment"))
  end
  if #navigation > 0 then
    -- Align the first button with the text in the appearance menu so
    -- widget mode starts on that menu when entering at column zero.
    table.insert(navigation, 1, { comp = ui.label, props = { text = " ", width = 1 } })
    table.insert(rows, row(navigation))
  end
  if s.unsupported then
    table.insert(rows, label("Images need a Kitty-compatible terminal with true color.", "DiagnosticInfo"))
  end
  table.insert(rows, { comp = ui.typeset_markdown, key = "document", props = { viewport = s } })
  return { comp = ui.col, children = rows }
end

function M.diagnostics(s)
  if not s.error then
    return
  end
  local lines = vim.split(s.error, "\n", { plain = true })
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].modifiable = false
  local width = math.max(1, math.min(vim.o.columns - 4, 95))
  local height = math.max(1, math.min(vim.o.lines - 5, #lines))
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    style = "minimal",
    border = "rounded",
    title = " Render diagnostics ",
    row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width) / 2) - 1),
    width = width,
    height = height,
  })
  vim.keymap.set("n", "q", function()
    vim.api.nvim_win_close(win, true)
  end, { buffer = buf })
end
return M
