#!/usr/bin/env python3
"""Координаты cadctl без DISPLAY, Wine и T-FLEX.

Числа сдвига ниже — записанный сеанс 2026-12-10, не константа tools/cadctl.py.
"""
from __future__ import annotations

import io
import os
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))

import cadctl  # noqa: E402


# Записанный сеанс: разница углов главного окна и диалога активации.
SESSION_MAIN = (2560, 0)
SESSION_DIALOG = (2557, -35)


class TestPredict(unittest.TestCase):
    def test_edp_origin_and_scale(self) -> None:
        mon = {"name": "eDP-1", "x": 696, "y": 1440, "scale": 1.25}
        self.assertEqual(cadctl.predict(mon, 200, 160), (856.0, 1568.0))
        self.assertEqual(cadctl.to_x11(mon, 200, 160), (856.0, 1568.0))

    def test_edp_origin_key(self) -> None:
        mon = {"origin": (696, 1440), "scale": 1.25}
        self.assertEqual(cadctl.predict(mon, 200, 160), (856.0, 1568.0))

    def test_hdmi_identity(self) -> None:
        mon = {"name": "HDMI-A-1", "x": 0, "y": 0, "scale": 1}
        self.assertEqual(cadctl.predict(mon, 200, 160), (200.0, 160.0))
        self.assertEqual(cadctl.to_x11(mon, 200, 160), cadctl.predict(mon, 200, 160))

    def test_zero_delta_is_logical_point(self) -> None:
        edp = {"x": 696, "y": 1440, "scale": 1.25}
        self.assertEqual(cadctl.shot_to_win32(edp, 200, 160, (0, 0)), (856, 1568))


class TestWin32Delta(unittest.TestCase):
    def test_same_point_two_deltas_differ(self) -> None:
        mon = {"x": 0, "y": 0, "scale": 1}
        logical = cadctl.predict(mon, 200, 160)
        main = cadctl.logical_to_win32(logical[0], logical[1], SESSION_MAIN)
        dialog = cadctl.logical_to_win32(logical[0], logical[1], SESSION_DIALOG)
        self.assertNotEqual(main, dialog)
        self.assertEqual(main, (2760.0, 160.0))
        self.assertEqual(dialog, (2757.0, 125.0))
        self.assertEqual(cadctl.shot_to_win32(mon, 200, 160, SESSION_MAIN), (2760, 160))
        self.assertEqual(cadctl.shot_to_win32(mon, 200, 160, SESSION_DIALOG), (2757, 125))

    def test_delta_required(self) -> None:
        mon = {"x": 0, "y": 0, "scale": 1}
        with self.assertRaises(TypeError):
            cadctl.shot_to_win32(mon, 200, 160)  # type: ignore[misc]

    def test_delta_is_corner_subtraction(self) -> None:
        # Углы сеанса: Win32 (2562, 44) минус Hyprland (2, 44).
        self.assertEqual(cadctl.window_delta((2562, 44), (2, 44)), (2560.0, 0.0))
        self.assertEqual(cadctl.window_delta((2567, 45), (10, 80)), (2557.0, -35.0))
        self.assertNotEqual(
            cadctl.window_delta((2562, 44), (2, 44)),
            cadctl.window_delta((2567, 45), (10, 80)),
        )

    def test_lookup_is_per_window(self) -> None:
        clients = [
            {
                "title": "T-FLEX main",
                "class": "kitty",
                "at": [0, 0],
                "size": [3436, 1394],
            },
            {
                "title": "T-FLEX main",
                "class": "tflexcad.exe",
                "at": [2, 44],
                "size": [3436, 1394],
            },
            {
                "title": "Activation",
                "class": "tflexcad.exe",
                "at": [10, 80],
                "size": [400, 300],
            },
        ]
        lines = [
            'hwnd=000000000001009e pid=1 vis=1 ovr=0 rect=2562,44 3436x1394 '
            'style=0 ex=0 class="Afx" title="T-FLEX main"',
            'hwnd=0000000000020010 pid=1 vis=1 ovr=0 rect=2567,45 400x300 '
            'style=0 ex=0 class="Afx" title="Activation"',
        ]
        matched = cadctl.collect_window_deltas(clients, lines)
        self.assertEqual(len(matched), 2)
        self.assertEqual(matched[0]["hwnd"], 0x1009e)
        self.assertNotEqual(matched[0]["hwnd"], cadctl.parse_hwnd("000000000001009e"))
        cal = cadctl.store_matched_deltas({}, matched)
        # Яд: единственная пара, которую нельзя подставлять во все окна.
        cal["pointer"] = {"wine_minus_hypr": [2560, 0]}
        main = cadctl.lookup_window_delta(cal, hwnd=0x1009e)
        dialog = cadctl.lookup_window_delta(cal, hwnd="0x20010")
        self.assertEqual(main, (2560.0, 0.0))
        self.assertEqual(dialog, (2557.0, -35.0))
        self.assertNotEqual(main, dialog)
        by_title = cadctl.lookup_window_delta(cal, title="Activation", size=(400, 300))
        self.assertEqual(by_title, dialog)
        with self.assertRaises(KeyError):
            cadctl.lookup_window_delta(
                {"pointer": {"wine_minus_hypr": [2560, 0]}}, hwnd=0x1009e,
            )

    def test_generic_subtraction(self) -> None:
        self.assertEqual(cadctl.window_delta((10, 20), (3, 5)), (7.0, 15.0))


