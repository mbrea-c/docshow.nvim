local api = vim.api
local ui = require("fibrous.inline.components")
local mount = require("fibrous.inline.mount")
local config = require("docshow.config")
local render = require("docshow.render")
local M = {}

local automatic = "Automatic"
local font_presets = vim.list_extend({ automatic }, require("docshow.fonts").generic)
local fonts =
  { { "Body font", "body_font" }, { "Heading font", "heading_font" }, { "Code font", "code_font" } }

function M.open(session, on_unmount)
  local original = vim.deepcopy(session.style)
  local draft = vim.deepcopy(original)
  local applied, previewed = false, false
  local size = draft.font_size and tostring(draft.font_size) or automatic
  local width = math.max(1, math.min(50, vim.o.columns - 4))
  local stacked = width < 30
  local field_width = math.max(1, width - (stacked and 2 or 16))
  local choices = font_presets
  local allow_unlisted = true
  local message, handle
  local font_status = "Loading fonts…"

  local function preview()
    if draft.colors == "Paper" then
      draft.paper_effects = require("fibrous.typeset.paper").settings(draft.paper_effects)
    end
    if previewed or draft.colors == "Paper" then
      local style = vim.deepcopy(original)
      style.colors, style.paper_effects = draft.colors, vim.deepcopy(draft.paper_effects)
      if not vim.deep_equal(style, session.style) then
        session.style = style
        previewed = true
        session.request()
      end
    end
    handle.set_props({})
  end

  local function close()
    handle.unmount()
  end

  local function apply()
    local number = tonumber(size)
    if size ~= automatic and not config.valid_size(number) then
      message = "Enter a positive size in points."
      handle.set_props({})
      return
    end
    applied = true
    draft.font_size = number
    if not vim.deep_equal(draft, session.style) then
      session.style = vim.deepcopy(draft)
      session.request()
    end
    close()
  end

  local function field(label, value, options, free_text, select)
    return {
      comp = stacked and ui.col or ui.row,
      props = { gap = stacked and 0 or 1 },
      children = {
        { comp = ui.label, props = { text = label, width = 13 } },
        {
          comp = ui.dropdown,
          props = {
            value = value,
            options = options,
            width = field_width,
            free_text = free_text,
            max_height = 5,
            on_select = select,
          },
        },
      },
    }
  end

  local function checkbox(label, key)
    return {
      comp = ui.checkbox,
      props = {
        label = label,
        checked = draft[key],
        on_toggle = function(checked)
          draft[key] = checked
          handle.set_props({})
        end,
      },
    }
  end

  local function form()
    local rows = {}
    for _, spec in ipairs(fonts) do
      local key = spec[2]
      rows[#rows + 1] = field(spec[1], draft[key] or automatic, choices, allow_unlisted, function(value)
        if value == automatic or value == "" then
          draft[key] = nil
        else
          draft[key] = value
        end
      end)
    end
    local sizes = { automatic, "9", "10", "11", "12", "14", "16", "18", "20", "24" }
    if not vim.tbl_contains(sizes, size) then
      sizes[#sizes + 1] = size
    end
    rows[#rows + 1] = field("Size (pt)", size, sizes, true, function(value)
      size = value
    end)
    rows[#rows + 1] = field("Colors", draft.colors, config.colors, false, function(value)
      draft.colors = value
      preview()
    end)
    if draft.colors == "Paper" then
      draft.paper_effects = draft.paper_effects or require("fibrous.typeset.paper").settings()
      rows[#rows + 1] =
        { comp = ui.label, props = { text = "Paper settings", style = { text_hl = "Title" } } }
      for _, item in ipairs({
        { "grain", "Fibre texture" },
        { "bleed", "Ink bleed" },
        { "crease", "Creases" },
        { "coffee", "Coffee stains" },
      }) do
        local effect = draft.paper_effects[item[1]]
        rows[#rows + 1] = {
          comp = ui.checkbox,
          props = {
            label = item[2],
            checked = effect.on,
            on_toggle = function(on)
              effect.on = on
              preview()
            end,
          },
        }
        if effect.on then
          rows[#rows + 1] = field(
            "Strength (%)",
            tostring(effect.amount),
            { "0", "25", "50", "75", "100" },
            true,
            function(value)
              local amount = tonumber(value)
              if amount and amount % 1 == 0 and amount >= 0 and amount <= 100 then
                effect.amount, message = amount, nil
                preview()
              else
                message = "Enter a whole percentage from 0 to 100."
                handle.set_props({})
              end
            end
          )
          if effect.count then
            rows[#rows + 1] = field(
              "Per 24 sheets",
              tostring(effect.count),
              { "1", "2", "6", "24" },
              false,
              function(value)
                effect.count = tonumber(value)
                preview()
              end
            )
          end
        end
      end
    end
    rows[#rows + 1] = checkbox("Number headings", "heading_numbering")
    rows[#rows + 1] = checkbox("Show page numbers", "page_numbering")
    rows[#rows + 1] = {
      comp = ui.label,
      props = {
        text = message or font_status or "",
        style = { text_hl = message and "DiagnosticWarn" or "Comment" },
      },
    }
    rows[#rows + 1] = {
      comp = ui.row,
      props = { gap = 2 },
      children = {
        { comp = ui.button, props = { label = "Apply", on_press = apply } },
        { comp = ui.button, props = { label = "Cancel", on_press = close } },
      },
    }
    return { comp = ui.col, props = { style = { padding = 1 } }, children = rows }
  end

  handle = mount.floating(form, {}, {
    width = width,
    height = math.max(1, math.min(stacked and 16 or 11, vim.o.lines - vim.o.cmdheight - 2)),
    mode = "scroll",
    border = "rounded",
    zindex = 80,
    on_unmount = function()
      if previewed and not applied and not session.closed and not vim.deep_equal(original, session.style) then
        session.style = original
        session.request()
      end
      on_unmount()
      if not session.closed then
        session.app.focus()
      end
    end,
  })
  api.nvim_win_set_config(handle.winid, { title = " Preview settings ", title_pos = "center" })
  for _, key in ipairs({ "q", "<Esc>" }) do
    vim.keymap.set("n", key, close, { buffer = handle.bufnr, nowait = true })
  end
  -- Start widget navigation at the first field, even when the action buttons
  -- are closer to the upper-left cell than the value column is.
  api.nvim_win_set_cursor(handle.winid, { stacked and 3 or 2, stacked and 1 or 15 })
  handle.focus()
  render.fonts(function(installed)
    if not api.nvim_win_is_valid(handle.winid) then
      return
    end
    local unique = {}
    for _, name in ipairs(installed or {}) do
      unique[name] = true
    end
    for _, spec in ipairs(fonts) do
      local name = draft[spec[2]]
      if name then
        unique[name] = true
      end
    end
    for _, preset in ipairs(font_presets) do
      unique[preset] = nil
    end
    local names = vim.tbl_keys(unique)
    table.sort(names)
    choices = vim.list_extend(vim.list_slice(font_presets), names)
    allow_unlisted = not installed or #installed == 0
    font_status = allow_unlisted and "Font list unavailable. Type a family name." or nil
    handle.set_props({})
  end)
  return handle
end

return M
