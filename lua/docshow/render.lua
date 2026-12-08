-- One immutable Markdown revision per render. Only the visible PNGs are read
-- into Neovim; all page files stay available until the next successful swap.
local M = {}
local pandoc = "pandoc"
local typst = "typst"
local filter = vim.fs.joinpath(
  vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(debug.getinfo(1, "S").source:sub(2))))),
  "filters",
  "positions.lua"
)

function M.options(width, cell, paper, colors)
  local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
  local light = vim.o.background == "light"
  local print_mode = colors == "Print"
  local fg = print_mode and 0 or normal.fg or (light and 0x202020 or 0xdedede)
  local bg = print_mode and 0xffffff or normal.bg or (light and 0xffffff or 0x202020)
  local size = ({ A4 = '"a4"', A5 = '"a5"', Letter = '"us-letter"' })[paper]
  -- 96 pixels per inch. Bound dynamic page height so an edit can reuse other pages.
  local width_pt = math.max(72, width * cell.w * 72 / 96)
  local settings = size and (size .. ", margin: 8%")
    or ("width: %.2fpt, height: %.2fpt, margin: 4%%"):format(width_pt, math.max(180, width_pt * 1.4))
  return ('#set page(%s, fill: rgb("#%06x"))\n#set text(fill: rgb("#%06x")%s)'):format(
    settings,
    bg,
    fg,
    size and "" or (", size: %.2fpt"):format(cell.h * 0.60)
  )
end

function M.start(opts, done)
  local dir = vim.fn.tempname()
  local job, stopped
  local function finish(result, err)
    if not result then
      vim.fn.delete(dir, "rf")
    end
    done(result, err)
  end
  local function run(argv, stdin, next_step)
    local ok, proc = pcall(
      vim.system,
      argv,
      { stdin = stdin, cwd = opts.cwd, text = true },
      vim.schedule_wrap(function(out)
        job = nil
        if stopped then
          return finish(nil, "Preview closed")
        end
        if out.code ~= 0 then
          return finish(
            nil,
            vim.trim(out.stderr ~= "" and out.stderr or (argv[1] .. " exited with code " .. out.code))
          )
        end
        local success, err = pcall(next_step, out.stdout)
        if not success then
          finish(nil, tostring(err))
        end
      end)
    )
    if ok then
      job = proc
    else
      finish(nil, tostring(proc))
    end
  end
  local function publish(json)
    local anchors = vim.json.decode(json)
    local pages = {}
    for file in vim.fs.dir(dir) do
      local n = tonumber(file:match("^page%-(%d+)%.png$"))
      if n then
        pages[n] = dir .. "/" .. file
      end
    end
    assert(#pages > 0, "Typst generated no pages")
    -- Page geometry is fixed throughout this document.
    local file = assert(io.open(pages[1], "rb"))
    local header = file:read(24)
    file:close()
    local px = assert(require("fibrous.image.dims").png(header), "Invalid Typst PNG")
    finish({ pages = pages, anchors = anchors, dir = dir, px = px }, nil)
  end
  local function convert(typ)
    run(
      { typst, "compile", "--root", opts.cwd, "--ppi", "96", "-", dir .. "/page-{p}.png" },
      typ,
      function()
        run(
          { typst, "query", "--root", opts.cwd, "--field", "value", "-", "<docshow-anchor>" },
          typ,
          publish
        )
      end
    )
  end
  local ok, err = pcall(function()
    assert(vim.fn.mkdir(dir, "p", 448) == 1, "Could not create preview directory")
    run(
      {
        pandoc,
        "--from",
        "commonmark_x+sourcepos+tex_math_dollars",
        "--to",
        "typst",
        "--template",
        vim.fs.joinpath(vim.fs.dirname(filter), "preview.typ"),
        "--lua-filter",
        filter,
      },
      opts.text,
      function(typ)
        convert(opts.settings .. "\n" .. typ)
      end
    )
  end)
  if not ok then
    finish(nil, tostring(err))
  end
  return function()
    stopped = true
    if job then
      job:kill(15)
    end
    vim.fn.delete(dir, "rf")
  end
end

-- Continuous position across pages, in rendered buffer rows (including page gaps).
function M.row(result, line, rows, lines)
  local prev = { line = 1, page = 1, y = 0 }
  local after
  for _, anchor in ipairs(result.anchors) do
    if anchor.line > line then
      after = anchor
      break
    end
    prev = anchor
  end
  local function row(a)
    return (a.page - 1) * (rows + 1) + a.y * 96 / 72 / result.px.h * rows
  end
  local last = #result.pages * (rows + 1) - 1
  local delta = ((after and row(after) or last) - row(prev))
    / math.max(1, (after and after.line or lines + 1) - prev.line)
  return math.max(1, math.min(last, 1 + math.floor(row(prev) + delta * (line - prev.line))))
end

return M
