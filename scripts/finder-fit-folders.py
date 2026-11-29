#!/usr/bin/env python3
"""Make saved Finder folder views fit the window, without a sideways scroll bar.

    finder-fit-folders.py [--dry-run] [ROOT]

macos-defaults sets the default icon view to "Sort By: Kind" and narrows the
default list columns. A folder that was already opened keeps its own view in
its parent's .DS_Store, and that saved view wins over the default:

- icon view arranged by "None" or "Snap to Grid": icons keep fixed positions
  and the window scrolls sideways instead of starting a new row.
- list view with Finder's original column widths (dates 181, size 97,
  kind 115): the columns are wider than a narrow window.

This walks ROOT (default: the home folder, without Library, .Trash and app
bundles) and
switches those saved icon views to "kind" and those columns to the new widths.
Widths someone set by hand are left alone. The new values take the same number
of bytes, so each record is patched in place; every patched record is parsed
again and must equal the old one with only those values changed.

Finder caches these files: quit Finder first, or restart it afterwards.
"""
import copy
import os
import plistlib
import re
import sys

UNSORTED = ("none", "grid")
# Finder's original width -> the macos-defaults width, per list column.
WIDTHS = {
    "dateModified": (181, 120), "dateCreated": (181, 120), "dateAdded": (181, 120),
    "size": (97, 65), "kind": (115, 95),
}
SKIP_DIRS = {"Library", ".Trash", ".git", "node_modules"}
# Packages: a changed file inside an app can break its code signature.
SKIP_SUFFIXES = (".app", ".bundle", ".framework", ".plugin", ".photoslibrary")
# A record: name length, UTF-16 name, code, "blob", blob length, binary plist.
RECORD = re.compile(rb"(icvp|lsvp|lsvP|lsvC)blob")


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


def columns(view):
    cols = view.get("columns")
    if isinstance(cols, list):
        return [(c.get("identifier"), c) for c in cols if isinstance(c, dict)]
    if isinstance(cols, dict):
        return [(k, c) for k, c in cols.items() if isinstance(c, dict)]
    return []


def icon_edits(view):
    """Byte replacements for an icon view, and the view they should produce."""
    value = view.get("arrangeBy")
    if value not in UNSORTED:
        return [], view
    # A 4-character ASCII string in a binary plist: the byte 0x54, then the text.
    return [(b"\x54" + value.encode(), b"\x54kind")], dict(view, arrangeBy="kind")


def list_edits(view):
    expected = copy.deepcopy(view)
    swaps = {}
    for ident, col in columns(expected):
        old, new = WIDTHS.get(ident, (None, None))
        if col.get("width") == old:
            col["width"] = new
            swaps[old] = new
    # A one-byte integer in a binary plist: the byte 0x10, then the value. Equal
    # integers share one object, so if another value also uses it, the patched
    # record differs from `expected` and patch() leaves it alone.
    return [(bytes([0x10, old]), bytes([0x10, new])) for old, new in swaps.items()], expected


def patch(data):
    """Return the patched bytes and a line per folder view that changed."""
    out = bytearray(data)
    changed = []
    for match in RECORD.finditer(data):
        size_at = match.end()
        size = int.from_bytes(data[size_at:size_at + 4], "big")
        blob_at = size_at + 4
        blob = data[blob_at:blob_at + size]
        try:
            view = plistlib.loads(blob)
        except Exception:
            continue  # a freed block that still holds an old copy
        if not isinstance(view, dict):
            continue
        icon = match.group(1) == b"icvp"
        edits, expected = icon_edits(view) if icon else list_edits(view)
        if not edits:
            continue
        new_blob = blob
        for old, new in edits:
            if new_blob.count(old) != 1:
                break
            new_blob = new_blob.replace(old, new)
        else:
            try:
                ok = plistlib.loads(new_blob) == expected
            except Exception:
                ok = False
            if ok:
                out[blob_at:blob_at + size] = new_blob
                changed.append((record_name(data, match.start()) or "?",
                                "icons sorted by kind" if icon else "list columns narrowed"))
    return bytes(out), changed


def main(argv):
    dry_run = "--dry-run" in argv
    args = [a for a in argv if a != "--dry-run"]
    root = os.path.expanduser(args[0] if args else "~")
    total = 0
    for folder, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS and not d.endswith(SKIP_SUFFIXES)]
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
        for name, what in changed:
            print(f"{'would fix' if dry_run else 'fixed'}: {os.path.join(folder, name)}: {what}")
        total += len(changed)
        if dry_run:
            continue
        tmp = path + ".fit-tmp"
        with open(tmp, "wb") as f:
            f.write(patched)
        os.chmod(tmp, os.stat(path).st_mode & 0o7777)
        os.replace(tmp, path)
    print(f"{total} saved folder view(s) {'to fix' if dry_run else 'fixed'}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
