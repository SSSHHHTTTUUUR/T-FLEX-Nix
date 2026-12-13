#!/usr/bin/env python3
"""Координаты снимка Hyprland и окна Win32 для T-FLEX.

Пиксель снимка переводится origin и scale этого монитора. Сдвиг в Win32
считается для одного окна (угол Win32 минус угол того же клиента Hyprland)
и не берётся одной парой на все HWND. В wtool HWND уходит только как 0x%x:
разбор базы 0 считает ведущие нули восьмеричными и останавливается на
первой цифре вне базы. Живые команды — обёртки, при импорте не запускаются.
"""
from __future__ import annotations

import argparse
import ctypes
import json
import os
import re
import subprocess
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
CAL = Path(os.environ.get("CADCTL_CAL", HERE / "calibration.json"))
TITLE_NEEDLE = os.environ.get("CADCTL_TITLE", "T-FLEX")
_EVIDENCE_WTOOL = Path.home() / "tflex18-evidence/final/tools/wtool.exe"
_HEX_DIGITS = frozenset("0123456789abcdef")
_OCT_DIGITS = frozenset("01234567")
_DEC_DIGITS = frozenset("0123456789")
_HWND_RE = re.compile(r"hwnd=([0-9A-Fa-f]+)")
_RECT_RE = re.compile(r"rect=(-?\d+),(-?\d+) (\d+)x(\d+)")
_TITLE_RE = re.compile(r'title="(.*)"\s*$')
_HWND_TOKEN = re.compile(r"0[xX][0-9A-Fa-f]+")
# Команды wtool, у которых второй аргумент — HWND. Сюда не входит wsettext.
_HWND_ARG_COMMANDS = frozenset({
    "children", "close", "printwin", "wtext", "childat",
    "msgclick", "msgmove", "unlayer",
})
_SKIP_CLASS = frozenset({
    "kitty", "alacritty", "org.wezfurlong.wezterm", "foot",
})
CLICK_HELP = (
    "Нужен HWND. В wtool он передаётся только как 0x и строчные hex-цифры. "
    "Проверка: under и where, затем list или wtext."
)


def format_hwnd(hwnd: int) -> str:
    """Всегда 0x%x: строчные hex-цифры и префикс 0x, без добивки нулями."""
    if isinstance(hwnd, bool) or not isinstance(hwnd, int):
        raise TypeError("HWND должен быть int")
    if hwnd < 0:
        raise ValueError("HWND отрицательный")
    return "0x%x" % hwnd


def parse_hwnd(text: str) -> int:
    """Как C strtoull(text, NULL, 0), не как Python int(text, 0).

    Ведущий 0 без 0x — восьмеричный. Цифра вне базы не отвергает строку:
    разбор останавливается, хвост отбрасывается. Поэтому голая строка
    00000000000100a2 даёт 0x40. int(s, 0) такую строку отвергает целиком
    и ведущие нули восьмеричными не считает. В wtool этот разбор не
    передавать: туда уходит только format_hwnd.
    """
    s = text
    i = 0
    n = len(s)
    while i < n and s[i] in " \t\n\r\v\f":
        i += 1
    if i >= n:
        return 0
    sign = 1
    if s[i] == "+":
        i += 1
    elif s[i] == "-":
        sign = -1
        i += 1
    if i >= n:
        return 0
    base = 10
    alphabet = _DEC_DIGITS
    if s[i] == "0":
        nxt = s[i + 1] if i + 1 < n else ""
        hex_follow = i + 2 < n and s[i + 2].lower() in _HEX_DIGITS
        if nxt in "xX" and hex_follow:
            base = 16
            alphabet = _HEX_DIGITS
            i += 2
        else:
            base = 8
            alphabet = _OCT_DIGITS
    value = 0
    saw = False
    while i < n and s[i].lower() in alphabet:
        value = value * base + int(s[i], base)
        i += 1
        saw = True
    if not saw:
        return 0
    if sign < 0:
        value = -value
    return value


