import errno
import fcntl
import os
from pathlib import Path
import pty
import select
import struct
import subprocess
import tempfile
import termios
import time


ROOT = Path(__file__).resolve().parents[1]


def main():
    with tempfile.TemporaryDirectory() as temporary:
        fixture = Path(temporary)
        (fixture / "channel").write_text("prerelease\n", encoding="utf-8")
        (fixture / "action.sh").write_text('printf "ACTION:%s\\n" "$2"\n', encoding="utf-8")
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 104, 0, 0))
        process = subprocess.Popen(
            [
                "bash", "-c",
                'source ./install.sh; DATA=$1; ENTRY="$1/action.sh"; '
                'INSTALLER_LINK="$1/not-installed"; SHOP_HOME="$1/shop"; '
                'fetch_release_tag() { printf "v0.0.2-rc.10\\n"; }; '
                'docker() { return 1; }; tui_run',
                "tui-pty", temporary,
            ],
            cwd=ROOT, stdin=slave, stdout=slave, stderr=slave,
            env=dict(os.environ, TERM="xterm-256color", LC_ALL="C.UTF-8"),
        )
        os.close(slave)
        transcript = bytearray()

        def wait_for(needle, start=0):
            deadline = time.monotonic() + 8
            while needle not in transcript[start:] and time.monotonic() < deadline:
                readable, _, _ = select.select([master], [], [], max(0, deadline - time.monotonic()))
                if not readable:
                    break
                try:
                    data = os.read(master, 8192)
                except OSError as error:
                    if error.errno == errno.EIO:
                        break
                    raise
                if not data:
                    break
                transcript.extend(data)
            assert needle in transcript[start:], transcript.decode(errors="replace")

        try:
            wait_for("Доступна v0.0.2-rc.10".encode())
            os.write(master, b"9")
            wait_for(b"ACTION:9")
            wait_for("вернуться в меню".encode())
            returned = len(transcript)
            os.write(master, b"\n")
            wait_for(b"REMNASHOP / INSTALLER", returned)
            os.write(master, b"0")
            wait_for(b"\x1b[?1049l")
            assert process.wait(timeout=8) == 0
            assert transcript.count(b"\x1b[?1049h") == 1
            assert transcript.count(b"\x1b[?1049l") == 1
        finally:
            if process.poll() is None:
                process.kill()
                process.wait(timeout=8)
            os.close(master)
    print("PTY dashboard and same-screen action return passed.")


if __name__ == "__main__":
    main()
