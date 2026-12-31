import errno
import fcntl
import os
from pathlib import Path
import pty
import select
import signal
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
        (fixture / "action.sh").write_text(
            'source ./install.sh\n'
            'if [[ $2 == 3 ]]; then\n'
            '  tui_read -s "Ключ проверки: " value\n'
            '  [[ $value == secret-fixture ]] || exit 3\n'
            '  confirm "Принять настройки?" || exit 4\n'
            'fi\n'
            'if [[ $2 == 6 ]]; then\n'
            '  printf "remnashop | ERROR stop\\n"\n'
            '  printf "remnashop | INFO \\033[31mhello\\033[0m\\n"\n'
            'fi\n'
            'for ((line=1;line<=35;line++)); do printf "OUTPUT:%s\\n" "$line"; done\n'
            'if [[ $2 == 6 ]]; then\n'
            '  printf \'remnashop-cabinet | 192.0.2.1 - - [31/Dec/2026:01:15:13 +0000] "GET /status?q=hidden HTTP/1.1" 503 17 "-" "Example"\\n\'\n'
            'fi\n'
            'printf "ACTION:%s\\n" "$2"\n'
            'if [[ $2 == 8 ]]; then echo "Копия не завершена" >&2; exit 7; fi\n',
            encoding="utf-8",
        )
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 104, 0, 0))
        process = subprocess.Popen(
            [
                "bash", "-c",
                'source ./install.sh; DATA=$1; ENTRY="$1/action.sh"; '
                'INSTALLER_LINK="$1/not-installed"; SHOP_HOME="$1/shop"; '
                'fetch_release_tag() { printf "v9.9.9-rc.1\\n"; }; '
                'component_status() { if [[ $1 == shop ]]; then printf "v1.1.0 v1.1.0\\n"; '
                'else printf "v1.1.0 v1.1.1\\n"; fi; }; '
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
            assert needle in transcript[start:], transcript[-6500:].decode(errors="replace")

        try:
            wait_for("Доступна v9.9.9-rc.1".encode())
            wait_for("Доступно обновление".encode())
            wait_for("v1.1.0 → v1.1.1".encode())
            # Select the next item and activate it with Enter. Escape sequences
            # containing numbers must not dispatch the corresponding hotkey.
            started = len(transcript)
            os.write(master, b"\x1b[3~\x1b[B")
            wait_for("Подключите веб-кабинет".encode(), started)
            assert b"ACTION:" not in transcript[started:]
            os.write(master, b"\r")
            wait_for(b"ACTION:2", started)
            wait_for("вернуться в меню".encode(), started)
            returned = len(transcript)
            os.write(master, b"\n")
            wait_for("Подключите веб-кабинет".encode(), returned)
            started = len(transcript)
            os.write(master, b"\x1b[A")
            wait_for("Установка магазина".encode(), started)
            # Resize and verify that the active item is retained.
            for cols, label in [(50, "↑↓ Выбор"), (104, "Быстрый запуск")]:
                started = len(transcript)
                fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 34, cols, 0, 0))
                os.kill(process.pid, signal.SIGWINCH)
                wait_for(label.encode(), started)
                assert "› 1.".encode() in transcript[started:]
            for action in [*"123456789", "s", "u"]:
                started = len(transcript)
                os.write(master, action.upper().encode())
                if action == "3":
                    wait_for("Ключ проверки".encode(), started)
                    os.write(master, b"secret-fixture\n")
                    wait_for("Принять настройки?".encode(), started)
                    os.write(master, b"y\n")
                wait_for(f"ACTION:{action}".encode(), started)
                wait_for("вернуться в меню".encode(), started)
                screen = transcript[started:]
                assert "ОПЕРАЦИЯ".encode() in screen
                assert "ВЕРСИИ".encode() in screen
                assert "U · Есть обновления".encode() in screen
                assert "Доступна v9.9.9-rc.1".encode() in screen
                assert "Готово".encode() in screen or action == "8"
                assert b"secret-fixture" not in screen
                if action == "8":
                    assert "Ошибка · код 7".encode() in screen
                    assert "Копия не завершена".encode() in screen
                if action == "6":
                    assert b"GET /status" in screen and b"503" in screen
                    assert b"q=hidden" not in screen
                    assert b"\x1b[31m" not in screen
                    pos = len(transcript)
                    os.write(master, b"e")
                    wait_for("E Все".encode(), pos)
                    assert b"ERROR" in transcript[pos:] and b"OUTPUT:" not in transcript[pos:]
                    pos = len(transcript)
                    os.write(master, b"d")
                    wait_for(b"q=hidden", pos)
                    wait_for("D Кратко".encode(), pos)
                if action == "5":
                    pos = len(transcript)
                    os.write(master, b"\x1b[H")
                    wait_for(b"OUTPUT:1 ", pos)
                    pos = len(transcript)
                    os.write(master, b"\x1b[F")
                    wait_for(b"OUTPUT:35", pos)
                assert b"OUTPUT:35" in screen
                assert b"\x1b[?1049l" not in screen
                returned = len(transcript)
                os.write(master, b"\n")
                wait_for("Быстрый запуск".encode(), returned)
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
