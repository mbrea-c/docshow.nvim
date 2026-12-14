# docshow.nvim

Open PDFs in Neovim and preview Markdown or Typst beside the source as you
edit. All three use the same Fibrous viewer. Use a Kitty-compatible terminal
such as Kitty or Ghostty and enable `termguicolors` in Neovim.

![Docshow showing Markdown source beside its live preview in Neovim](docs/images/markdown-preview.png)

## Try it

In a compatible terminal, run:

```sh
nix run github:mbrea-c/docshow.nvim -- notes.md
nix run github:mbrea-c/docshow.nvim -- report.pdf
```

Omit the filename to open a new Markdown scratch tab. The Nix app runs an
isolated Neovim with the plugin, Fibrous, Pandoc, Typst and Inkgrain.

## Install

For Nix, add `docshow.packages.${system}.default` to your Neovim plugins. The
package includes its Fibrous dependency and references the renderers in the Nix
store.

For a source installation, add both plugins to your runtimepath. With lazy.nvim:

```lua
{
  "mbrea-c/docshow.nvim",
  dependencies = { "mbrea-c/fibrous.nvim" },
  lazy = false, -- install the PDF reader before Neovim reads its first file
}
```

The PDF viewer requires Inkgrain with the `view` command. For Markdown,
install Pandoc with Lua filter and Typst writer support, `typst`, and `inkgrain`
on the Neovim host. The Nix package includes these tools. The preview runs those
programs on the machine hosting Neovim. Relative image paths resolve from the
source file's directory. A scratch document uses the source window's working
directory.

Docshow uses curl to fetch HTTP and HTTPS images on the Neovim host. It caches
them across edits and resizes. Missing files and unavailable downloads show
their Markdown alt text, so the rest of the page stays readable. Set
`require("docshow").setup({ remote_images = false })` to preview documents
offline. The Nix package includes curl.

## PDFs

Open a local PDF with `nvim report.pdf`, `:edit report.pdf`, `:vsplit report.pdf`
or `:tabedit report.pdf`. Docshow intercepts the read with `BufReadCmd` and uses
that window for a read-only, listed buffer with the file's real name. Splits
share one Inkgrain process and keep separate positions, zoom levels and colors.
The process reads the PDF once and rasterizes the visible pages and nearby
sections on demand. Use `:edit!` to reload a changed PDF.

Set `require("docshow").setup({ pdf = { auto_open = false } })` to leave normal
PDF opens alone. You can still use `:Docshow pdf open report.pdf`.

**Original** keeps the PDF's colors. **Editor** maps neutral tones to the
Neovim foreground and background. It preserves the regions occupied by embedded
images by default. Turn off **Preserve images** in Settings to recolor scans.
**Paper** prints the original page with Inkgrain. Hayro's support for some PDF
features such as CMYK blending is limited. The preview displays page images.
PDF text search, selection, link activation and interactive forms are unavailable.

## Viewer controls

| Key in the page area | Action |
| --- | --- |
| `j`, `k`, `<C-d>`, `<C-u>` | Scroll by a line or half a window in a PDF. |
| `gg`, `G`, `42G` | Go to the start, end, or page 42 in a paginated document. |
| `+`, `-`, `=` | Zoom in, zoom out, or reset to **Fit width**. |
| `h`, `l` | Pan a page wider than the window. |
| `<Tab>` | Focus the toolbar. Use `<Esc>` from the PDF toolbar to return to the page. |
| `q` | Dismiss the PDF view. |

The toolbar adapts to the window width. Select the page counter to enter a
page number or choose **Fit page** to see the whole sheet. **Dynamic** Markdown
uses a continuous sheet and zooms the text. Only previews with a source show
**Source** and **Lock scrolling**.

## Markdown

| Command                     | Result                                                              |
| --------------------------- | ------------------------------------------------------------------- |
| `:Docshow markdown toggle`  | Open or close the right-hand preview for the current source window. |
| `:Docshow markdown scratch` | Open a new tab with a Markdown draft and its preview.               |

