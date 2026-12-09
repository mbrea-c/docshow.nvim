# docshow.nvim

Read a rendered Markdown document beside the buffer you are editing. Docshow renders unsaved text with Pandoc and Typst, then displays the pages in a Fibrous split. Kitty and Ghostty support the image protocol. Enable `termguicolors` in Neovim.

## Try it

In a compatible terminal, run:

```sh
nix run github:mbrea-c/docshow.nvim -- notes.md
```

Omit the filename to open a new Markdown scratch tab. The Nix app runs an isolated Neovim with the plugin, Fibrous, Pandoc and Typst.

## Install

For Nix, add `docshow.packages.${system}.default` to your Neovim plugins. The package includes its Fibrous dependency and references the renderers in the Nix store.

For a source installation, add both plugins to your runtimepath. With lazy.nvim:

```lua
{
  "mbrea-c/docshow.nvim",
  dependencies = { "mbrea-c/fibrous.nvim" },
  cmd = "Docshow",
}
```

Put Pandoc with Lua filter and Typst writer support, and the Typst CLI, on Neovim's PATH. The preview runs those programs on the machine hosting Neovim. Relative image paths resolve from the source file's directory. A scratch document uses the source window's working directory.

## Use

| Command | Result |
| --- | --- |
| `:Docshow markdown toggle` | Open or close the right-hand preview for the current source window. |
| `:Docshow markdown scratch` | Open a new tab with a Markdown draft and its preview. |

The source keeps focus. Switch windows normally to use the toolbar. **Lock scrolling** links the two viewports in both directions. Wheel over either pane to scroll both while keyboard focus stays where it was. In the page area, `<C-d>` and `<C-u>` scroll half a window. Turn the lock off to scroll independently. Docshow matches Markdown block starts to their positions on the rendered page and estimates positions within a block.

**Dynamic** pages reflow to the preview width and terminal text size. **A4**, **A5**, and **Letter** keep their paper layout and rerender at the new display resolution when the split changes width. While the renderer catches up, the pane clips the previous page at its original scale. Docshow renders two pixels per display pixel along each axis. A single Fibrous image can span up to 296 terminal cells per axis. **Editor** uses the colorscheme's normal foreground and background. **Print** uses black on white.

Rendering starts after 200 ms without an edit. Each preview runs one render at a time and publishes the latest requested revision. Only visible pages and one page ahead are loaded into the terminal. The toolbar shows page count and render time. On failure, the previous successful preview stays visible. **Details** opens the full diagnostic, and `q` closes it. Closing the preview releases its images and temporary pages.

## Preview settings

Open **Settings** in the preview toolbar to choose fonts for body text, headings, and code, change the text size in points, or switch between Editor and Print colors. Type in a font field to filter the families available to Typst on the Neovim host. Use `<C-n>` and `<C-p>` to browse matches and `<CR>` to select one. **Apply** rerenders this preview. **Cancel** or `q` from the popup discards the draft.

Each font menu starts with `Automatic`, `sans-serif`, `serif`, and `monospace`. On Linux, the three generic families follow Fontconfig preferences when `fc-match` is available. On macOS, Docshow uses Typst’s font list directly and prefers Helvetica Neue, Times, and Menlo for the three families, respectively. Docshow uses an available fallback from the same category when it cannot match that preference. You can use the same names in `setup()`.

**Number headings** adds hierarchical section numbers such as `1`, `1.1`, and `1.1.1`. A heading marked `{.unnumbered}` stays outside the count. **Show page numbers** puts the page number in the footer. Both options start off and affect only the rendered preview.

Set defaults for new previews in your Neovim config.

```lua
require("docshow").setup({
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

Every option is optional. With no overrides, previews open in Dynamic mode with Editor colors and scroll lock enabled. Automatic fonts use Typst's defaults, and headings inherit the body family. Automatic size follows the terminal in Dynamic mode and uses Typst's default size on fixed paper.

## Remote Neovim

Start Neovim 0.12 or newer on the server, forward its listening socket over SSH, and attach a terminal UI. Plain `nvim --server SOCKET --remote-ui` receives the images. For automatic pixel sizing on attach and font changes, run Fibrous's `bin/fibrous-remote-ui SOCKET` on the client with Python 3 available. You can also set `FIBROUS_CELL_PX=10x20` in the server environment or call `require("fibrous.image").set_cell_px({ w = 10, h = 20 })` on the server. Attached UIs share one geometry.

## Tests

`nix flake check` builds the plugin and exercises the commands with real Pandoc and Typst. To run the Kitty attachment test on Linux, install Kitty, Xvfb, Python 3 and the rendering tools. Set `FIBROUS_PATH` to a Fibrous checkout or keep it alongside this repository. Run `python3 tests/reattach.py` from the plugin checkout. Add `--ssh` to run both terminal attachments over an isolated OpenSSH socket forward.
