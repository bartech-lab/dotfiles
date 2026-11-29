#!/usr/bin/env python3
"""finder-sort-folders.py switches saved "None" and "Snap to Grid" icon views to Sort By: Kind."""
import os
import plistlib
import subprocess
import sys
import tempfile
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "finder-sort-folders.py")


def record(name, arrange):
    blob = plistlib.dumps({"arrangeBy": arrange, "iconSize": 64.0, "gridSpacing": 54.0,
                           "labelOnBottom": True}, fmt=plistlib.FMT_BINARY)
    encoded = name.encode("utf-16-be")
    return (len(name).to_bytes(4, "big") + encoded + b"icvpblob"
            + len(blob).to_bytes(4, "big") + blob)


def views(data):
    out = {}
    at = 0
    while (at := data.find(b"icvpblob", at)) != -1:
        size = int.from_bytes(data[at + 8:at + 12], "big")
        out[at] = plistlib.loads(data[at + 12:at + 12 + size])
        at += 8
    return list(out.values())


class FinderSortFolders(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = self.tmp.name

    def tearDown(self):
        self.tmp.cleanup()

    def store(self, folder, *records):
        path = os.path.join(self.root, folder, ".DS_Store")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as f:
            f.write(b"\0\0\0\1Bud1" + b"".join(records))
        return path

    def run_script(self, *args):
        result = subprocess.run([sys.executable, SCRIPT, *args, self.root],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout

    def test_unsorted_views_become_kind_and_keep_other_settings(self):
        for before, after in (("none", "kind"), ("grid", "kind"), ("kind", "kind"), ("name", "name")):
            with self.subTest(before=before):
                path = self.store("", record("Documents", before))
                self.run_script()
                [view] = views(open(path, "rb").read())
                self.assertEqual(view, {"arrangeBy": after, "iconSize": 64.0,
                                        "gridSpacing": 54.0, "labelOnBottom": True})

    def test_only_the_unsorted_record_in_a_shared_file_changes(self):
        path = self.store("", record("Downloads", "none"), record("Projects", "name"))
        out = self.run_script()
        self.assertEqual([v["arrangeBy"] for v in views(open(path, "rb").read())], ["kind", "name"])
        self.assertIn(os.path.join(self.root, "Downloads"), out)
        self.assertNotIn("Projects", out)

    def test_dry_run_writes_nothing(self):
        path = self.store("", record("Downloads", "grid"))
        before = open(path, "rb").read()
        self.assertIn("would sort", self.run_script("--dry-run"))
        self.assertEqual(open(path, "rb").read(), before)

    def test_library_is_left_alone(self):
        path = self.store("Library/Containers", record("App", "none"))
        self.run_script()
        self.assertEqual(views(open(path, "rb").read())[0]["arrangeBy"], "none")

    def test_a_damaged_record_is_skipped(self):
        damaged = record("Old", "none")[:-6]
        path = self.store("", damaged, record("New", "none"))
        self.run_script()
        data = open(path, "rb").read()
        self.assertTrue(data.startswith(b"\0\0\0\1Bud1" + damaged))
        self.assertIn(b"\x54kind", data[len(damaged):])


if __name__ == "__main__":
    unittest.main()
