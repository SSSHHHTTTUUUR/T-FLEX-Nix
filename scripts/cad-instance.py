"""Проверка повторного запуска CAD и выхода после закрытия окна (Linux/X11)."""

import os
from pathlib import Path
import re
import select
import signal
import subprocess
import sys
import time


def process_dir(pid):
    return Path("/proc") / str(pid)


def same_install(proc, exe):
    # Чужой или нечитаемый /proc (песочница Nix прячет environ) — это не
    # подтверждённый CAD. Лаунчер при этом не падает.
    try:
        if proc.stat().st_uid != os.getuid():
            return False
        if (proc / "comm").read_text().strip().lower() != "tflexcad.exe":
            return False
        prefix = os.fsencode("WINEPREFIX=" + os.environ["WINEPREFIX"])
        if prefix not in (proc / "environ").read_bytes().split(b"\0"):
            return False
        with (proc / "maps").open("rb") as mappings:
            return any(
                line.rstrip(b"\n").split(None, 5)[5:] == [os.fsencode(exe)] for line in mappings
            )
    except (PermissionError, FileNotFoundError, ProcessLookupError):
        return False


def no_window(proc):
    # Не предлагать завершение при неизвестном состоянии X11/Wayland.
    display = os.environ.get("DISPLAY")
    if not display or os.fsencode("DISPLAY=" + display) not in (proc / "environ").read_bytes().split(b"\0"):
        return False
    # Не предлагаем прервать загрузку, открытый документ или расчёт.
    start = int((proc / "stat").read_text().rsplit(")", 1)[1].split()[19])
    uptime = float(Path("/proc/uptime").read_text().split()[0])
    if uptime - start / os.sysconf("SC_CLK_TCK") < 60:
        return False
    for fd in (proc / "fd").iterdir():
        try:
            target = os.readlink(fd).lower()
        except FileNotFoundError:
            continue
        if target.endswith((".grb", ".grs", ".tfa", ".tmp")) and "/macros/" not in target:
            return False
    try:
        clients = xprop("-root", "_NET_CLIENT_LIST")
        if clients.returncode or b"window id #" not in clients.stdout:
            return False
        for window in re.findall(rb"0x[0-9a-fA-F]+", clients.stdout):
            owner = xprop("-id", window, "_NET_WM_PID", "WM_CLASS")
            if owner.returncode:
                return False
            if owner.stdout.partition(b"\n")[0].endswith(b"= " + proc.name.encode()):
                return False
            if b'"tflexcad.exe"' in owner.stdout.lower() and b"(CARDINAL)" not in owner.stdout:
                return False
    except (OSError, subprocess.SubprocessError):
        return False
    return True


def xprop(*args):
    return subprocess.run(
        ["xprop", *args], env=dict(os.environ, LC_ALL="C"),
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=3,
    )


def main_window(exe, token):
    # При ProgIDOpen PID wine start отличается от PID самой программы.
    clients = xprop("-root", "_NET_CLIENT_LIST")
    if clients.returncode or b"window id #" not in clients.stdout:
        return None
    for window in re.findall(rb"0x[0-9a-fA-F]+", clients.stdout):
        props = xprop("-id", window, "WM_CLASS", "_NET_WM_NAME", "_NET_WM_PID").stdout
        if b'"tflexcad.exe"' not in props.lower() or b'= "T-FLEX CAD ' not in props:
            continue
        owner = re.search(rb"_NET_WM_PID\(CARDINAL\) = (\d+)", props)
        if not owner:
            continue
        pid = int(owner[1])
        proc = Path("/proc") / str(pid)
        try:
            if same_install(proc, exe) and token in (proc / "environ").read_bytes().split(b"\0"):
                return pid, window
        except (FileNotFoundError, ProcessLookupError, PermissionError):
            continue
    return None


def destroyed(window):
    result = xprop("-id", window, "WM_CLASS")
    return result.returncode != 0 and b"BadWindow" in result.stderr


