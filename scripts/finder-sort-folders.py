#!/usr/bin/env python3
"""Make every saved Finder icon view sort by kind, so icons reflow to the window width.

    finder-sort-folders.py [--dry-run] [ROOT]

macos-defaults sets the default icon view to "Sort By: Kind". A folder that was
already opened keeps its own view in its parent's .DS_Store, and a saved
"None" or "Snap to Grid" there wins over the default: the icons keep fixed
positions and the window gets a horizontal scroll bar instead of new rows.

This walks ROOT (default: the home folder, without Library and .Trash) and
switches each saved icon view arranged by "none" or "grid" to "kind". The three
values are the same length, so the record is patched in place and every other
saved setting (view style, window size, icon size) stays.

Finder caches these files: quit Finder first, or restart it afterwards.
"""
import os
import plistlib
import re
import sys

UNSORTED = (b"none", b"grid")
SKIP_DIRS = {"Library", ".Trash", ".git", "node_modules"}
# A record: name length, UTF-16 name, "icvp", "blob", blob length, binary plist.
ICVP = re.compile(rb"icvpblob")


def record_name(data, start):
    for length in range(1, 256):
        begin = start - 2 * length - 4
        if begin < 0:
            return None
        if int.from_bytes(data[begin:begin + 4], "big") == length:
            try:
                return data[begin + 4:start].decode("utf-16-be")
            except UnicodeDecodeError:
                continue
    return None


def patch(data):
    """Return the patched bytes and the names of the folders that changed."""
    out = bytearray(data)
    changed = []
    for match in ICVP.finditer(data):
        size_at = match.end()
        size = int.from_bytes(data[size_at:size_at + 4], "big")
        blob_at = size_at + 4
        blob = data[blob_at:blob_at + size]
        try:
            view = plistlib.loads(blob)
        except Exception:
            continue  # a freed block that still holds an old copy
        value = view.get("arrangeBy", "").encode()
        if value not in UNSORTED:
            continue
        # In a binary plist a 4-character ASCII string is the byte 0x54 then the text.
        old = b"\x54" + value
        if blob.count(old) != 1:
            continue
        new_blob = blob.replace(old, b"\x54kind")
        expected = dict(view, arrangeBy="kind")
        if plistlib.loads(new_blob) != expected:
            continue
        out[blob_at:blob_at + size] = new_blob
        changed.append(record_name(data, match.start()) or "?")
    return bytes(out), changed


def main(argv):
    dry_run = "--dry-run" in argv
    args = [a for a in argv if a != "--dry-run"]
    root = os.path.expanduser(args[0] if args else "~")
    total = 0
    for folder, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
        if ".DS_Store" not in files:
            continue
        path = os.path.join(folder, ".DS_Store")
        try:
            with open(path, "rb") as f:
                data = f.read()
        except OSError:
            continue
        patched, changed = patch(data)
        if not changed:
            continue
        for name in changed:
            print(f"{'would sort' if dry_run else 'sorted'}: {os.path.join(folder, name)}")
        total += len(changed)
        if dry_run:
            continue
        tmp = path + ".sort-tmp"
        with open(tmp, "wb") as f:
            f.write(patched)
        os.chmod(tmp, os.stat(path).st_mode & 0o7777)
        os.replace(tmp, path)
    print(f"{total} folder view(s) {'to switch' if dry_run else 'switched'} to Sort By: Kind")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
