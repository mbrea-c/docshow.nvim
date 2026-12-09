-- One immutable Markdown revision per render. Only the visible PNGs are read
-- into Neovim; all page files stay available until the next successful swap.
local fonts = require("docshow.fonts")
local M = {}
local pandoc = "pandoc"
local typst = "typst"
local filter = vim.fs.joinpath(
  vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(debug.getinfo(1, "S").source:sub(2))))),
  "filters",
  "positions.lua"
)

local sheets = { A4 = { "a4", 210 / 25.4 }, A5 = { "a5", 148 / 25.4 }, Letter = { "us-letter", 8.5 } }

function M.fonts(done)
  fonts.load(typst, done)
end

local function quote_family(family)
  return '"' .. family:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end

function M.options(width, cell, paper, style)
  local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
  local light = vim.o.background == "light"
  local print_mode = style.colors == "Print"
  local fg = print_mode and 0 or normal.fg or (light and 0x202020 or 0xdedede)
  local bg = print_mode and 0xffffff or normal.bg or (light and 0xffffff or 0x202020)
  -- Dynamic layout uses 96 logical pixels per inch. Raster density is independent:
  -- sample twice per terminal pixel in each direction, including on HiDPI screens.
  local raster_width = 2 * width * cell.w
  local sheet = sheets[paper]
  local ppi, page
  local size = style.font_size
  if sheet then
    page = ('"%s"'):format(sheet[1])
    ppi = raster_width / sheet[2]
  else
    local pixels = width * cell.w
    local rows = math.max(1, math.min(296, math.floor(math.max(240, pixels * 1.4) / cell.h + 0.5)))
    page = ("width: %.4fpt, height: %.4fpt"):format(pixels * 72 / 96, rows * cell.h * 72 / 96)
    ppi = 192
    size = size or cell.h * 0.60
  end
  local margin = sheet and "8%" or "4%"
  if style.page_numbering then
    -- A narrow dynamic page can have a margin shorter than the footer itself.
    margin = ("(rest: %s, bottom: %s + %spt)"):format(margin, margin, 2 * (size or 11))
    page = page .. ', numbering: "1"'
  end
  local aliases = {}
  local function font_arg(family)
    if vim.tbl_contains(fonts.generic, family) then
      aliases[family] = true
      return "font: docshow-" .. family
    end
    return "font: " .. quote_family(family)
  end
  local text = { ('fill: rgb("#%06x")'):format(fg) }
  if size then
    text[#text + 1] = ("size: %spt"):format(size)
  end
  if style.body_font then
    text[#text + 1] = font_arg(style.body_font)
  end
  local rules = {
    ('#set page(%s, margin: %s, fill: rgb("#%06x"))'):format(page, margin, bg),
    "#set text(" .. table.concat(text, ", ") .. ")",
  }
  if style.heading_numbering then
    rules[#rules + 1] = '#set heading(numbering: "1.1")'
  end
  if style.heading_font then
    rules[#rules + 1] = "#show heading: set text(" .. font_arg(style.heading_font) .. ")"
  end
  if style.code_font then
    rules[#rules + 1] = "#show raw: set text(" .. font_arg(style.code_font) .. ")"
  end
  return {
    settings = table.concat(rules, "\n"),
    aliases = aliases,
    cols = width,
    cell = cell,
    ppi = ppi,
  }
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
    local layout = opts.layout
    local rows = math.floor(px.h / px.w * layout.cols * layout.cell.w / layout.cell.h + 0.5)
    finish({
      pages = pages,
      anchors = anchors,
      dir = dir,
      px = px,
      cols = layout.cols,
      rows = math.max(1, math.min(296, rows)),
      ppi = layout.ppi,
    }, nil)
  end
  local function convert(typ)
    run(
      {
        typst,
        "compile",
        "--root",
        opts.cwd,
        "--ppi",
        ("%.8f"):format(opts.layout.ppi),
        "-",
        dir .. "/page-{p}.png",
      },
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
        local document = opts.layout.settings .. "\n" .. typ
        if not next(opts.layout.aliases) then
          convert(document)
          return
        end
        M.fonts(function(_, matches)
          if stopped then
            return finish(nil, "Preview closed")
          end
          local bindings = {}
          for _, alias in ipairs(fonts.generic) do
            if opts.layout.aliases[alias] then
              local family = matches and matches[alias]
              if not family then
                return finish(
                  nil,
                  "No "
                    .. alias
                    .. " font is available to Typst. Install a font or choose a named family in Settings."
                )
              end
              bindings[#bindings + 1] = "#let docshow-" .. alias .. " = " .. quote_family(family)
            end
          end
          convert(table.concat(bindings, "\n") .. "\n" .. document)
        end)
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

-- Both scroll directions use the same block anchors in source lines and display rows.
-- Cache them with the published raster so wheel events only need a binary search.
local function positions(result)
  if result.positions then
    return result.positions
  end
  local rows = result.rows
  local points = { { line = 1, row = 1 } }
  for _, anchor in ipairs(result.anchors) do
    local row = 1 + (anchor.page - 1) * (rows + 1) + anchor.y * result.ppi / 72 / result.px.h * rows
    local prev = points[#points]
    if anchor.line > prev.line and row > prev.row and anchor.line <= result.lines then
      points[#points + 1] = { line = anchor.line, row = row }
    end
  end
  points[#points + 1] = { line = result.lines + 1, row = #result.pages * (rows + 1) }
  result.positions = points
  return points
end

local function interpolate(points, value, from, to)
  local left, right = 1, #points
  while right - left > 1 do
    local mid = math.floor((left + right) / 2)
    if points[mid][from] <= value then
      left = mid
    else
      right = mid
    end
  end
  local a, b = points[left], points[right]
  local fraction = math.max(0, math.min(1, (value - a[from]) / (b[from] - a[from])))
  return math.floor(a[to] + fraction * (b[to] - a[to]) + 0.5)
end

function M.row(result, line)
  return math.min(
    #result.pages * (result.rows + 1) - 1,
    interpolate(positions(result), line, "line", "row")
  )
end

function M.line(result, row)
  return math.min(result.lines, interpolate(positions(result), row, "row", "line"))
end

return M
