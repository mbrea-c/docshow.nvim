local M = {}
function M.open(session, on_unmount)
  local caps = session.capabilities
  local initial = vim.deepcopy(session.style)
  if caps.papers then
    initial.paper = session.paper
  end
  return require("fibrous.typeset.settings").open(initial, {
    typography = caps.typography == true,
    papers = caps.papers,
    colors = caps.colors,
    change = function(style)
      if session.closed then
        return
      end
      session.style = vim.deepcopy(style)
      if caps.papers then
        session.paper, session.style.paper = style.paper, nil
        if style.paper == "Dynamic" and session.fit == "Fit page" then
          session.fit = "Fit width"
        end
      end
      session.request()
      session.redraw()
    end,
    close = function()
      on_unmount()
      if not session.closed then
        session.app.focus()
      end
    end,
  })
end
return M
