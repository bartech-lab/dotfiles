#!/usr/bin/env python3
"""notification-center-off sets only the Notification Center bit and writes nothing when all apps have it."""
import os
import plistlib
import subprocess
import sys
import tempfile
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "bin", "notification-center-off")


class NotificationCenterOff(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = os.path.join(tmp.name, "usernoted.plist")

    def write(self, apps):
        with open(self.path, "wb") as f:
            plistlib.dump({"version": 1, "apps": apps}, f, fmt=plistlib.FMT_BINARY)

    def flags(self):
        with open(self.path, "rb") as f:
            return {a["bundle-id"]: a["flags"] for a in plistlib.load(f)["apps"]}

    def run_script(self, *extra):
        return subprocess.run([sys.executable, SCRIPT, "--file", self.path, *extra], capture_output=True, text=True)

    def test_sets_bit_zero_and_keeps_every_other_bit(self):
        # Real values from macOS 26: Calendar shown, Slack already hidden.
        self.write([{"bundle-id": "com.apple.iCal", "flags": 1384644882},
                    {"bundle-id": "com.tinyspeck.slackmacgap", "flags": 310652939}])
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.flags(), {"com.apple.iCal": 1384644883, "com.tinyspeck.slackmacgap": 310652939})
        self.assertIn("com.apple.iCal", result.stdout)
        self.assertNotIn("slackmacgap", result.stdout)

    def test_nothing_to_do_leaves_the_file_untouched(self):
        self.write([{"bundle-id": "com.apple.mail", "flags": 310378507}])
        before = os.stat(self.path).st_mtime_ns
        result = self.run_script()
        self.assertEqual((result.returncode, result.stdout), (0, ""))
        self.assertEqual(os.stat(self.path).st_mtime_ns, before)

    def test_check_reports_without_writing(self):
        self.write([{"bundle-id": "com.apple.tips", "flags": 294125840}])
        result = self.run_script("--check")
        self.assertEqual(result.returncode, 1)
        self.assertIn("com.apple.tips", result.stdout)
        self.assertEqual(self.flags(), {"com.apple.tips": 294125840})


if __name__ == "__main__":
    unittest.main()
