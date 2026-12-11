local ui = require("fibrous.inline.components")
local M = {}
local function label(text, hl)
  return { comp = ui.label, props = { text = text, style = { text_hl = hl } } }
end

function M.component(_, props)
  local s = props.session
  local lock = {
    comp = ui.checkbox,
    props = {
      label = "Lock scrolling",
      checked = s.lock,
      on_toggle = function()
        s.lock = not s.lock
        s.redraw()
        s.sync(s.source)
      end,
    },
  }
  local paper = {
    comp = ui.dropdown,
    props = {
      value = s.paper,
      options = require("docshow.config").papers,
      width = 11,
      on_select = function(value)
        s.paper = value
        s.request()
      end,
    },
  }
  local settings = { comp = ui.button, props = { label = "Settings", on_press = s.open_settings } }
  if s.project then
    paper = {
      comp = ui.checkbox,
      props = {
        label = "Paper",
        checked = s.style.colors == "Paper",
        on_toggle = function()
          s.style.colors = s.style.colors == "Paper" and "Print" or "Paper"
          s.redraw()
          s.request()
        end,
      },
    }
    settings = { comp = ui.button, props = { label = "Source", on_press = s.jump_source } }
  end
  local controls = { comp = ui.row, props = { gap = 1 }, children = { paper, settings, lock } }
  local status = s.status
  if s.error then
    status = s.error:match("[^\r\n]+") or "Render failed"
  end
  local status_row = { comp = ui.row, props = { gap = 1 }, children = {} }
  if s.error then
    status_row.children[1] = { comp = ui.button, props = { label = "Details", on_press = s.diagnostics } }
  end
  if s.project then
    status = vim.fs.basename(s.project.entry) .. " · " .. status
  end
  table.insert(status_row.children, label(status, s.error and "DiagnosticError" or "Comment"))
  local children = { controls, status_row }
  if s.narrow then
    controls.children = { paper, settings }
    table.insert(children, 2, lock)
  end
  if s.unsupported then
    table.insert(
      children,
      label("Images need a Kitty-compatible terminal with true color.", "DiagnosticInfo")
    )
  end
  table.insert(
    children,
    {
      comp = ui.typeset_markdown,
      props = {viewport = s},
    }
  )
  return { comp = ui.col, children = children }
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
  local win = vim.api.nvim_open_win(
    buf,
    true,
    {
      relative = "editor",
      style = "minimal",
      border = "rounded",
      title = " Render diagnostics ",
      row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
      col = math.max(0, math.floor((vim.o.columns - width) / 2) - 1),
      width = width,
      height = height,
    }
  )
  vim.keymap.set("n", "q", function()
    vim.api.nvim_win_close(win, true)
  end, { buffer = buf })
end
return M