def parse_printed_hwnd(token: str) -> int:
    """Поле hwnd= из печати wtool (%p): шестнадцатеричные цифры.

    Ведущие нули здесь не восьмеричный префикс. parse_hwnd на такой строке
    останавливается на первой цифре 8, 9 или a-f и попадает в чужое окно.
    Обратно в wtool писать только format_hwnd.
    """
    s = token.strip()
    if s.lower().startswith("0x"):
        s = s[2:]
    if not s or any(c not in "0123456789abcdefABCDEF" for c in s):
        raise ValueError(f"не HWND из печати wtool: {token}")
    return int(s, 16)


def hwnd_for_wtool(hwnd: int | str) -> str:
    """Аргумент wtool. Голая строка с ведущими нулями отвергается.

    strtoull с базой 0 прочитал бы её как восьмеричную и оборвал на первой
    цифре вне базы. Принимается int или уже префиксированный 0x-токен,
    наружу всегда уходит format_hwnd.
    """
    if isinstance(hwnd, int):
        return format_hwnd(hwnd)
    s = str(hwnd).strip()
    if _HWND_TOKEN.fullmatch(s) is None:
        raise ValueError(
            "в wtool HWND только с префиксом 0x; ведущие нули strtoull "
            "читает как восьмеричные и останавливается на цифре вне базы"
        )
    return format_hwnd(parse_hwnd(s))


def _mon_origin_scale(mon: dict) -> tuple[float, float, float]:
    if "origin" in mon:
        ox, oy = mon["origin"]
    else:
        ox, oy = mon["x"], mon["y"]
    scale = float(mon["scale"])
    if scale == 0:
        raise ValueError("scale монитора равен 0")
    return float(ox), float(oy), scale


def predict(mon: dict, px: float, py: float) -> tuple[float, float]:
    """Физический пиксель снимка этого монитора → логическая точка.

    origin + pixel / scale. Это не координата HWND и не сдвиг окна.
    """
    ox, oy, scale = _mon_origin_scale(mon)
    return ox + float(px) / scale, oy + float(py) / scale


def to_x11(mon: dict, px: float, py: float) -> tuple[float, float]:
    """То же, что predict. Указатель X11 не получает сдвиг HWND."""
    return predict(mon, px, py)


def window_delta(
    wine_xy: tuple[float, float], hypr_xy: tuple[float, float],
) -> tuple[float, float]:
    """Сдвиг одного окна: угол Win32 минус угол этого клиента Hyprland."""
    return (
        float(wine_xy[0]) - float(hypr_xy[0]),
        float(wine_xy[1]) - float(hypr_xy[1]),
    )


def logical_to_win32(
    x: float, y: float, delta: tuple[float, float],
) -> tuple[float, float]:
    """Логическая точка плюс дельта того окна, в которое попадают."""
    return x + float(delta[0]), y + float(delta[1])


def shot_to_win32(
    mon: dict, px: float, py: float, delta: tuple[float, float],
) -> tuple[int, int]:
    """Снимок → Win32. delta обязательна и принадлежит одному окну."""
    lx, ly = predict(mon, px, py)
    wx, wy = logical_to_win32(lx, ly, delta)
    return int(round(wx)), int(round(wy))


def fits(
    child: tuple[float, float, float, float],
    parent: tuple[float, float, float, float],
) -> bool:
    """Ребёнок целиком внутри родителя. Прямоугольники — (x, y, w, h).

    Одинаковый сдвиг обоих углов сокращается: сравниваются края, не
    абсолютный X. Правый или нижний край за родителем — клип; совпадение
    края ещё внутри.
    """
    cx, cy, cw, ch = child
    px, py, pw, ph = parent
    rel_x = cx - px
    rel_y = cy - py
    if rel_x < 0 or rel_y < 0:
        return False
    if rel_x + cw > pw or rel_y + ch > ph:
        return False
    return True


def unix_to_wine_path(path: str) -> str:
    """Абсолютный путь Unix → Z:\\... без процесса Wine."""
    if not path.startswith("/"):
        raise ValueError("нужен абсолютный путь Unix")
    return "Z:" + path.replace("/", "\\")


