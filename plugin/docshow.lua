if vim.g.loaded_docshow then
  return
end
vim.g.loaded_docshow = true
vim.api.nvim_create_user_command("Docshow", function(cmd)
  local args = cmd.fargs
  local format, action, entry, root = unpack(args)
  local docshow = require("docshow")
  if #args == 1 and format == "toggle" then
    docshow.toggle()
  elseif format == "markdown" and #args == 2 and action == "toggle" then
    docshow.toggle("markdown")
  elseif format == "markdown" and #args == 2 and action == "scratch" then
    docshow.scratch()
  elseif format == "typst" and #args <= 4 and action == "toggle" then
    docshow.toggle("typst", entry, root)
  elseif format == "typst" and #args == 2 and action == "source" then
    docshow.jump_source()
  else
    error("Use :Docshow toggle, :Docshow markdown toggle|scratch, :Docshow typst toggle [entry [root]], or :Docshow typst source")
  end
end, {
  nargs = "+",
  desc = "Preview a Markdown or Typst document",
  complete = function(lead, cmd)
    local choices = { "markdown", "typst", "toggle" }
    if cmd:match("^%s*Docshow%s+typst%s+toggle%s+") then
      return vim.fn.getcompletion(lead, "file")
    elseif cmd:match("^%s*Docshow%s+typst%s+") then
      choices = { "toggle", "source" }
    elseif cmd:match("^%s*Docshow%s+markdown%s+") then
      choices = { "toggle", "scratch" }
    end
    return vim.tbl_filter(function(word)
      return vim.startswith(word, lead)
    end, choices)
  end,
})
