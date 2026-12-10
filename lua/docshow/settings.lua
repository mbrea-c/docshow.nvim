local M = {}
function M.open(session, on_unmount)
  return require("fibrous.typeset.settings").open(session.style, {
    change = function(style)
      if not session.closed then
        session.style = style
        session.request()
      end
    end,
    close = function()
      on_unmount()
      if not session.closed then session.app.focus() end
    end,
  })
end
return M