def wine_to_unix_path(path: str) -> str:
    """Путь диска Z: обратно в Unix. Буква z/Z, слэши оба."""
    if len(path) < 2 or path[1] != ":" or path[0] not in "Zz":
        raise ValueError("ожидался путь Wine на диске Z:")
    rest = path[2:].replace("\\", "/")
    if not rest.startswith("/"):
        rest = "/" + rest
    return rest


def parse_wine_rect(line: str) -> tuple[int, int, int, int] | None:
    m = _RECT_RE.search(line)
    if not m:
        return None
    return tuple(int(v) for v in m.groups())  # type: ignore[return-value]


def parse_wine_list_line(line: str) -> dict | None:
    hm = _HWND_RE.search(line)
    rm = _RECT_RE.search(line)
    if not hm or not rm:
        return None
    x, y, w, h = (int(v) for v in rm.groups())
    tm = _TITLE_RE.search(line)
    return {
        "hwnd": parse_printed_hwnd(hm.group(1)),
        "x": x,
        "y": y,
        "w": w,
        "h": h,
        "size": (w, h),
        "title": tm.group(1) if tm else "",
    }


def window_key(
    hwnd: int | str | None = None,
    title: str | None = None,
    size: tuple[int, int] | None = None,
) -> str:
    """Ключ калибровки: HWND, иначе заголовок и размер этого окна."""
    if hwnd is not None:
        return hwnd_for_wtool(hwnd)
    if title is None or size is None:
        raise ValueError("нужен hwnd или пара title и size")
    w, h = size
    return f"{title}\t{int(w)}x{int(h)}"


def remember_window_delta(
    cal: dict,
    delta: tuple[float, float],
    hwnd: int | str | None = None,
    title: str | None = None,
    size: tuple[int, int] | None = None,
) -> dict:
    """Кладёт дельту под ключ одного окна. Чужие ключи не затирает."""
    key = window_key(hwnd=hwnd, title=title, size=size)
    out = dict(cal)
    windows = dict(out.get("windows") or {})
    rec: dict = {"delta": [float(delta[0]), float(delta[1])]}
    if title is not None:
        rec["title"] = title
    if size is not None:
        rec["size"] = [int(size[0]), int(size[1])]
    windows[key] = rec
    out["windows"] = windows
    return out


def lookup_window_delta(
    cal: dict,
    hwnd: int | str | None = None,
    title: str | None = None,
    size: tuple[int, int] | None = None,
) -> tuple[float, float]:
    """Дельта только запрошенного окна.

    Запись верхнего уровня на все HWND не читается: у диалога и главного
    окна разница углов разная, подставлять чужую нельзя.
    """
    key = window_key(hwnd=hwnd, title=title, size=size)
    windows = cal.get("windows")
    if not isinstance(windows, dict) or key not in windows:
        raise KeyError(key)
    raw = windows[key]["delta"]
    return float(raw[0]), float(raw[1])


def _as_pair(seq: object) -> tuple[int, int] | None:
    if not isinstance(seq, (list, tuple)) or len(seq) < 2:
        return None
    try:
        return int(seq[0]), int(seq[1])
    except (TypeError, ValueError):
        return None


def hypr_match(
    clients: list[dict],
    title: str,
    size: tuple[int, int],
    class_needle: str = "",
) -> dict | None:
    """Клиент Hyprland с тем же заголовком и размером. Терминалы пропускаются."""
    want = class_needle.casefold()
    tw, th = int(size[0]), int(size[1])
    for client in clients:
        klass = (client.get("class") or "").casefold()
        if klass in _SKIP_CLASS:
            continue
        if want and want not in klass:
            continue
        if (client.get("title") or "") != title:
            continue
        csize = _as_pair(client.get("size"))
        if csize != (tw, th):
            continue
        return client
    return None


