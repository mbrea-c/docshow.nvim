if vim.g.loaded_docshow then
  return
end
vim.g.loaded_docshow = true
vim.api.nvim_create_user_command("Docshow", function(cmd)
  local format, action = unpack(cmd.fargs)
  if #cmd.fargs ~= 2 or format ~= "markdown" or (action ~= "toggle" and action ~= "scratch") then
    error("Usage: :Docshow markdown toggle|scratch")
  end
  require("docshow")[action]()
end, {
  nargs = "+",
  desc = "Preview a Markdown buffer",
  complete = function(lead, cmd)
    local choices = cmd:match("^%s*Docshow%s+markdown%s+") and { "toggle", "scratch" } or { "markdown" }
    return vim.tbl_filter(function(word)
      return vim.startswith(word, lead)
    end, choices)
  end,
})