The source keeps focus. Switch windows normally to use the toolbar. **Lock
scrolling** links the two viewports in both directions. Wheel over either pane
to scroll both while keyboard focus stays where it was. In the page area,
`<C-d>` and `<C-u>` scroll half a window. Turn the lock off to scroll
independently. Docshow matches Markdown block starts to their positions on the
rendered page and estimates positions within a block.

**Dynamic** displays one continuous sheet. Its terminal images share a row grid
and the last image ends at the content. Text reflows to the preview width and
terminal text size. **A4**, **A5**, and **Letter** keep their paper layout and
rerender at the new display resolution when the split changes width. While the
renderer catches up, the pane clips the previous page at its original scale.
Docshow renders two pixels per display pixel along each axis. A single Fibrous
image can span up to 296 terminal cells per axis. **Editor** uses the
colorscheme’s foreground and background. Fenced code uses the installed Neovim
Tree-sitter parser and highlight groups for its language. Changing colorschemes
recolors the preview. Code without a matching parser or highlight query stays
plain. **Print** uses black on white. Markdown tables sit in the center of the
page and retain their column alignment. Their horizontal and vertical rules
follow the text color. Blockquotes have an inset rule, including nested quotes.
GitHub alerts use a distinct title and rule color for each kind. Task lists use
drawn checkboxes. Fenced math renders as equations.

Fenced `mermaid` blocks render as vector diagrams. The Nix package includes the
browser-free `mmdr` renderer. For a source installation, install
`mermaid-rs-renderer` and put `mmdr` on your `PATH`. If the renderer is
unavailable or rejects the diagram, the preview shows its source.

Rendering starts after 200 ms without an edit. Each preview runs one render at a
time and publishes the latest requested revision. The preview loads visible
pages and one on either side. It can retain one more previously loaded page on
each side for a quick scroll reversal. The toolbar shows page count and render
time. On failure, the previous successful preview stays visible. **Details**
opens the full diagnostic, and `q` closes it. Closing the preview releases its
images and temporary pages.

![Scrolling the Markdown preview also scrolls the source split](docs/images/scroll-lock.gif)

## Typst projects

Run `nix run github:mbrea-c/docshow.nvim -- main.typ` from a compatible
terminal, or `:Docshow typst toggle` from a `.typ` buffer. The current file is
the entry, and its parent directory is the project root. For a multi-file
document, use `:Docshow typst toggle docs/main.typ .` to set both explicitly.
Paths are relative to the source window's working directory. `:Docshow toggle`
automatically uses Typst for a `.typ` file.

The toolbar shows the entry file. You can switch the source split to a chapter
while the preview stays on the same document. Docshow compiles unsaved project
buffers and watches files the compiler reads. A failed build keeps the last
successful preview open.

**Lock scrolling** uses Typst's source locations. A repeated include follows
the occurrence closest to the preview position. Scrolling the preview moves
the source only when the mapped text belongs to the file already open there.
Use **Source** or `:Docshow typst source` to jump to the mapped file and line,
including in an imported chapter.

Typst controls page size, margins, and fonts. The toolbar offers **Original**,
**Editor** and **Paper**. Paper uses the `style.paper_effects` setup defaults.
The Nix package
includes the Typst helper. For a source installation, run
`cargo install --locked --path typst-preview` from the plugin checkout.

![A Typst document open in Docshow with Paper mode enabled](docs/images/typst-paper.webp)

## Preview settings

In Markdown with Editor colors, inline code follows Neovim's Markdown code highlight. Links
are blue and underlined. Click a link or move the preview cursor onto its label
and press `<CR>`. Heading links jump within the document. External links open
with Neovim's URL opener. The focused cursor occupies one cell of the page.

Open **Settings** in the Markdown toolbar to choose the page size and fonts for body text,
headings, and code, change the text size in points, or choose Editor, Print or
Paper colors. Type in a font field to filter the families available to Typst on
the Neovim host. Use `<C-n>` and `<C-p>` to browse matches and `<CR>` to select
one. **Apply** rerenders this preview. **Cancel** or `q` from the popup discards
the draft.

