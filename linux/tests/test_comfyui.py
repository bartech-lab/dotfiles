"""Behavior tests for the comfyui launcher with fake gaming and systemd-run. Run: python3 -m unittest linux/tests/test_comfyui.py"""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "bin" / "comfyui"
FAKE_GAMING = """#!/bin/bash
echo "gaming $1 $2 $3" >> "$CALLS"
[ "$1 $2" = "run --" ] || exit 64
shift 2
"$@"
"""
FAKE_SYSTEMD_RUN = """#!/bin/bash
echo "systemd-run $*" >> "$CALLS"
exit "${RUN_EXIT:-0}"
"""


class ComfyuiLauncherTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        root = Path(self.tmp.name)
        (root / "home" / "Projects" / "faceswap" / "ComfyUI").mkdir(parents=True)
        self.bin = root / "bin"
        self.bin.mkdir()
        for name, body in (("gaming", FAKE_GAMING), ("systemd-run", FAKE_SYSTEMD_RUN)):
            path = self.bin / name
            path.write_text(body)
            path.chmod(0o755)
        self.calls = root / "calls"
        self.env = {"HOME": str(root / "home"), "PATH": f"{self.bin}:/usr/bin:/bin",
                    "CALLS": str(self.calls)}

    def run_launcher(self, run_exit=0):
        env = dict(self.env, RUN_EXIT=str(run_exit))
        result = subprocess.run(["bash", str(SCRIPT)], env=env, capture_output=True, text=True, timeout=30)
        calls = self.calls.read_text().splitlines() if self.calls.exists() else []
        return result, calls

    def test_comfyui_runs_inside_gaming_run_so_game_mode_ends_with_it(self):
        result, calls = self.run_launcher()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([c.split(" --user")[0] for c in calls], ["gaming run -- systemd-run", "systemd-run"])
        self.assertIn(".venv/bin/python main.py --disable-pinned-memory --vram-headroom 1", calls[1])

    def test_a_failed_run_keeps_its_exit_code(self):
        result, _ = self.run_launcher(run_exit=137)
        self.assertEqual(result.returncode, 137)

    def test_a_run_stopped_with_ctrl_c_counts_as_a_clean_exit(self):
        result, _ = self.run_launcher(run_exit=130)
        self.assertEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
