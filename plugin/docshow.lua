if vim.g.loaded_docshow then
  return
end
vim.g.loaded_docshow = true
require("docshow.pdf").register(require("docshow.config").defaults().pdf.auto_open)
vim.api.nvim_create_user_command("Docshow", function(cmd)
  local args = cmd.fargs
  local format, action, entry, root = unpack(args)
  local docshow = require("docshow")
  if #args == 1 and format == "toggle" then
    docshow.toggle()
  elseif format == "pdf" and action == "open" and #args == 3 then
    require("docshow.pdf").open(entry)
  elseif format == "markdown" and #args == 2 and action == "toggle" then
    docshow.toggle("markdown")
  elseif format == "markdown" and #args == 2 and action == "scratch" then
    docshow.scratch()
  elseif format == "typst" and #args <= 4 and action == "toggle" then
    docshow.toggle("typst", entry, root)
  elseif format == "typst" and #args == 2 and action == "source" then
    docshow.jump_source()
  else
    error("Use :Docshow pdf open <path>, :Docshow toggle, :Docshow markdown toggle|scratch, :Docshow typst toggle [entry [root]], or :Docshow typst source")
  end
end, {
  nargs = "+",
  desc = "View a PDF or preview a Markdown or Typst document",
  complete = function(lead, cmd)
    local choices = { "markdown", "typst", "pdf", "toggle" }
    if cmd:match("^%s*Docshow%s+pdf%s+open%s+") or cmd:match("^%s*Docshow%s+typst%s+toggle%s+") then
      return vim.fn.getcompletion(lead, "file")
    elseif cmd:match("^%s*Docshow%s+pdf%s+") then
      choices = { "open" }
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