def collect_window_deltas(
    clients: list[dict],
    wine_lines: list[str],
    class_needle: str = "",
) -> list[dict]:
    """Пары Hyprland/Win32 по заголовку и размеру. У каждого HWND своя дельта."""
    found: list[dict] = []
    for line in wine_lines:
        parsed = parse_wine_list_line(line)
        if parsed is None:
            continue
        client = hypr_match(clients, parsed["title"], parsed["size"], class_needle)
        if client is None:
            continue
        hat = _as_pair(client.get("at"))
        if hat is None:
            continue
        delta = window_delta((parsed["x"], parsed["y"]), hat)
        found.append({
            "hwnd": parsed["hwnd"],
            "title": parsed["title"],
            "size": parsed["size"],
            "x": parsed["x"],
            "y": parsed["y"],
            "delta": delta,
            "hypr_at": hat,
        })
    return found


def store_matched_deltas(cal: dict, matched: list[dict]) -> dict:
    """Пишет дельты по HWND и по title+size. Одной пары на все окна нет."""
    out = dict(cal)
    for item in matched:
        out = remember_window_delta(
            out, item["delta"],
            hwnd=item["hwnd"], title=item["title"], size=item["size"],
        )
        if item["title"]:
            out = remember_window_delta(
                out, item["delta"],
                title=item["title"], size=item["size"],
            )
    return out


def verify_plan(
    hwnd: int | str, x: int | None = None, y: int | None = None,
) -> list[str]:
    """Шаги проверки клика: under и where, затем list или wtext.

    HWND в wtext уже с префиксом 0x.
    """
    h = hwnd_for_wtool(hwnd)
    if x is None or y is None:
        under = "under X Y"
    else:
        under = f"under {int(x)} {int(y)}"
    return [under, "where", "list", f"wtext {h}"]


def click_hwnd_plan(
    hwnd: int | str, x: int | float, y: int | float, button: int = 1,
) -> dict:
    """План клика в точку окна. HWND обязателен и уже отформатирован."""
    h = hwnd_for_wtool(hwnd)
    xi, yi, bi = int(x), int(y), int(button)
    return {
        "hwnd": h,
        "under": ["under", str(xi), str(yi)],
        "where": ["where"],
        "click": ["click", str(xi), str(yi), str(bi)],
        "after": [["list"], ["wtext", h]],
        "verify_plan": verify_plan(h, xi, yi),
    }


def click_wine_plan(
    hwnd: int | str, x: int | float, y: int | float, button: int = 1,
) -> dict:
    """То же, что click_hwnd_plan: точка уже в координатах Win32."""
    return click_hwnd_plan(hwnd, x, y, button)


def wtool_path() -> Path:
    env = os.environ.get("CADCTL_WTOOL")
    if env:
        return Path(env)
    if _EVIDENCE_WTOOL.is_file():
        return _EVIDENCE_WTOOL
    return HERE / "wtool.exe"


def wine_env() -> dict[str, str]:
    env = os.environ.copy()
    env["WINEPREFIX"] = os.environ.get(
        "WINEPREFIX", str(Path.home() / ".local/share/tflex17/prefix"),
    )
    env.setdefault("WINEDEBUG", "-all")
    return env


def wtool(*args: str, timeout: int = 30) -> str:
    """Тонкая обёртка wine+wtool. Не вызывается при импорте.

    wsettext не вызывается: он кладёт байты в wchar_t и портит кириллицу.
    Текст уходит командой type (Unicode). HWND переформатируется в 0x%x.
    """
    if not args:
        raise SystemExit("cadctl: пустая команда wtool")
    if args[0] == "wsettext":
        raise SystemExit("cadctl: wsettext не используется, текст через type")
    argv = list(args)
    if argv[0] in _HWND_ARG_COMMANDS:
        if len(argv) < 2:
            raise SystemExit(f"cadctl: {argv[0]} нужен HWND")
        try:
            argv[1] = hwnd_for_wtool(argv[1])
        except (TypeError, ValueError) as exc:
            raise SystemExit(f"cadctl: {exc}") from exc
    exe = wtool_path()
    if not exe.is_file():
        raise SystemExit(f"cadctl: нет {exe}")
    proc = subprocess.run(
        ["wine", str(exe), *argv],
        text=True, capture_output=True, env=wine_env(), timeout=timeout,
    )
    text = (proc.stdout or "") + (proc.stderr or "")
    if proc.returncode != 0:
        raise SystemExit(f"cadctl: wtool {' '.join(argv)} → {proc.returncode}\n{text}")
    return text


