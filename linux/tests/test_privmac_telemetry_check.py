"""Behavior tests for privmac-telemetry-check with a fake ssh that runs the remote block locally against a fake `log`.
Run: python3 -m unittest linux/tests/test_privmac_telemetry_check.py"""

import os
import platform
from pathlib import Path
import subprocess
import tempfile
import time
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "bin" / "privmac-telemetry-check"
# ssh "<opts> mac <script>": run the script text locally, with /usr/bin/log pointed at the fake.
FAKE_SSH = """#!/bin/bash
echo x >> "$FAKE_SSH_TRIES"
if [ "$(wc -l < "$FAKE_SSH_TRIES")" -le "${FAKE_SSH_DOWN:-0}" ]; then
  echo "ssh: connect to host mac port 22: Network is unreachable" >&2; exit 255
fi
if [ "$(wc -l < "$FAKE_SSH_TRIES")" -gt "${FAKE_SSH_UP_FOR:-99}" ]; then exit 255; fi
if [ "$(wc -l < "$FAKE_SSH_TRIES")" = "${FAKE_SSH_DOWN_AT:-0}" ]; then exit 255; fi
script="${@: -1}"
exec bash -c "${script//\\/usr\\/bin\\/log/$FAKE_LOG}"
"""
FAKE_LOG = """#!/bin/bash
echo "$*" >> "$FAKE_LOG_ARGS"
[ "$FAKE_LOG_MODE" = fail ] && exit 1
[ -n "$FAKE_LOG_LINES" ] && printf '%s\\n' "$FAKE_LOG_LINES"
exit 0
"""
# Each read of the ad identifier prints the next value of FAKE_ADIDS.
FAKE_DEFAULTS = """#!/bin/bash
echo x >> "$FAKE_ADID_READS"
set -- $FAKE_ADIDS
shift $(( $(wc -l < "$FAKE_ADID_READS") - 1 ))
echo "$1"
"""
RECORD = "#!/bin/bash\necho \"$(basename \"$0\") $*\" >> \"$FAKE_CALLS\"\n"
CLEAN_LINES = "2026-12-01 14:20:01 SubmitDiagInfo optIn: OUT\n2026-12-01 14:20:02 SubmitDiagInfo after 0 job(s)"