class TestFits(unittest.TestCase):
    def test_inside_and_clipped(self) -> None:
        parent = (0, 0, 100, 80)
        self.assertTrue(cadctl.fits((10, 10, 20, 20), parent))
        self.assertTrue(cadctl.fits((0, 0, 100, 80), parent))
        self.assertFalse(cadctl.fits((90, 0, 20, 10), parent))
        self.assertFalse(cadctl.fits((0, 70, 10, 20), parent))
        self.assertFalse(cadctl.fits((-1, 0, 10, 10), parent))
        self.assertTrue(cadctl.fits((90, 70, 10, 10), parent))

    def test_same_offset_does_not_change_result(self) -> None:
        parent = (10, 20, 100, 80)
        inside = (15, 25, 10, 10)
        clipped = (10, 20, 100, 90)

        def shift(rect: tuple[int, int, int, int], dx: int, dy: int):
            return (rect[0] + dx, rect[1] + dy, rect[2], rect[3])

        for dx, dy in (SESSION_MAIN, SESSION_DIALOG, (3, -7)):
            self.assertTrue(cadctl.fits(inside, parent))
            self.assertTrue(cadctl.fits(shift(inside, dx, dy), shift(parent, dx, dy)))
            self.assertFalse(cadctl.fits(clipped, parent))
            self.assertEqual(
                cadctl.fits(clipped, parent),
                cadctl.fits(shift(clipped, dx, dy), shift(parent, dx, dy)),
            )
            self.assertEqual(
                cadctl.fits(inside, parent),
                cadctl.fits(shift(inside, dx, dy), shift(parent, dx, dy)),
            )


class TestHwnd(unittest.TestCase):
    def test_strtoull_octal_stop(self) -> None:
        bare = "00000000000100a2"
        self.assertEqual(cadctl.parse_hwnd(bare), 0x40)
        self.assertEqual(cadctl.format_hwnd(cadctl.parse_hwnd(bare)), "0x40")
        self.assertEqual(cadctl.parse_hwnd("0x00000000000100a2"), 0x100a2)
        self.assertNotEqual(cadctl.parse_hwnd(bare), cadctl.parse_hwnd("0x" + "100a2"))
        with self.assertRaises(ValueError):
            int(bare, 0)

    def test_digits_only_leading_zeros_differ_from_hex_prefix(self) -> None:
        bare = "0000000000000100"
        self.assertEqual(cadctl.parse_hwnd(bare), 0x40)
        self.assertEqual(cadctl.parse_hwnd("0x" + bare), 0x100)
        self.assertNotEqual(cadctl.parse_hwnd(bare), cadctl.parse_hwnd("0x" + bare))
        with self.assertRaises(ValueError):
            int(bare, 0)

    def test_strtoull_samples(self) -> None:
        samples = {
            "00000000000100a2": 0x40,
            "0x00000000000100a2": 0x100a2,
            "0x100a2": 0x100a2,
            "0000000000000100": 0x40,
            "0x100": 0x100,
            "100a2": 100,
            "0x": 0,
            "0": 0,
            "  0x40": 0x40,
            "000000000001009e": 0x40,
            "0X100A2gg": 0x100a2,
        }
        for text, value in samples.items():
            self.assertEqual(cadctl.parse_hwnd(text), value, text)

    def test_format_is_lowercase_0x(self) -> None:
        self.assertEqual(cadctl.format_hwnd(0x40), "0x40")
        self.assertEqual(cadctl.format_hwnd(0x100A2), "0x100a2")
        self.assertEqual(cadctl.format_hwnd(cadctl.parse_hwnd("0X100A2")), "0x100a2")
        formatted = cadctl.format_hwnd(0xABC)
        self.assertTrue(formatted.startswith("0x"))
        self.assertEqual(formatted, formatted.lower())
        self.assertNotIn("00000000000", formatted)

    def test_printed_hwnd_is_hex_not_octal(self) -> None:
        printed = "00000000000100a2"
        self.assertEqual(cadctl.parse_printed_hwnd(printed), 0x100a2)
        self.assertEqual(cadctl.parse_hwnd(printed), 0x40)
        self.assertNotEqual(
            cadctl.parse_printed_hwnd(printed), cadctl.parse_hwnd(printed),
        )
        self.assertEqual(
            cadctl.format_hwnd(cadctl.parse_printed_hwnd(printed)), "0x100a2",
        )

    def test_wtool_arg_rejects_bare_hwnd(self) -> None:
        with self.assertRaises(ValueError):
            cadctl.hwnd_for_wtool("00000000000100a2")
        self.assertEqual(cadctl.hwnd_for_wtool("0x00000000000100A2"), "0x100a2")
        self.assertEqual(cadctl.hwnd_for_wtool(0x40), "0x40")
        with self.assertRaises(ValueError):
            cadctl.hwnd_for_wtool("0x100a2gg")