def load_cal(path: Path | None = None) -> dict:
    p = path or CAL
    if p.is_file():
        data = json.loads(p.read_text())
        if isinstance(data, dict):
            return data
    return {}


def save_cal(data: dict, path: Path | None = None) -> None:
    p = path or CAL
    p.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")


class _Dpy(ctypes.c_void_p):
    pass


class X11:
    """Живой XWayland. Конструктор открывает DISPLAY и при импорте не зовётся."""

    def __init__(self) -> None:
        self.x = ctypes.cdll.LoadLibrary("libX11.so.6")
        self.xt = ctypes.cdll.LoadLibrary("libXtst.so.6")
        self.x.XOpenDisplay.argtypes = [ctypes.c_char_p]
        self.x.XOpenDisplay.restype = ctypes.c_void_p
        self.dpy = self.x.XOpenDisplay(None)
        if not self.dpy:
            raise SystemExit("cadctl: нет DISPLAY")
        self.x.XDefaultScreen.argtypes = [ctypes.c_void_p]
        self.x.XDefaultScreen.restype = ctypes.c_int
        self.x.XRootWindow.argtypes = [ctypes.c_void_p, ctypes.c_int]
        self.x.XRootWindow.restype = ctypes.c_ulong
        self.x.XDisplayWidth.argtypes = [ctypes.c_void_p, ctypes.c_int]
        self.x.XDisplayWidth.restype = ctypes.c_int
        self.x.XDisplayHeight.argtypes = [ctypes.c_void_p, ctypes.c_int]
        self.x.XDisplayHeight.restype = ctypes.c_int
        self.screen = self.x.XDefaultScreen(self.dpy)
        self.root = self.x.XRootWindow(self.dpy, self.screen)
        self.x.XQueryPointer.argtypes = [
            ctypes.c_void_p, ctypes.c_ulong,
            ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.c_ulong),
            ctypes.POINTER(ctypes.c_int), ctypes.POINTER(ctypes.c_int),
            ctypes.POINTER(ctypes.c_int), ctypes.POINTER(ctypes.c_int),
            ctypes.POINTER(ctypes.c_uint),
        ]
        self.x.XQueryPointer.restype = ctypes.c_int
        self.xt.XTestFakeMotionEvent.argtypes = [
            ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_ulong,
        ]
        self.xt.XTestFakeButtonEvent.argtypes = [
            ctypes.c_void_p, ctypes.c_uint, ctypes.c_int, ctypes.c_ulong,
        ]
        self.x.XFlush.argtypes = [ctypes.c_void_p]
        self.x.XSync.argtypes = [ctypes.c_void_p, ctypes.c_int]
        self.x.XFetchName.argtypes = [
            ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_char_p),
        ]
        self.x.XFetchName.restype = ctypes.c_int
        self.x.XFree.argtypes = [ctypes.c_void_p]
        self.x.XGetWindowAttributes.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_void_p]
        self.x.XQueryTree.argtypes = [
            ctypes.c_void_p, ctypes.c_ulong,
            ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.c_ulong),
            ctypes.POINTER(ctypes.POINTER(ctypes.c_ulong)), ctypes.POINTER(ctypes.c_uint),
        ]
        self.x.XQueryTree.restype = ctypes.c_int

    def size(self) -> tuple[int, int]:
        return (self.x.XDisplayWidth(self.dpy, self.screen),
                self.x.XDisplayHeight(self.dpy, self.screen))

    def pointer(self) -> tuple[int, int, int]:
        root = ctypes.c_ulong()
        child = ctypes.c_ulong()
        rx = ctypes.c_int()
        ry = ctypes.c_int()
        wx = ctypes.c_int()
        wy = ctypes.c_int()
        mask = ctypes.c_uint()
        self.x.XQueryPointer(self.dpy, self.root, ctypes.byref(root), ctypes.byref(child),
                             ctypes.byref(rx), ctypes.byref(ry), ctypes.byref(wx),
                             ctypes.byref(wy), ctypes.byref(mask))
        return rx.value, ry.value, child.value

    def name(self, window: int) -> str:
        if not window:
            return ""
        buf = ctypes.c_char_p()
        if not self.x.XFetchName(self.dpy, window, ctypes.byref(buf)) or not buf.value:
            return ""
        text = buf.value.decode("latin1", "replace")
        self.x.XFree(buf)
        return text

    def move(self, x: int, y: int) -> None:
        self.xt.XTestFakeMotionEvent(self.dpy, -1, int(x), int(y), 0)
        self.x.XFlush(self.dpy)
        self.x.XSync(self.dpy, 0)

    def click(self, x: int, y: int, button: int = 1) -> None:
        self.move(x, y)
        time.sleep(0.05)
        self.xt.XTestFakeButtonEvent(self.dpy, button, 1, 0)
        self.x.XFlush(self.dpy)
        time.sleep(0.04)
        self.xt.XTestFakeButtonEvent(self.dpy, button, 0, 0)
        self.x.XFlush(self.dpy)
        self.x.XSync(self.dpy, 0)

    def ancestry(self, window: int) -> list[str]:
        names: list[str] = []
        current = window
        for _ in range(8):
            if not current or current == self.root:
                break
            names.append(self.name(current))
            root = ctypes.c_ulong()
            parent = ctypes.c_ulong()
            kids = ctypes.POINTER(ctypes.c_ulong)()
            n = ctypes.c_uint()
            if not self.x.XQueryTree(self.dpy, current, ctypes.byref(root), ctypes.byref(parent),
                                     ctypes.byref(kids), ctypes.byref(n)):
                break
            if n.value:
                self.x.XFree(kids)
            current = parent.value
        return names

    def children(self) -> list[int]:
        root = ctypes.c_ulong()
        parent = ctypes.c_ulong()
        kids = ctypes.POINTER(ctypes.c_ulong)()
        n = ctypes.c_uint()
        if not self.x.XQueryTree(self.dpy, self.root, ctypes.byref(root), ctypes.byref(parent),
                                 ctypes.byref(kids), ctypes.byref(n)):
            return []
        out = [kids[i] for i in range(n.value)]
        if n.value:
            self.x.XFree(kids)
        return out


