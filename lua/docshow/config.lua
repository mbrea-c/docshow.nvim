local M = {
  papers = { "Dynamic", "A4", "A5", "Letter" },
  colors = { "Editor", "Print", "Paper" },
}

local builtin = {
  paper = "Dynamic",
  lock_scrolling = true,
  style = { colors = "Editor", heading_numbering = false, page_numbering = false },
}
local defaults = builtin

function M.valid_size(size)
  return type(size) == "number" and size > 0 and size < math.huge
end

function M.setup(opts)
  if opts == nil then
    opts = {}
  end
  vim.validate("docshow options", opts, "table")
  local config = vim.tbl_deep_extend("force", vim.deepcopy(builtin), opts)
  assert(vim.tbl_contains(M.papers, config.paper), "docshow: unknown paper size")
  vim.validate("lock_scrolling", config.lock_scrolling, "boolean")
  vim.validate("style", config.style, "table")
  local style = config.style
  vim.validate("style.heading_numbering", style.heading_numbering, "boolean")
  vim.validate("style.page_numbering", style.page_numbering, "boolean")
  assert(vim.tbl_contains(M.colors, style.colors), "docshow: style.colors must be Editor, Print or Paper")
  assert(
    style.font_size == nil or M.valid_size(style.font_size),
    "docshow: font_size must be a positive number"
  )
  for _, key in ipairs({ "body_font", "heading_font", "code_font" }) do
    if style[key] ~= nil then
      vim.validate("style." .. key, style[key], "string")
      style[key] = vim.trim(style[key])
      assert(style[key] ~= "" and not style[key]:find("%c"), "docshow: expected a font family in " .. key)
    end
  end
  if style.paper_effects ~= nil then style.paper_effects = require("fibrous.typeset.paper").settings(style.paper_effects) end
  defaults = vim.deepcopy(config)
end

function M.defaults()
  return vim.deepcopy(defaults)
end

return M