def solving():
    prefix = os.fsencode("WINEPREFIX=" + os.environ["WINEPREFIX"])
    result = subprocess.run(["pgrep", "-u", str(os.getuid()), "-ix", "FEM(Proxy|Engine)[.]exe"],
                            stdout=subprocess.PIPE)
    if result.returncode not in (0, 1):
        return True
    for pid in result.stdout.decode().split():
        try:
            if prefix in (Path("/proc") / pid / "environ").read_bytes().split(b"\0"):
                return True
        except (FileNotFoundError, ProcessLookupError):
            continue
    return False


def finish_closed(fd, proc, exe, window):
    # Обычный выход Wine после расчёта может занимать несколько секунд.
    if select.select([fd], [], [], 60)[0]:
        return
    if not destroyed(window) or not same_install(proc, exe) or solving() or not no_window(proc):
        return
    if select.select([fd], [], [], 5)[0]:
        return
    if destroyed(window) and same_install(proc, exe) and not solving() and no_window(proc):
        signal.pidfd_send_signal(fd, signal.SIGTERM)
        print(f"PID {proc.name}: SIGTERM после уничтожения главного окна", flush=True)


def watch(exe):
    token = os.fsencode("TFLEX_LAUNCH_ID=" + os.environ["TFLEX_LAUNCH_ID"])
    for _ in range(90):
        match = main_window(exe, token)
        if match:
            break
        time.sleep(2)
    else:
        return
    pid, window = match
    proc = Path("/proc") / str(pid)
    fd = os.pidfd_open(pid)
    try:
        if not same_install(proc, exe) or token not in (proc / "environ").read_bytes().split(b"\0"):
            return
        # xprop -spy ждёт DestroyNotify. Сворачивание не уничтожает окно.
        with subprocess.Popen(["xprop", "-spy", "-id", window, "WM_CLASS"],
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) as spy:
            try:
                spy_fd = os.pidfd_open(spy.pid)
                try:
                    if fd in select.select([fd, spy_fd], [], [])[0]:
                        return
                finally:
                    os.close(spy_fd)
            finally:
                if spy.poll() is None:
                    spy.terminate()
        if destroyed(window):
            finish_closed(fd, proc, exe, window)
    finally:
        os.close(fd)


def check(pid, exe):
    proc = process_dir(pid)
    if not same_install(proc, exe):
        return 0
    print(f"T-FLEX уже запущен (PID {pid}). Для второго запуска задайте TFLEX_NEW_INSTANCE=1.",
          file=sys.stderr)
    if os.environ.get("TFLEX_GUI_ERRORS") != "1":
        return 1
    message = f"{exe.parent.parent.name} уже запущен (PID {pid})."
    if not no_window(proc) or solving() or not hasattr(os, "pidfd_open"):
        subprocess.run(["zenity", "--info", "--no-markup", "--text", message], check=True)
        return 1

    fd = os.pidfd_open(pid)
    try:
        if not same_install(proc, exe):
            return 0
        choice = subprocess.run([
            "zenity", "--question", "--default-cancel", "--no-markup", "--width=480",
            "--ok-label=Завершить и запустить заново", "--cancel-label=Отмена",
            "--text", message + "\nОкно не найдено. Принудительное завершение может "
            "прервать расчёт и уничтожить несохранённые изменения.",
        ])
        if choice.returncode or solving() or not no_window(proc) or not same_install(proc, exe):
            return 1
        signal.pidfd_send_signal(fd, signal.SIGTERM)
        if select.select([fd], [], [], 5)[0]:
            return 0
        print("Старый процесс не завершился, второй запуск отменён.", file=sys.stderr)
        return 1
    finally:
        os.close(fd)


if __name__ == "__main__":
    exe = Path(sys.argv[1]).resolve()
    if sys.argv[2:] == ["--watch"]:
        if hasattr(os, "pidfd_open"):
            try:
                watch(exe)
            except (FileNotFoundError, ProcessLookupError):
                if not exe.exists():
                    raise
        sys.exit(0)
    for arg in sys.argv[2:]:
        try:
            if check(int(arg), exe):
                sys.exit(1)
        except (FileNotFoundError, ProcessLookupError):
            if (Path("/proc") / arg).exists():
                raise
