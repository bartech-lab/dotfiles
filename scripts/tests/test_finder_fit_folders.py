#!/usr/bin/env python3
"""finder-fit-folders.py fixes saved Finder views that make a window scroll sideways."""
import os
import plistlib
import subprocess
import sys
import tempfile
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "finder-fit-folders.py")


def record(name, arrange, code=b"icvp"):
    view = arrange if isinstance(arrange, dict) else {
        "arrangeBy": arrange, "iconSize": 64.0, "gridSpacing": 54.0, "labelOnBottom": True}
    blob = plistlib.dumps(view, fmt=plistlib.FMT_BINARY)
    encoded = name.encode("utf-16-be")
    return (len(name).to_bytes(4, "big") + encoded + code + b"blob"
            + len(blob).to_bytes(4, "big") + blob)


def list_view(**widths):
    # Finder's list form: one dict per column, hidden ones included.
    return {"columns": [{"identifier": ident, "width": width, "visible": ident != "dateCreated"}
                        for ident, width in widths.items()], "textSize": 13.0}


def views(data, code=b"icvp"):
    out = []
    at = 0
    while (at := data.find(code + b"blob", at)) != -1:
        size = int.from_bytes(data[at + 8:at + 12], "big")
        out.append(plistlib.loads(data[at + 12:at + 12 + size]))
        at += 8
    return out


def widths(view):
    cols = view["columns"]
    if isinstance(cols, dict):
        return {k: v["width"] for k, v in cols.items()}
    return {c["identifier"]: c["width"] for c in cols}


class FinderFitFolders(unittest.TestCase):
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
        self.assertIn("would fix", self.run_script("--dry-run"))
        self.assertEqual(open(path, "rb").read(), before)

    def test_library_and_app_bundles_are_left_alone(self):
        for folder in ("Library/Containers", "Apps/Tool.app/Contents"):
            with self.subTest(folder=folder):
                path = self.store(folder, record("App", "none"))
                self.run_script()
                self.assertEqual(views(open(path, "rb").read())[0]["arrangeBy"], "none")

    def test_list_columns_at_finder_widths_are_narrowed(self):
        old = list_view(name=300, dateModified=181, dateCreated=181, size=97, kind=115, comments=300)
        path = self.store("", record("Downloads", old, b"lsvC"))
        self.assertIn("list columns narrowed", self.run_script())
        [view] = views(open(path, "rb").read(), b"lsvC")
        self.assertEqual(widths(view), {"name": 300, "dateModified": 120, "dateCreated": 120,
                                        "size": 65, "kind": 95, "comments": 300})
        self.assertEqual(view["textSize"], 13.0)

    def test_list_columns_in_the_older_keyed_form_are_narrowed(self):
        old = {"columns": {"size": {"width": 97, "visible": True},
                           "kind": {"width": 115, "visible": True}}}
        path = self.store("", record("Downloads", old, b"lsvp"))
        self.run_script()
        self.assertEqual(widths(views(open(path, "rb").read(), b"lsvp")[0]), {"size": 65, "kind": 95})

    def test_widths_set_by_hand_stay(self):
        mine = list_view(name=300, dateModified=150, size=97, kind=140)
        path = self.store("", record("Projects", mine, b"lsvC"))
        self.run_script()
        self.assertEqual(widths(views(open(path, "rb").read(), b"lsvC")[0]),
                         {"name": 300, "dateModified": 150, "size": 65, "kind": 140})

    def test_a_hidden_column_sharing_a_width_blocks_the_patch(self):
        # Equal integers share one plist object; changing it would also move this column.
        odd = list_view(name=300, size=97, label=97)
        path = self.store("", record("Odd", odd, b"lsvC"))
        before = open(path, "rb").read()
        self.run_script()
        self.assertEqual(open(path, "rb").read(), before)

    def test_a_damaged_record_is_skipped(self):
        damaged = record("Old", "none")[:-6]
        path = self.store("", damaged, record("New", "none"))
        self.run_script()
        data = open(path, "rb").read()
        self.assertTrue(data.startswith(b"\0\0\0\1Bud1" + damaged))
        self.assertIn(b"\x54kind", data[len(damaged):])


if __name__ == "__main__":
    unittest.main()