def monitors() -> list[dict]:
    raw = subprocess.check_output(["hyprctl", "monitors", "-j"], text=True)
    mons = json.loads(raw)
    out = []
    for m in mons:
        scale = float(m.get("scale") or 1)
        out.append({
            "name": m["name"],
            "x": int(m["x"]),
            "y": int(m["y"]),
            "width": int(m["width"]),
            "height": int(m["height"]),
            "scale": scale,
            "logical_w": int(m["width"] / scale),
            "logical_h": int(m["height"] / scale),
            "focused": bool(m.get("focused")),
        })
    return out


def hypr_cursor() -> tuple[int, int] | None:
    try:
        raw = subprocess.check_output(["hyprctl", "cursorpos"], text=True).strip()
    except (OSError, subprocess.CalledProcessError):
        return None
    parts = raw.replace(",", " ").split()
    if len(parts) < 2:
        return None
    return int(float(parts[0])), int(float(parts[1]))


def hypr_clients() -> list[dict]:
    return json.loads(subprocess.check_output(["hyprctl", "clients", "-j"], text=True))


def wine_cursor() -> str:
    exe = wtool_path()
    if not exe.is_file():
        return "wtool missing"
    try:
        out = subprocess.check_output(
            ["wine", str(exe), "where"],
            text=True, stderr=subprocess.DEVNULL, env=wine_env(), timeout=20,
        )
    except (OSError, subprocess.CalledProcessError, subprocess.TimeoutExpired) as exc:
        return f"wine where failed: {exc}"
    return " ".join(out.split())


def mon_by_name(name: str) -> dict:
    for m in monitors():
        if m["name"] == name:
            return m
    raise SystemExit(f"cadctl: нет монитора {name}")