class TestPaths(unittest.TestCase):
    def test_unix_wine_roundtrip(self) -> None:
        unix = "/home/user/a b.grs"
        wine = cadctl.unix_to_wine_path(unix)
        self.assertEqual(wine, "Z:\\home\\user\\a b.grs")
        self.assertEqual(cadctl.wine_to_unix_path(wine), unix)
        self.assertEqual(cadctl.wine_to_unix_path("z:/home/user/a b.grs"), unix)

    def test_relative_rejected(self) -> None:
        with self.assertRaises(ValueError):
            cadctl.unix_to_wine_path("home/user/a b.grs")


class TestVerify(unittest.TestCase):
    def test_plan_formats_hwnd_and_names_checks(self) -> None:
        plan = cadctl.verify_plan("0x100A2", 3, 4)
        self.assertEqual(plan[0], "under 3 4")
        self.assertIn("where", plan)
        self.assertIn("list", plan)
        self.assertIn("wtext 0x100a2", plan)
        click = cadctl.click_hwnd_plan(0x100A2, 3, 4)
        self.assertEqual(click["hwnd"], "0x100a2")
        self.assertEqual(click["click"], ["click", "3", "4", "1"])
        self.assertEqual(click["after"][-1], ["wtext", "0x100a2"])
        blob = repr(click)
        self.assertNotIn("wsettext", blob)
        wine = cadctl.click_wine_plan("0x40", 1, 2, 3)
        self.assertEqual(wine["hwnd"], "0x40")
        with self.assertRaises(ValueError):
            cadctl.click_hwnd_plan("00000000000100a2", 1, 2)

    def test_click_help_requires_hwnd_and_describes_verify(self) -> None:
        parser = cadctl.build_parser()
        err = io.StringIO()
        old = sys.stderr
        sys.stderr = err
        try:
            with self.assertRaises(SystemExit):
                parser.parse_args(["click-hwnd", "--x", "1", "--y", "2"])
            with self.assertRaises(SystemExit):
                parser.parse_args(["click-wine", "--x", "1", "--y", "2"])
        finally:
            sys.stderr = old
        ns = parser.parse_args(["click-hwnd", "--hwnd", "0x10", "--x", "1", "--y", "2"])
        self.assertEqual(ns.hwnd, "0x10")

    def test_click_help_text(self) -> None:
        parser = cadctl.build_parser()
        buf = io.StringIO()
        old = sys.stdout
        sys.stdout = buf
        try:
            with self.assertRaises(SystemExit) as caught:
                parser.parse_args(["click-hwnd", "--help"])
        finally:
            sys.stdout = old
        self.assertEqual(caught.exception.code, 0)
        text = buf.getvalue()
        self.assertIn("under", text)
        self.assertIn("where", text)
        self.assertTrue("list" in text or "wtext" in text)
        self.assertIn("0x", text)


class TestImport(unittest.TestCase):
    def test_source_has_no_session_offset_literal(self) -> None:
        src = Path(cadctl.__file__).read_text(encoding="utf-8")
        self.assertNotIn("2560", src)
        self.assertNotIn("wsettext(", src)

    def test_import_without_display(self) -> None:
        env = os.environ.copy()
        env.pop("DISPLAY", None)
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        env["PYTHONPATH"] = str(ROOT / "tools")
        proc = subprocess.run(
            [
                sys.executable, "-c",
                "import cadctl; print(cadctl.fits((0, 0, 1, 1), (0, 0, 2, 2)))",
            ],
            env=env, capture_output=True, text=True, check=False,
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("True", proc.stdout)


if __name__ == "__main__":
    unittest.main()
