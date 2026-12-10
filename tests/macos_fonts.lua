-- Exercise the Darwin branch even on Linux, with only the faces Typst reports.
vim.opt.runtimepath:prepend(vim.env.DOCSHOW_PATH or ".")
vim.opt.runtimepath:prepend(vim.env.FIBROUS_PATH or "../fibrous.nvim")
local has = vim.fn.has
vim.fn.has = function(feature)
  if feature == "mac" then
    return 1
  end
  return has(feature)
end

local function check(families, expected)
  local commands = {}
  vim.system = function(argv, _, done)
    commands[#commands + 1] = argv
    done({ code = 0, stdout = table.concat(families, "\n") })
  end
  package.loaded["docshow.fonts"] = nil
  package.loaded["fibrous.typeset.fonts"] = nil
  local matches
  require("docshow.fonts").load("typst", function(_, resolved)
    matches = resolved
  end)
  assert(vim.wait(2000, function()
    return matches ~= nil
  end))
  assert(vim.deep_equal(commands, { { "typst", "fonts" } }), vim.inspect(commands))
  assert(vim.deep_equal(matches, expected), vim.inspect(matches))
end

check({ "DejaVu Sans Mono", "Libertinus Serif", "Helvetica Neue", "Times", "Menlo" }, {
  ["sans-serif"] = "Helvetica Neue",
  serif = "Times",
  monospace = "Menlo",
})
check({ "DejaVu Sans", "Libertinus Serif", "DejaVu Sans Mono" }, {
  ["sans-serif"] = "DejaVu Sans",
  serif = "Libertinus Serif",
  monospace = "DejaVu Sans Mono",
})
print("macOS font selection passed")