def cmd_probe(_: argparse.Namespace) -> None:
    x11 = X11()
    w, h = x11.size()
    px, py, child = x11.pointer()
    print(f"x11_root {w}x{h} pointer {px},{py} child {child} name={x11.name(child)!r}")
    print(f"hypr_cursor {hypr_cursor()}")
    for m in monitors():
        print(
            f"monitor {m['name']} origin {m['x']},{m['y']} "
            f"physical {m['width']}x{m['height']} scale {m['scale']} "
            f"logical {m['logical_w']}x{m['logical_h']} focused {m['focused']}"
        )
    print("wine", wine_cursor())


def cmd_calibrate(ns: argparse.Namespace) -> None:
    """Снимает дельту каждого совпавшего окна, не одну пару на все HWND."""
    needle = ns.title or TITLE_NEEDLE
    listed = wtool("list", needle)
    matched = collect_window_deltas(hypr_clients(), listed.splitlines(), ns.class_)
    matched = [m for m in matched if needle.casefold() in m["title"].casefold()]
    if not matched:
        raise SystemExit(
            f"cadctl: нет пары Hyprland/Win32 для «{needle}». "
            "Общая дельта не записывается."
        )
    data = store_matched_deltas(load_cal(), matched)
    save_cal(data)
    for item in matched:
        dx, dy = item["delta"]
        print(
            f"{format_hwnd(item['hwnd'])} delta {dx},{dy} "
            f"size {item['size'][0]}x{item['size'][1]} title={item['title']}"
        )
    print(f"wrote {CAL} windows={len(data.get('windows') or {})}")


def resolve_delta(ns: argparse.Namespace) -> tuple[float, float]:
    """Явная пара этого вызова или запись конкретного окна. Общей нет."""
    if ns.dx is not None or ns.dy is not None:
        if ns.dx is None or ns.dy is None:
            raise SystemExit("cadctl: --dx и --dy задаются вместе")
        return float(ns.dx), float(ns.dy)
    cal = load_cal()
    try:
        return lookup_window_delta(cal, hwnd=ns.hwnd)
    except KeyError:
        pass
    if ns.title and ns.width is not None and ns.height is not None:
        try:
            return lookup_window_delta(
                cal, title=ns.title, size=(ns.width, ns.height),
            )
        except KeyError:
            pass
    raise SystemExit(
        "cadctl: нет дельты этого окна (hwnd или title+size). "
        "Одна пара на все окна не применяется."
    )


def cmd_click_at(ns: argparse.Namespace) -> None:
    plan = click_hwnd_plan(ns.hwnd, ns.x, ns.y, ns.button)
    under = wtool(*plan["under"])
    print(under.rstrip())
    if not ns.force and TITLE_NEEDLE.casefold() not in under.casefold():
        raise SystemExit(
            f"cadctl: under {int(ns.x)},{int(ns.y)} не в окне «{TITLE_NEEDLE}». Клик отменён."
        )
    wtool("move", str(int(ns.x)), str(int(ns.y)))
    where = wtool(*plan["where"])
    print(where.rstrip())
    cur = where.splitlines()[0] if where.splitlines() else ""
    if not ns.force and not cur.replace(" ", "").startswith(f"cursor={int(ns.x)},{int(ns.y)}"):
        raise SystemExit(f"cadctl: курсор {cur}, ждали {int(ns.x)},{int(ns.y)}")
    if not ns.force and TITLE_NEEDLE.casefold() not in where.casefold():
        raise SystemExit(
            f"cadctl: where не в окне «{TITLE_NEEDLE}». Клик отменён."
        )
    wtool(*plan["click"])
    for step in plan["after"]:
        print(wtool(*step).rstrip())
    print(f"clicked {plan['hwnd']} {int(ns.x)},{int(ns.y)}")


def cmd_click_local(ns: argparse.Namespace) -> None:
    mon = mon_by_name(ns.monitor)
    delta = resolve_delta(ns)
    x, y = shot_to_win32(mon, ns.x, ns.y, delta)
    lx, ly = predict(mon, ns.x, ns.y)
    print(f"logical {lx},{ly} delta {delta[0]},{delta[1]} win32 {x},{y}")
    cmd_click_at(argparse.Namespace(
        hwnd=ns.hwnd, x=x, y=y, button=ns.button, force=ns.force,
    ))