**Paper** exposes independent switches and strengths (0 to 100) for fibre
texture, ink bleed, creases and coffee stains. Set **Printer DPI** to choose the
spacing of the ink drops. Paper defaults to 240 DPI and draws the overlapping
drops at the preview’s full resolution. Fibre texture adds small variations in
ink coverage to letters, rules, diagrams and images. Where a stroke crosses the
visible coffee ring, ink bleed lets a little pigment spread along the mark. The
center stays dry. Folds catch light from the upper left. Paper numbers headings
by default and places one crease and one coffee mark on each sheet. Set
`heading_numbering = false` to suppress heading numbers. Creases and coffee
stains accept a frequency of 1, 2, 6 or 24 per 24 sheets. In Dynamic layout a
sheet for this purpose is 1,024 logical pixels. The marks stay anchored when
scrolling or repainting. When you edit a paginated document, matching pages
reuse their finished pixels. Inkgrain rasterizes the preview pages and applies
the Paper effects. Paper controls preview live, **Apply** keeps the changes, and
**Cancel**, `q` or Escape restore the previous appearance. Defaults can be
supplied through setup, for example
`style = { colors = "Paper", paper_effects = { printer_dpi = 120, coffee = { on = true, amount = 46, count = 1 } } }`.
Page numbering applies to physical paper sizes.

Each font menu starts with `Automatic`, `sans-serif`, `serif`, and `monospace`.
On Linux, the three generic families follow Fontconfig preferences when
`fc-match` is available. On macOS, Docshow uses Typst’s font list directly and
prefers Helvetica Neue, Times, and Menlo for the three families, respectively.
Docshow uses an available fallback from the same category when it cannot match
that preference. You can use the same names in `setup()`.

**Number headings** adds hierarchical section numbers such as `1`, `1.1`, and
`1.1.1`. A heading marked `{.unnumbered}` stays outside the count. **Show page
numbers** puts the page number in the footer. Both options start off and affect
only the rendered preview.

Set defaults for new previews in your Neovim config.

```lua
require("docshow").setup({
  pdf = { auto_open = true, colors = "Original", preserve_images = true },
  paper = "Dynamic",
  lock_scrolling = true,
  style = {
    colors = "Editor",
    body_font = "Libertinus Serif",
    heading_font = "sans-serif",
    code_font = "DejaVu Sans Mono",
    font_size = 12,
    heading_numbering = true,
    page_numbering = true,
  },
})
```

All options are optional. Markdown starts in Dynamic mode with Editor colors.
Typst and PDFs start with Original colors. Scroll lock is enabled for Markdown
and Typst. In Markdown, automatic fonts use Typst's defaults and headings
inherit the body family. Automatic size follows the terminal in Dynamic mode
and uses Typst's default size on fixed paper.

These close-ups from Paper mode show uneven ink coverage in the title
and grain across the chart.

![Close-ups of the printed title and chart in Docshow Paper mode](docs/images/paper-details.webp)

## Remote Neovim

Start Neovim 0.12 or newer on the server, forward its listening socket over SSH,
and attach a terminal UI. Plain `nvim --server SOCKET --remote-ui` receives the
images. For automatic pixel sizing on attach and font changes, run Fibrous's
`bin/fibrous-remote-ui SOCKET` on the client with Python 3 available. You can
also set `FIBROUS_CELL_PX=10x20` in the server environment or call
`require("fibrous.image").set_cell_px({ w = 10, h = 20 })` on the server.
Attached UIs share one geometry.

## Tests

`nix flake check` builds the plugin and exercises the commands with real Pandoc
and Typst. It also generates a 2,000-page PDF to exercise on-demand rendering
with Inkgrain. To run the Kitty attachment test on Linux, install Kitty, Xvfb,
Python 3 and the rendering tools. Set `FIBROUS_PATH` to a Fibrous checkout or
keep it alongside this repository. Run `python3 tests/reattach.py` from the
plugin checkout. Add `--ssh` to run both terminal attachments over an isolated
OpenSSH socket forward.