@unittest.skipUnless(platform.system() == "Linux", "privmac-telemetry-check runs only on archpc (GNU date)")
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
                    "OPS": str(base / "ops"), "FAKE_LOG": str(base / "fakelog"), "FAKE_CALLS": str(self.calls),
                    "FAKE_SSH_TRIES": str(base / "ssh-tries.txt"), "PRIVMAC_SSH_RETRY_DELAY": "0",
                    "PRIVMAC_ADID_RECHECK_DELAY": "0", "FAKE_ADID_READS": str(base / "adid-reads.txt"),
                    "FAKE_LOG_ARGS": str(base / "log-args.txt")}
        self.tries = base / "ssh-tries.txt"
        self.log_args = base / "log-args.txt"
        self.record = base / ".local" / "state" / "jobs" / "privmac-telemetry-check.status"

    def write_record(self, attempt_hours_ago, success_hours_ago):
        now = int(time.time())
        self.record.parent.mkdir(parents=True, exist_ok=True)
        self.record.write_text(f"last_attempt={now - attempt_hours_ago * 3600}\n"
                               f"last_success={now - int(success_hours_ago * 3600)}\nmax_age_hours=50\n")

    def window(self):
        return self.log_args.read_text().split("--last ")[1].split()[0]

    # adid_limit=0: one more look at the ad identifier, then the result counts.
    def run_check(self, mode="ok", lines="", ssh_down=0, adids="0", ssh_up_for=99, ssh_down_at=0, adid_limit=0):
        env = {**self.env, "FAKE_LOG_MODE": mode, "FAKE_LOG_LINES": lines, "FAKE_SSH_DOWN": str(ssh_down),
               "FAKE_ADIDS": adids, "FAKE_SSH_UP_FOR": str(ssh_up_for),
               "FAKE_SSH_DOWN_AT": str(ssh_down_at), "PRIVMAC_ADID_OFF_LIMIT": str(adid_limit)}
        r = subprocess.run(["bash", str(SCRIPT)], env=env, capture_output=True, text=True, timeout=60)
        calls = self.calls.read_text() if self.calls.exists() else ""
        return r, calls

    def test_log_read_failure_is_reported_as_failure(self):
        r, calls = self.run_check(mode="fail")
        self.assertEqual(r.returncode, 1, r.stderr)
        self.assertIn("job-status fail privmac-telemetry-check", calls)
        self.assertNotIn("job-status ok", calls)

    def test_network_still_down_after_boot_is_retried(self):
        r, calls = self.run_check(lines=CLEAN_LINES, ssh_down=3)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("job-status ok privmac-telemetry-check", calls)
        self.assertEqual(len(self.tries.read_text().splitlines()), 4)

    def test_privmac_unreachable_skips_quietly_after_bounded_retries(self):
        # privmac asleep: no alert and no record, so the 50 h max age of the last success alerts instead.
        r, calls = self.run_check(ssh_down=99)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(calls, "")
        self.assertEqual(len(self.tries.read_text().splitlines()), 8)

    def test_success_allows_two_missed_daily_runs(self):
        _, calls = self.run_check(lines=CLEAN_LINES)
        self.assertIn("job-status ok privmac-telemetry-check --max-age 50", calls)

    def test_log_read_failure_is_not_retried(self):
        self.run_check(mode="fail")
        self.assertEqual(len(self.tries.read_text().splitlines()), 1)

    def test_no_daily_run_in_window_is_ok(self):
        r, calls = self.run_check()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("job-status ok privmac-telemetry-check", calls)
        self.assertNotIn("fail", calls)

    def test_reports_sent_is_failure(self):
        r, calls = self.run_check(lines="2026-12-01 14:20:01 SubmitDiagInfo optIn: IN\n2026-12-01 14:20:02 SubmitDiagInfo after 2 job(s)")
        self.assertEqual(r.returncode, 1)
        self.assertIn("SENT REPORTS", calls)

    def test_ad_identifier_turned_off_again_by_privmac_is_ok(self):
        r, calls = self.run_check(lines=CLEAN_LINES, adids="1 0")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(calls, "job-status ok privmac-telemetry-check --max-age 50\n")

    def test_ad_identifier_turned_off_late_is_ok_despite_a_lost_connection(self):
        # The third look gets no connection, the fourth reads 0.
        r, calls = self.run_check(lines=CLEAN_LINES, adids="1 1 0", ssh_down_at=3, adid_limit=45)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(calls, "job-status ok privmac-telemetry-check --max-age 50\n")
        self.assertEqual(len(self.tries.read_text().splitlines()), 4)

    def test_ad_identifier_that_stays_on_is_failure(self):
        r, calls = self.run_check(lines=CLEAN_LINES, adids="1 1")
        self.assertEqual(r.returncode, 1)
        self.assertIn("ops notify privmac telemetry check failed ad identifier SWITCHED BACK ON (1)", calls)

    def test_privmac_gone_before_the_second_look_leaves_the_day_open(self):
        # No record, so the next hourly run checks again.
        r, calls = self.run_check(lines=CLEAN_LINES, adids="1 1", ssh_up_for=1)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(calls, "")

    def test_without_a_record_reads_one_day(self):
        self.run_check(lines=CLEAN_LINES)
        self.assertEqual(self.window(), "25h")

    def test_reads_back_to_the_last_success_so_skipped_days_are_checked(self):
        # 71.5 h, not 72: a whole hour flips to 74h when a second passes between the record and the check
        self.write_record(attempt_hours_ago=72, success_hours_ago=71.5)
        self.run_check(lines=CLEAN_LINES)
        self.assertEqual(self.window(), "73h")

    def test_read_back_is_capped_at_a_week(self):
        self.write_record(attempt_hours_ago=720, success_hours_ago=720)
        self.run_check(lines=CLEAN_LINES)
        self.assertEqual(self.window(), "168h")

    def test_a_check_done_earlier_today_is_not_repeated(self):
        # Hourly retries until 23:30: once a run reached privmac, later runs that day must not re-alert.
        self.write_record(attempt_hours_ago=0, success_hours_ago=30)
        r, calls = self.run_check(lines=CLEAN_LINES)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(calls, "")
        self.assertFalse(self.tries.exists())

    def test_an_upload_on_a_skipped_day_is_caught_behind_a_clean_day(self):
        lines = ("2026-12-01 14:20:01 SubmitDiagInfo optIn: IN\n2026-12-01 14:20:02 SubmitDiagInfo after 2 job(s)\n"
                 + CLEAN_LINES.replace("2026-12-01", "2026-12-02"))
        r, calls = self.run_check(lines=lines)
        self.assertEqual(r.returncode, 1)
        self.assertIn("SENT REPORTS", calls)
        self.assertIn("2026-12-01", calls)


if __name__ == "__main__":
    unittest.main()
