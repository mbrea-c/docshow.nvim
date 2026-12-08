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

The source keeps focus. Switch windows normally to use the toolbar. **Lock scrolling** follows the top of the source viewport. Scrolling the preview independently leaves the editing cursor in place. Block starts use Markdown source positions and Typst layout coordinates. Inside a block, the preview estimates the position by line.

**Dynamic** pages follow the preview width and terminal text size. **A4**, **A5**, and **Letter** retain the paper layout and fit the pane. **Editor** uses the colorscheme's normal foreground and background. **Print** uses black on white.

Rendering starts after 200 ms without an edit. Each preview runs one render at a time and publishes the latest requested revision. Only visible pages and one page ahead are loaded into the terminal. The toolbar shows page count and render time. On failure, the previous successful preview stays visible. **Details** opens the full diagnostic, and `q` closes it. Closing the preview releases its images and temporary pages.

## Remote Neovim

Start Neovim 0.12 or newer on the server, forward its listening socket over SSH, and attach a terminal UI. Plain `nvim --server SOCKET --remote-ui` receives the images. For automatic pixel sizing on attach and font changes, run Fibrous's `bin/fibrous-remote-ui SOCKET` on the client with Python 3 available. You can also set `FIBROUS_CELL_PX=10x20` in the server environment or call `require("fibrous.image").set_cell_px({ w = 10, h = 20 })` on the server. Attached UIs share one geometry.

## Tests

`nix flake check` builds the plugin and exercises the commands with real Pandoc and Typst. To run the Kitty attachment test on Linux, install Kitty, Xvfb, Python 3 and the rendering tools. Set `FIBROUS_PATH` to a Fibrous checkout or keep it alongside this repository. Run `python3 tests/reattach.py` from the plugin checkout. Add `--ssh` to run both terminal attachments over an isolated OpenSSH socket forward.
