local ui = require("fibrous.inline.components")
local M = {}
local function label(text, hl)
  return { comp = ui.label, props = { text = text, style = { text_hl = hl } } }
end

function M.component(_, props)
  local s = props.session
  local function menu(value, options, width, key)
    return {
      comp = ui.dropdown,
      props = {
        value = value,
        options = options,
        width = width,
        on_select = function(v)
          s[key] = v
          s.request()
        end,
      },
    }
  end
  local lock = {
    comp = ui.checkbox,
    props = {
      label = "Lock scrolling",
      checked = s.lock,
      on_toggle = function()
        s.lock = not s.lock
        s.redraw()
        s.sync()
      end,
    },
  }
  local paper = menu(s.paper, { "Dynamic", "A4", "A5", "Letter" }, 11, "paper")
  local colors = menu(s.colors, { "Editor", "Print" }, 10, "colors")
  local controls = { comp = ui.row, props = { gap = 1 }, children = { paper, colors, lock } }
  local status = s.status
  if s.error then
    status = s.error:match("[^\r\n]+") or "Render failed"
  end
  local status_row = { comp = ui.row, props = { gap = 1 }, children = {} }
  if s.error then
    status_row.children[1] = { comp = ui.button, props = { label = "Details", on_press = s.diagnostics } }
  end
  table.insert(status_row.children, label(status, s.error and "DiagnosticError" or "Comment"))
  local children = { controls, status_row }
  if s.narrow then
    controls.children = { paper, colors }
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
      comp = ui.raw_buffer,
      props = {
        bufnr = s.body,
        grow = 1,
        height = 1,
        wrap = false,
        render = "always",
        capture_cursor = true,
      },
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