def cmd_where(_: argparse.Namespace) -> None:
    print(wtool("where").rstrip())
    x11 = X11()
    ax, ay, _ = x11.pointer()
    print(f"hypr_cursor {hypr_cursor()} x11 {ax},{ay}")


def cmd_tree(ns: argparse.Namespace) -> None:
    print(wtool("list", ns.filter or "").rstrip())


def cmd_children(ns: argparse.Namespace) -> None:
    print(wtool("children", hwnd_for_wtool(ns.hwnd)).rstrip())


def cmd_windows(_: argparse.Namespace) -> None:
    x11 = X11()
    for win in x11.children():
        name = x11.name(win)
        if name:
            print(f"x11 {format_hwnd(win)} {name}")
    exe = wtool_path()
    if not exe.is_file():
        print("wtool missing, wine windows skipped")
        return
    subprocess.run(["wine", str(exe), "list", TITLE_NEEDLE], env=wine_env(), check=False)


def cmd_type(ns: argparse.Namespace) -> None:
    # Unicode через wtool type. wsettext кириллицу портит и не вызывается.
    wtool("focus", TITLE_NEEDLE)
    wtool("type", ns.text)


def cmd_shot(ns: argparse.Namespace) -> None:
    out = Path(ns.out)
    subprocess.run(["grim", "-o", ns.monitor, str(out)], check=True)
    print(f"shot {out} monitor {ns.monitor} (физические пиксели этого монитора)")


def cmd_screen(_: argparse.Namespace) -> None:
    print(wtool("screen").rstrip())


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description="координаты T-FLEX под Hyprland/XWayland")
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("probe")
    cal = sub.add_parser("calibrate", help="дельта каждого окна, не одна пара")
    cal.add_argument("--title", default="")
    cal.add_argument("--class", dest="class_", default="")
    align = sub.add_parser("align", help="то же, что calibrate")
    align.add_argument("--title", default="")
    align.add_argument("--class", dest="class_", default="")
    sub.add_parser("windows")
    sub.add_parser("where")
    sub.add_parser("screen")
    tr = sub.add_parser("tree")
    tr.add_argument("--filter", default="T-FLEX")
    ch = sub.add_parser("children")
    ch.add_argument("--hwnd", required=True)
    for name in ("click-hwnd", "click-wine"):
        sp = sub.add_parser(name, help=CLICK_HELP, description=CLICK_HELP)
        sp.add_argument("--hwnd", required=True, help="HWND с префиксом 0x")
        sp.add_argument("--x", type=int, required=True)
        sp.add_argument("--y", type=int, required=True)
        sp.add_argument("--button", type=int, default=1)
        sp.add_argument("--force", action="store_true")
    local = sub.add_parser("click-local", help=CLICK_HELP, description=CLICK_HELP)
    local.add_argument("--monitor", required=True)
    local.add_argument("--x", type=float, required=True)
    local.add_argument("--y", type=float, required=True)
    local.add_argument("--hwnd", required=True, help="HWND с префиксом 0x")
    local.add_argument("--title", default="")
    local.add_argument("--width", type=int)
    local.add_argument("--height", type=int)
    local.add_argument("--dx", type=float)
    local.add_argument("--dy", type=float)
    local.add_argument("--button", type=int, default=1)
    local.add_argument("--force", action="store_true")
    t = sub.add_parser("type", help="Unicode через wtool type, не wsettext")
    t.add_argument("text")
    s = sub.add_parser("shot")
    s.add_argument("--monitor", required=True)
    s.add_argument("--out", required=True)
    return p


def main(argv: list[str] | None = None) -> None:
    ns = build_parser().parse_args(argv)
    {
        "probe": cmd_probe,
        "calibrate": cmd_calibrate,
        "align": cmd_calibrate,
        "windows": cmd_windows,
        "where": cmd_where,
        "tree": cmd_tree,
        "children": cmd_children,
        "screen": cmd_screen,
        "click-wine": cmd_click_at,
        "click-hwnd": cmd_click_at,
        "click-local": cmd_click_local,
        "type": cmd_type,
        "shot": cmd_shot,
    }[ns.cmd](ns)


if __name__ == "__main__":
    main()
