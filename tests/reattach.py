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
        source.write_text("# First\n\n" + "\n\n".join("Paragraph " + str(n) for n in range(350)))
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
                                    env=env, text=True, capture_output=True, check=True)
            return (result.stdout + result.stderr).strip()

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
                "-o", "linux_display_server=x11", "-o", "font_size=" + str(font),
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
        expr('vim.cmd("normal! Gzt") or 1')
        eventually(lambda: int(expr('vim.fn.getwininfo(require("docshow").current().body_win)[1].topline')) > 1,
                   "scroll lock did not follow the source viewport")
        first_width = width()
        assert int(expr('#require("docshow").current().result.pages')) > 1
        subprocess.run(["kitten", "@", "--to", "unix:" + str(Path(tmp) / "kitty-control"),
                        "set-font-size", "14"], env=env, check=True)
        eventually(lambda: width() > first_width, "font change did not update the attached server")
        first.terminate()
        first.wait(5)
        eventually(lambda: expr("#vim.api.nvim_list_uis()") == "0", "first TUI did not detach")
        _, capture = attach(17)
        eventually(lambda: geometry() and width() > first_width, "reattach kept the old font size")
        eventually(ready, "new TUI did not recover the preview")
        eventually(lambda: pixels(capture), "second TUI did not receive PNG bytes and placeholder cells")
        print("Kitty reattachment passed, cell widths", first_width, "and", width())


if __name__ == "__main__":
    main()
