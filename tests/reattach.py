"""Exercise Neovim's remote TUI and Kitty over a local server socket under Xvfb."""
import argparse
import os
import shlex
import shutil
from pathlib import Path
import subprocess
import tempfile
import time
from contextlib import ExitStack

ROOT = Path(__file__).resolve().parents[1]


def eventually(check, message):
    until = time.monotonic() + 15
    last = None
    while time.monotonic() < until:
        last = check()
        if last:
            return last
        time.sleep(0.1)
    raise AssertionError(message)


def launch(stack, args, **kwargs):
    proc = subprocess.Popen(args, **kwargs)

    def stop():
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(3)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
    stack.callback(stop)
    return proc


def forward_socket(stack, tmp, server):
    # Run an isolated sshd on stdio. No listening TCP port or account changes.
    root = Path(tmp)
    def key(name):
        path = root / name
        subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(path)], check=True)
        return path

    host, client = key("host"), key("client")
    (root / "known_hosts").write_text("docshow-test " + host.with_suffix(".pub").read_text())
    config = root / "sshd_config"
    config.write_text(f"HostKey {host}\nAuthorizedKeysFile {client}.pub\nUsePAM no\nStrictModes no\n"
                      "PasswordAuthentication no\nKbdInteractiveAuthentication no\n")
    forwarded = str(root / "forward.sock")
    proxy = shlex.join([shutil.which("sshd"), "-i", "-e", "-f", str(config)])
    ssh = launch(stack, ["ssh", "-N", "-T", "-F", "/dev/null", "-o", "ProxyCommand=" + proxy,
        "-o", "HostKeyAlias=docshow-test", "-o", "UserKnownHostsFile=" + str(root / "known_hosts"),
        "-o", "StrictHostKeyChecking=yes", "-o", "IdentitiesOnly=yes", "-o", "BatchMode=yes",
        "-o", "ExitOnForwardFailure=yes", "-i", str(client), "-L", forwarded + ":" + server, "localhost"])
    eventually(lambda: Path(forwarded).is_socket() or ssh.poll() is not None, "SSH forward timed out")
    assert ssh.poll() is None, "SSH unavailable"
    return forwarded


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ssh", action="store_true", help="exercise an SSH Unix socket forward")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp, ExitStack() as stack:
        env = dict(os.environ, KITTY_SHELL_INTEGRATION="disabled")
        for key in ("KITTY_WINDOW_ID", "TERM_PROGRAM", "TMUX", "WAYLAND_DISPLAY", "FIBROUS_CELL_PX"):
            env.pop(key, None)
        env["TERM"] = "dumb"
        sock = str(Path(tmp) / "nvim.sock")
        source = Path(tmp) / "sample.md"
        paragraphs = ["Paragraph " + str(n) for n in range(350)]
        paragraphs[3:24:5] = [text + " wrapped text" * 28 for text in paragraphs[3:24:5]]
        source.write_text("# First\n\n" + "\n\n".join(paragraphs))
        display = launch(stack, ["Xvfb", "-displayfd", "1", "-screen", "0", "1280x900x24", "-nolisten", "tcp"],
                         stdout=subprocess.PIPE, text=True)
        env["DISPLAY"] = ":" + display.stdout.readline().strip()
        fibrous = os.environ.get("FIBROUS_PATH", str(ROOT.parent / "fibrous.nvim"))
        server = launch(stack, ["nvim", "--headless", "-u", "NONE", "-i", "NONE", "--listen", sock,
            "--cmd", "set termguicolors", "--cmd", "set rtp^=" + fibrous,
            "--cmd", "set rtp^=" + str(ROOT), str(source), "+runtime plugin/docshow.lua",
            "+Docshow markdown toggle"], env=env)
        eventually(lambda: Path(sock).exists(), "server failed to start")

        if args.ssh:
            sock = forward_socket(stack, tmp, sock)

        def expr(lua):
            assert server.poll() is None, "headless server exited"
            result = subprocess.run(["nvim", "--server", sock, "--remote-expr", "luaeval(" + repr(lua) + ")"],
                                    env=env, text=True, capture_output=True, timeout=10)
            output = (result.stdout + result.stderr).strip()
            assert result.returncode == 0, f"{lua}: {output}"
            return output

        def ready():
            return expr('require("docshow").current().result ~= nil and 1 or 0') == "1"

        def geometry():
            return expr('select(2, require("fibrous.image").cell_px())') == "terminal"

        def width():
            return int(expr('require("fibrous.image").cell_px().w'))

        def attach(font):
            capture = Path(tmp) / ("kitty-" + str(font) + ".log")
            proc = launch(stack, ["kitty", "--config", "NONE", "--dump-bytes", str(capture),
                "--listen-on", "unix:" + str(Path(tmp) / "kitty-control"), "-o", "allow_remote_control=socket-only",
                "-o", "linux_display_server=x11", "-o", "remember_window_size=no",
                "-o", "initial_window_width=100c", "-o", "initial_window_height=32c",
                "-o", "font_size=" + str(font),
                str(Path(fibrous).resolve() / "bin/fibrous-remote-ui"), sock], env=env)
            return proc, capture

        def pixels(capture):
            if not capture.is_file():
                return False
            data = capture.read_bytes()
            return b"\x1b_Ga=T,U=1,f=100,t=d" in data and chr(0x10EEEE).encode() in data

        first, capture = attach(11)
        try:
            eventually(ready, "first Kitty TUI did not render any pages")
            eventually(geometry, "first TUI did not report its cell dimensions")
        except AssertionError:
            print(expr('vim.inspect(vim.api.nvim_list_uis())'))
            print(expr('vim.inspect(require("fibrous.image").provider())'))
            print(expr('require("docshow").current().error or require("docshow").current().status'))
            print(expr('vim.api.nvim_exec2("messages",{output=true}).output'))
            raise
        try:
            eventually(lambda: pixels(capture), "first TUI did not receive PNG bytes and placeholder cells")
        except AssertionError:
            data = capture.read_bytes() if capture.exists() else b""
            print("Captured bytes", len(data), "transfers", data.count(b"a=T,U=1"), "cells", data.count(chr(0x10eeee).encode()))
            print(expr('vim.inspect(vim.tbl_keys(require("docshow").current().visible))'))
            raise
        session = 'require("docshow").current()'
        source_win = int(expr(session + '.source'))
        body_win = int(expr(session + '.body_win'))

        def top(win):
            return int(expr(f'vim.fn.getwininfo({win})[1].topline'))

        def wheel(win, direction="down", count=4):
            pos = f'vim.fn.win_screenpos({win})'
            for _ in range(count):
                expr(f'vim.api.nvim_input_mouse("wheel","{direction}","",0,{pos}[1]+1,{pos}[2]+1) or 1')

        def wheel_pair(driver, follower):
            before, other = top(driver), top(follower)
            wheel(driver)
            eventually(lambda: top(driver) > before, "wheel did not scroll its target")
            eventually(lambda: top(follower) > other, "locked pane did not follow the wheel")
            assert int(expr("vim.api.nvim_get_current_win()")) == follower, "wheel stole keyboard focus"
            settled = (top(driver), top(follower))
            time.sleep(0.25)
            assert (top(driver), top(follower)) == settled, "scroll lock bounced"

        # A focused source with scrolloff can settle at a different topline
        # after following a wheel event over the preview. Its redraw must not
        # reverse the next preview row, even across wrapped paragraphs.
        old_scrolloff = int(expr(f"vim.wo[{source_win}].scrolloff"))
        old_mouse = expr("vim.o.mousescroll")
        expr(f'vim.api.nvim_set_option_value("scrolloff", 6, {{win={source_win}}}) or 1')
        expr('vim.cmd("set mousescroll=ver:1,hor:1") or 1')
        start = top(body_win)
        for direction, distance in (("down", 32), ("up", 16)):
            sign = 1 if direction == "down" else -1
            for _ in range(distance):
                wheel(body_win, direction, 1)
                start += sign
                eventually(lambda: top(body_win) == start,
                           f"preview wheel {direction} did not settle on row {start}")
            time.sleep(0.2)
            assert top(body_win) == start, "source redraw displaced the preview"
        assert top(source_win) > 1 and int(expr("vim.api.nvim_get_current_win()")) == source_win
        expr(f'vim.api.nvim_set_option_value("scrolloff", {old_scrolloff}, {{win={source_win}}}) or 1')
        expr(f'vim.api.nvim_set_option_value("mousescroll", "{old_mouse}", {{}}) or 1')
        expr('vim.cmd("normal! ggzt") or 1')
        eventually(lambda: top(body_win) == 1, "scrolling the source did not take the lead back")

        pane = int(expr(session + '.pane'))
        pane_width = int(expr(f'vim.api.nvim_win_get_width({pane})'))
        wider = min(pane_width + 12, int(expr('vim.o.columns')) - 3)

        def rendered_at(cols):
            pixels = int(expr(session + '.result.px.w'))
            return int(expr(session + '.result.cols')) == cols and abs(pixels - 2 * cols * width()) <= 1

        try:
            eventually(lambda: rendered_at(pane_width), "dynamic PNG has the wrong pixel density")
        except AssertionError:
            print(expr('(function() local s = ' + session + '; return vim.inspect({pane = vim.api.nvim_win_get_width(s.pane), layout = s.layout, cols = s.result.cols, pixels = s.result.px, error = s.error}) end)()'))
            print("expected pane width", pane_width, "cell width", width())
            raise
        # Inspect the published placement in the same event-loop turn as
        # the split resize, before the debounced Markdown render can complete.
        placement = ('(function() local s = ' + session + '; local old = s.visible[1].spec; '
                     + f'vim.api.nvim_win_set_width(s.pane, {wider}); s.app.relayout(); s.redraw(); '
                     + 'return s.visible[1].spec == old and 1 or 0 end)()')
        assert expr(placement) == "1", "split drag stretched the published page"
        eventually(lambda: rendered_at(wider), "dynamic preview never reflowed after widening")
        expr('(function() local s = ' + session + '; s.paper = "A4"; s.request() end)() or 1')
        eventually(lambda: expr(session + '.layout.settings:find("a4", 1, true) and 1 or 0') == "1"
                   and expr(session + '.running and 1 or 0') == "0", "A4 did not render")
        pagination = int(expr('#' + session + '.result.pages'))
        raster_widths = []
        for cols in (pane_width, wider):
            expr(f'vim.api.nvim_win_set_width({pane}, {cols}) or 1')
            eventually(lambda: rendered_at(cols), "A4 did not rerasterize at the new width")
            raster_widths.append(int(expr(session + '.result.px.w')))
            assert int(expr('#' + session + '.result.pages')) == pagination, "A4 pagination changed"
        print("A4 widths in pixels", raster_widths, "pages", pagination)

        # Walk the paper menu, Settings button and lock checkbox on the top row.
        expr(session + '.app.focus() or 1')
        expr(f'vim.api.nvim_win_set_cursor({pane}, {{1, 0}}) or 1')
        def cursor_col():
            return int(expr(f'vim.api.nvim_win_get_cursor({pane})[2]'))

        edges = ('(function() local api = vim.api; local found = 0; '
                 'for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do '
                 f'if vim.w[w].fibrous_widget_outline == {pane} then '
                 'found = found + 1; local y = api.nvim_win_get_position(w)[1]; '
                 'local glyph = api.nvim_buf_get_lines(api.nvim_win_get_buf(w), 0, 1, false)[1]; '
                 'if y == 0 and glyph ~= "│" then return -1 end end end; return found end)()')
        for index in range(3):
            if index:
                previous = cursor_col()
                expr('vim.api.nvim_input("l")')
                eventually(lambda: cursor_col() > previous, "widget mode missed a toolbar control")
            eventually(lambda: int(expr(edges)) > 0, "outline covered the top-row control")
            if index == 1:
                def press(keys):
                    expr(f'vim.api.nvim_input("{keys}")')
                def focused():
                    return int(expr("vim.api.nvim_get_current_win()"))
                press("<CR>")
                eventually(lambda: focused() != pane, "Settings did not open")
                popup = int(expr(session + '.popup.winid'))
                assert focused() == popup
                # The first widget is the body font. Select an installed family
                # by typing in the real Fibrous dropdown and accepting the match.
                press("<CR>")
                eventually(lambda: focused() != popup, "body font field did not gain focus")
                press("ccDejaVu Sans Mono")
                eventually(lambda: expr('vim.api.nvim_get_current_line()') == "DejaVu Sans Mono",
                           "font family search did not reach the dropdown")
                def has_option(value):
                    return expr('(function() for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do '
                                'local b = vim.api.nvim_win_get_buf(w); local first = vim.api.nvim_buf_get_lines(b,0,1,false)[1]; '
                                f'if first and first:match("^%s+{value}%s*$") then return 1 end end return 0 end)()') == "1"
                eventually(lambda: has_option("DejaVu Sans Mono"), "installed font did not appear in the filtered list")
                press("<C-y><Esc>")
                if focused() != popup:
                    press("<Esc>")
                eventually(lambda: focused() == popup, "font dropdown did not return focus")
                press("j<CR>")
                eventually(lambda: focused() != popup, "heading font field did not gain focus")
                def generic_choices():
                    return expr('(function() for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do '
                                'local b = vim.api.nvim_win_get_buf(w); local rows = vim.api.nvim_buf_get_lines(b,0,4,false); '
                                'if table.concat(vim.tbl_map(vim.trim, rows), "|") == "Automatic|sans-serif|serif|monospace" '
                                'then return 1 end end return 0 end)()') == "1"
                eventually(generic_choices, "generic families are missing from the dropdown")
                press("<C-n><C-y><Esc>")
                eventually(lambda: focused() == popup, "generic font selection did not return focus")
                def toggle_setting(label):
                    assert int(expr(f'vim.fn.search("{label}", "w")')) > 0, label + " missing from Settings"
                    press("<CR>")
                toggle_setting("Number headings")
                expr('vim.fn.search("Apply", "w")')
                press("<CR>")
                eventually(lambda: focused() == pane, "Apply did not restore toolbar focus")
                eventually(lambda: expr(session + '.style.body_font or ""') == "DejaVu Sans Mono",
                           "font selection did not apply to the preview")
                eventually(lambda: expr(session + '.layout.settings:find("DejaVu Sans Mono", 1, true) and 1 or 0') == "1"
                           and expr(session + '.running and 1 or 0') == "0", "font change did not render")
                assert expr(session + '.style.heading_numbering and 1 or 0') == "1", "numbering did not apply"
                assert expr(session + '.style.heading_font or ""') == "sans-serif", "generic selection was lost"
                revision = int(expr(session + '.revision'))
                press("<CR>")
                eventually(lambda: focused() != pane, "Settings did not reopen")
                popup = focused()
                press("3j<CR>")
                eventually(lambda: focused() != popup, "size field did not gain focus")
                press("cc16")
                eventually(lambda: has_option("16"), "size did not appear in the filtered list")
                press("<C-y><Esc>")
                if focused() != popup:
                    press("<Esc>")
                eventually(lambda: focused() == popup, "size dropdown did not return focus")
                toggle_setting("Number headings")
                toggle_setting("Show page numbers")
                press("q")
                eventually(lambda: focused() == pane, "cancel did not restore toolbar focus")
                assert expr(session + '.style.heading_numbering and 1 or 0') == "1", "cancel changed heading numbering"
                assert expr(session + '.style.page_numbering and 1 or 0') == "0", "cancel changed page numbering"
                assert int(expr(session + '.revision')) == revision, "cancel requested a render"
                assert expr(session + '.style.font_size == nil and 1 or 0') == "1", "cancel applied the draft size"

        expr(f'vim.api.nvim_set_current_win({body_win}) or 1')
        for key, sign in (("<C-d>", 1), ("<C-u>", -1)):
            before, other = top(body_win), top(source_win)
            expr(f'vim.api.nvim_input("{key}")')
            eventually(lambda: (top(body_win) - before) * sign > 0, key + " did not scroll the page area")
            eventually(lambda: (top(source_win) - other) * sign > 0, "source did not follow " + key)
            assert int(expr("vim.api.nvim_get_current_win()")) == body_win, key + " left the preview"
        expr(f'vim.api.nvim_set_current_win({source_win}) or 1')
        wheel_pair(body_win, source_win)
        expr(f'vim.api.nvim_set_current_win({body_win}) or 1')
        wheel_pair(source_win, body_win)
        assert expr(session + ' ~= nil and 1 or 0') == "1", "focused page did not resolve its Docshow session"
        expr('(function() local s = ' + session + '; s.lock = false; s.redraw() end)() or 1')
        before, other = top(source_win), top(body_win)
        wheel(source_win)
        eventually(lambda: top(source_win) > before, "unlocked wheel did not move")
        time.sleep(0.25)
        assert top(body_win) == other, "preview followed with lock off"
        expr('(function() local s = ' + session + '; s.lock = true; s.sync() end)() or 1')
        expr(f'vim.api.nvim_set_current_win({source_win}) or 1')
        expr('vim.cmd("normal! Gzt") or 1')
        eventually(lambda: int(expr('vim.fn.getwininfo(require("docshow").current().body_win)[1].topline')) > 1,
                   "scroll lock did not follow the source viewport")
        first_width = width()
        assert int(expr('#require("docshow").current().result.pages')) > 1
        subprocess.run(["kitten", "@", "--to", "unix:" + str(Path(tmp) / "kitty-control"),
                        "set-font-size", "14"], env=env, check=True)
        eventually(lambda: width() > first_width, "font change did not update the attached server")
        subprocess.run(["kitten", "@", "--to", "unix:" + str(Path(tmp) / "kitty-control"),
                        "close-window"], env=env, check=True)
        first.wait(15)
        eventually(lambda: expr("#vim.api.nvim_list_uis()") == "0", "first TUI did not detach")
        _, capture = attach(17)
        eventually(lambda: geometry() and width() > first_width, "reattach kept the old font size")
        eventually(ready, "new TUI did not recover the preview")
        eventually(lambda: pixels(capture), "second TUI did not receive PNG bytes and placeholder cells")
        print("Kitty reattachment passed, cell widths", first_width, "and", width())


if __name__ == "__main__":
    main()
