local style = require("fibrous.typeset.style")
local M = {
  papers = { "Dynamic", "A4", "A5", "Letter" },
  colors = style.colors,
}

local builtin = {
  paper = "Dynamic",
  lock_scrolling = true,
  remote_images = true,
  style = { colors = "Editor", page_numbering = false },
}
local defaults = builtin

M.valid_size = style.valid_size

function M.setup(opts)
  if opts == nil then
    opts = {}
  end
  vim.validate("docshow options", opts, "table")
  local config = vim.tbl_deep_extend("force", vim.deepcopy(builtin), opts)
  assert(vim.tbl_contains(M.papers, config.paper), "docshow: unknown paper size")
  vim.validate("lock_scrolling", config.lock_scrolling, "boolean")
  vim.validate("remote_images", config.remote_images, "boolean")
  config.style = style.normalize(config.style)
  defaults = vim.deepcopy(config)
end

function M.defaults()
  return vim.deepcopy(defaults)
end

return M
