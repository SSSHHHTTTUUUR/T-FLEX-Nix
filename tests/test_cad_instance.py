import os
import signal
import sys
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest
from unittest.mock import Mock, patch

CHECK = Path(__file__).resolve().parents[1] / "scripts" / "cad-instance.py"


class InstanceTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.exe = Path(directory.name) / "TFlexCad.exe"
        self.exe.touch()
        env = patch.dict(os.environ, WINEPREFIX=directory.name, TFLEX_GUI_ERRORS="1")
        env.start()
        self.addCleanup(env.stop)
        # Не запускать переименованный coreutils: в Nix это один бинарник,
        # и при argv[0] = TFlexCad.exe он сразу завершается.
        self.process = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"])
        self.addCleanup(self.process.wait)
        self.addCleanup(self.process.terminate)
        self.proc = Path(directory.name) / "proc"
        self.proc.mkdir()
        (self.proc / "comm").write_text("TFlexCad.exe\n")
        (self.proc / "environ").write_bytes(b"WINEPREFIX=" + os.fsencode(directory.name) + b"\0")
        (self.proc / "maps").write_bytes(
            b"00400000-00401000 r-xp 00000000 00:00 0 " + os.fsencode(self.exe) + b"\n"
        )
        module = runpy.run_path(str(CHECK))
        self.check = module["check"]
        # runpy возвращает копию глобалов: подмена в ней check() не видит.
        self.check.__globals__["process_dir"] = lambda _pid: self.proc

    def test_prefix_and_executable(self):
        self.assertEqual(self.check(self.process.pid, self.exe.with_name("other.exe")), 0)
        with patch.dict(os.environ, WINEPREFIX="/other"):
            self.assertEqual(self.check(self.process.pid, self.exe), 0)
        self.assertIsNone(self.process.poll())

    def test_cancel_or_window_appears(self):
        for response, windows in [(1, [True]), (0, [True, False])]:
            with patch.dict(self.check.__globals__, no_window=lambda _: windows.pop(0)), \
                    patch("subprocess.run") as dialog:
                dialog.return_value.returncode = response
                self.assertEqual(self.check(self.process.pid, self.exe), 1)
                self.assertIsNone(self.process.poll())

    def test_exit_watch(self):
        finish = self.check.__globals__["finish_closed"]
        for destroyed, solving, absent, expected in (
                ([False], [False], [True], False),
                ([True], [True], [True], False),
                ([True], [False], [False], False),
                ([True, True], [False, True], [True], False),
                ([True, True], [False, False], [True, False], False),
                ([True, True], [False, False], [True, True], True)):
            with patch.dict(finish.__globals__, destroyed=Mock(side_effect=destroyed),
                            solving=Mock(side_effect=solving), no_window=Mock(side_effect=absent)), \
                    patch("select.select", return_value=([], [], [])), \
                    patch("signal.pidfd_send_signal") as send:
                finish(42, self.proc, self.exe, b"0xabc")
                if expected:
                    send.assert_called_once_with(42, signal.SIGTERM)
                else:
                    send.assert_not_called()

    def test_normal_exit(self):
        finish = self.check.__globals__["finish_closed"]
        with patch("select.select", return_value=([42], [], [])), \
                patch("signal.pidfd_send_signal") as send:
            finish(42, Path("/proc") / str(self.process.pid), self.exe, b"0xabc")
            send.assert_not_called()

    def test_confirm(self):
        with patch.dict(self.check.__globals__, no_window=lambda _: True), \
                patch("subprocess.run") as dialog:
            dialog.return_value.returncode = 0
            self.assertEqual(self.check(self.process.pid, self.exe), 0)
            self.assertEqual(self.process.wait(timeout=2), -15)


if __name__ == "__main__":
    unittest.main()
