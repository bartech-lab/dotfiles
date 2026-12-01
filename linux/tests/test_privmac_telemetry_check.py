"""Behavior tests for privmac-telemetry-check with a fake ssh that runs the remote block locally against a fake `log`.
Run: python3 -m unittest linux/tests/test_privmac_telemetry_check.py"""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "bin" / "privmac-telemetry-check"
# ssh "<opts> mac <script>": run the script text locally, with /usr/bin/log pointed at the fake.
FAKE_SSH = """#!/bin/bash
script="${@: -1}"
exec bash -c "${script//\\/usr\\/bin\\/log/$FAKE_LOG}"
"""
FAKE_LOG = """#!/bin/bash
[ "$FAKE_LOG_MODE" = fail ] && exit 1
[ -n "$FAKE_LOG_LINES" ] && printf '%s\\n' "$FAKE_LOG_LINES"
exit 0
"""
FAKE_DEFAULTS = "#!/bin/bash\necho 0\n"
RECORD = "#!/bin/bash\necho \"$(basename \"$0\") $*\" >> \"$FAKE_CALLS\"\n"
CLEAN_LINES = "2026-12-01 14:20:01 SubmitDiagInfo optIn: OUT\n2026-12-01 14:20:02 SubmitDiagInfo after 0 job(s)"


class PrivmacTelemetryCheck(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        base = Path(tmp.name)
        (base / "bin").mkdir()
        (base / ".local" / "bin").mkdir(parents=True)
        for path, body in {
            base / "bin" / "ssh": FAKE_SSH,
            base / "bin" / "defaults": FAKE_DEFAULTS,
            base / "fakelog": FAKE_LOG,
            base / ".local" / "bin" / "job-status": RECORD,
            base / "ops": RECORD,
        }.items():
            path.write_text(body)
            path.chmod(0o755)
        self.calls = base / "calls.txt"
        self.env = {**os.environ, "HOME": str(base), "PATH": f"{base / 'bin'}:{os.environ['PATH']}",
                    "OPS": str(base / "ops"), "FAKE_LOG": str(base / "fakelog"), "FAKE_CALLS": str(self.calls)}

    def run_check(self, mode="ok", lines=""):
        env = {**self.env, "FAKE_LOG_MODE": mode, "FAKE_LOG_LINES": lines}
        r = subprocess.run(["bash", str(SCRIPT)], env=env, capture_output=True, text=True, timeout=60)
        calls = self.calls.read_text() if self.calls.exists() else ""
        return r, calls

    def test_log_read_failure_is_reported_as_failure(self):
        r, calls = self.run_check(mode="fail")
        self.assertEqual(r.returncode, 1, r.stderr)
        self.assertIn("job-status fail privmac-telemetry-check", calls)
        self.assertNotIn("job-status ok", calls)

    def test_no_daily_run_in_window_is_ok(self):
        r, calls = self.run_check()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("job-status ok privmac-telemetry-check", calls)
        self.assertNotIn("fail", calls)

    def test_clean_daily_run_is_ok(self):
        r, calls = self.run_check(lines=CLEAN_LINES)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("job-status ok privmac-telemetry-check", calls)

    def test_reports_sent_is_failure(self):
        r, calls = self.run_check(lines="2026-12-01 14:20:01 SubmitDiagInfo optIn: IN\n2026-12-01 14:20:02 SubmitDiagInfo after 2 job(s)")
        self.assertEqual(r.returncode, 1)
        self.assertIn("SENT REPORTS", calls)


if __name__ == "__main__":
    unittest.main()
