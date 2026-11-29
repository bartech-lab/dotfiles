"""fix_meta.py OUT SRC: copy the source's Apple metadata boxes into OUT, byte for byte.

  - moov/meta            recording date, make, model, software (ffmpeg puts its copy in
                         moov/udta/meta, where Apple does not read it, and garbles typed values)
  - video trak/meta      lens model, focal length, aperture (ffmpeg drops it)
OUT must be written without faststart: moov is the last box, after mdat, so it can grow
without moving any sample offsets. ffmpeg's moov/udta/meta is removed.
fix_meta.py --has SRC: exit 0 if SRC has a moov/meta box, 3 if not.
fix_meta.py --check OUT SRC: exit 0 if OUT carries both boxes byte-identical to SRC.
fix_meta.py --x265 SRC: exit 0 if SRC's moov carries x265's encoder signature (converted before), 3 if not.
Exit 0 = fixed; anything else = failure."""
import os
import struct
import sys


def kids(buf, o, e):
    out = []
    while o + 8 <= e:
        sz, t = struct.unpack('>I4s', buf[o:o + 8])
        if sz < 8 or o + sz > e:
            sys.exit(f"bad box at {o}")
        out.append((o, sz, t))
        o += sz
    if o != e:
        sys.exit("box tree does not add up")
    return out


def box(t, body):
    return struct.pack('>I4s', 8 + len(body), t) + body


def top_boxes(path):
    size = os.path.getsize(path)
    out = []
    with open(path, 'rb') as f:
        o = 0
        while o + 8 <= size:
            f.seek(o)
            sz, t = struct.unpack('>I4s', f.read(8))
            if sz == 1:
                sz = struct.unpack('>Q', f.read(8))[0]
            elif sz == 0:
                sz = size - o
            if sz < 8:
                sys.exit(f"bad top-level box in {path}")
            out.append((o, sz, t))
            o += sz
    return out


def read_moov(path):
    m = [b for b in top_boxes(path) if b[2] == b'moov']
    if len(m) != 1:
        sys.exit(f"no single moov in {path}")
    with open(path, 'rb') as f:
        f.seek(m[0][0])
        return m[0][0], f.read(m[0][1])


def video_trak(moov):
    """Return (offset, size) of the single video trak inside a moov buffer."""
    found = []
    for o, sz, t in kids(moov, 8, len(moov)):
        if t != b'trak':
            continue
        for o2, sz2, t2 in kids(moov, o + 8, o + sz):
            if t2 == b'mdia':
                for o3, sz3, t3 in kids(moov, o2 + 8, o2 + sz2):
                    if t3 == b'hdlr' and moov[o3 + 16:o3 + 20] == b'vide':
                        found.append((o, sz))
    if len(found) != 1:
        sys.exit("no single video track")
    return found[0]


def child(buf, o, sz, t):
    m = [b for b in kids(buf, o + 8, o + sz) if b[2] == t]
    if len(m) > 1:
        sys.exit(f"several {t} boxes")
    return m[0] if m else None


if sys.argv[1] == '--x265':
    sys.exit(0 if b'x265 (build' in read_moov(sys.argv[2])[1] else 3)
check = sys.argv[1] == '--check'
if check:
    del sys.argv[1]
out_path, src_path = sys.argv[1], sys.argv[2]
_, smoov = read_moov(src_path)
smeta = child(smoov, 0, len(smoov), b'meta')
if out_path == '--has':
    sys.exit(0 if smeta else 3)
if not smeta:
    sys.exit("source has no moov/meta")
meta = smoov[smeta[0]:smeta[0] + smeta[1]]
if meta[12:16] != b'hdlr' or meta[24:28] != b'mdta':
    sys.exit("unexpected source meta layout")
sto, stsz = video_trak(smoov)
stmeta = child(smoov, sto, stsz, b'meta')
tmeta = smoov[stmeta[0]:stmeta[0] + stmeta[1]] if stmeta else b''

if check:
    _, omoov = read_moov(out_path)
    om = child(omoov, 0, len(omoov), b'meta')
    oto, otsz = video_trak(omoov)
    otm = child(omoov, oto, otsz, b'meta')
    ok = om and omoov[om[0]:om[0] + om[1]] == meta and (omoov[otm[0]:otm[0] + otm[1]] if otm else b'') == tmeta
    sys.exit(0 if ok else "metadata boxes differ from source")
tops = top_boxes(out_path)
if tops[-1][2] != b'moov' or sum(t == b'moov' for _, _, t in tops) != 1:
    sys.exit("output moov is not the last box (written with faststart?)")
mo, moov = read_moov(out_path)
parts = []
for o, sz, t in kids(moov, 8, len(moov)):
    b = moov[o:o + sz]
    if t == b'meta':
        sys.exit("output already has moov/meta")
    if t == b'udta':
        rest = b''.join(moov[o2:o2 + s2] for o2, s2, t2 in kids(moov, o + 8, o + sz) if t2 != b'meta')
        b = box(b'udta', rest) if rest else b''
    if t == b'trak' and (o, sz) == video_trak(moov):
        if child(moov, o, sz, b'meta'):
            sys.exit("output video track already has meta")
        b = box(b'trak', moov[o + 8:o + sz] + tmeta)
    parts.append(b)
new = box(b'moov', b''.join(parts) + meta)
with open(out_path, 'r+b') as f:
    f.seek(mo)
    f.write(new)
    f.truncate(mo + len(new))
print(f"copied {len(meta)} + {len(tmeta)} metadata bytes")
