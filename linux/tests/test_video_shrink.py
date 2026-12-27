"""Behavior tests for video-shrink and fix_meta.py, built from the spec only.

Run: python3 -m unittest linux/tests/test_video_shrink.py -v
Needs ffmpeg and ffprobe (with libx264, libx265, libvmaf) on PATH. Linux only.
Every run points VS_MAC, VS_TRASH_DIR and XDG_CACHE_HOME at temp paths, so the real
trash, the real cache and ~/Downloads are never touched.
"""

import functools
import hashlib
import json
import os
import platform
import shlex
import shutil
import struct
import subprocess
import tempfile
import unittest
from pathlib import Path

LINUX = platform.system() == "Linux"
HAVE_FFMPEG = bool(shutil.which("ffmpeg") and shutil.which("ffprobe"))

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "bin" / "video-shrink"
FIX_META = ROOT / "lib" / "video-shrink" / "fix_meta.py"
HANG_LIMIT = 1500  # seconds; only for a hang. On a busy PC one conversion takes minutes at nice 19
OLD_MTIME = 1_500_000_000  # whole seconds, so float and ns round-trips agree
CREATIONDATE = "2023-07-08T09:10:11+0200"
LENS = "iPhone 15 Pro back camera 6.765mm f/1.78"
MODEL = "iPhone 15 Pro"
SDR_TAGS = "setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709"
HLG_TAGS = "setparams=color_primaries=bt2020:color_trc=arib-std-b67:colorspace=bt2020nc"
PQ_TAGS = "setparams=color_primaries=bt2020:color_trc=smpte2084:colorspace=bt2020nc"


# ---------- helpers ----------

def ffmpeg(*args):
    subprocess.run(["ffmpeg", "-v", "error", "-y", *args], check=True, capture_output=True)


def make_clip(path, vf=None, size="320x240", seconds=2, crf=None, codec="libx264",
              pix_fmt="yuv420p", audio=True, extra=()):
    """Tiny synthetic clip. crf=None means lossless (-qp 0), so a CRF-22 HEVC re-encode is far smaller."""
    cmd = ["-f", "lavfi", "-i", f"testsrc2=size={size}:rate=30"]
    if audio:
        cmd += ["-f", "lavfi", "-i", "sine=frequency=440"]
    cmd += ["-t", str(seconds)]
    if vf:
        cmd += ["-vf", vf]
    cmd += ["-c:v", codec, "-pix_fmt", pix_fmt]
    if codec == "libx264":
        cmd += ["-qp", "0"] if crf is None else ["-crf", str(crf)]
    if audio:
        cmd += ["-c:a", "aac", "-shortest"]
    cmd += list(extra) + [str(path)]
    ffmpeg(*cmd)
    os.utime(path, (OLD_MTIME, OLD_MTIME))
    return Path(path)


def probe(path, *entries, stream=None):
    cmd = ["ffprobe", "-v", "error", "-of", "json"]
    if stream:
        cmd += ["-select_streams", stream]
    cmd += ["-show_entries", ":".join(entries), str(path)]
    return json.loads(subprocess.run(cmd, check=True, capture_output=True, text=True).stdout)


def format_tags(path):
    return probe(path, "format_tags").get("format", {}).get("tags", {})


def video_info(path):
    return probe(path, "stream=codec_name,pix_fmt,codec_tag_string,width,height", stream="v:0")["streams"][0]


def frame_count(path):
    res = subprocess.run(
        ["ffprobe", "-v", "error", "-count_frames", "-select_streams", "v:0",
         "-show_entries", "stream=nb_read_frames", "-of", "csv=p=0", str(path)],
        check=True, capture_output=True, text=True)
    return int(res.stdout.strip())


def video_pts(path):
    res = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "packet=pts_time",
         "-of", "csv=p=0", str(path)], check=True, capture_output=True, text=True)
    return sorted(float(x) for x in res.stdout.split())


def audio_md5(path):
    res = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", str(path), "-map", "0:a", "-c", "copy", "-f", "md5", "-"],
        check=True, capture_output=True, text=True)
    return res.stdout.strip()


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def snapshot(root):
    """Every path under root with its type, content hash and mtime. The cache dir is excluded
    (the tool may create an empty cache dir and done.txt); tests check done.txt content directly."""
    snap = {}
    for p in sorted(Path(root).rglob("*")):
        rel = str(p.relative_to(root))
        if rel == "cache" or rel.startswith("cache/"):
            continue
        if p.is_dir():
            snap[rel] = ("dir",)
        else:
            snap[rel] = ("file", sha(p), p.stat().st_mtime_ns)
    return snap


# ---------- minimal ISO box reader/writer ----------

def box(kind, payload):
    return struct.pack(">I", 8 + len(payload)) + kind + payload


def top_boxes(data):
    """[(type, offset, size)] for the top-level boxes."""
    out, pos = [], 0
    while pos < len(data):
        size, kind = struct.unpack(">I4s", data[pos:pos + 8])
        if size == 0:
            size = len(data) - pos
        assert size >= 8, "64-bit boxes not supported by this test helper"
        out.append((kind, pos, size))
        pos += size
    return out


def children(data, start, end):
    out, pos = [], start
    while pos < end:
        size, kind = struct.unpack(">I4s", data[pos:pos + 8])
        out.append((kind, pos, size))
        pos += size
    return out


def child(data, parent, kind):
    """First child box of `parent` (kind, off, size) with the given type, or None."""
    for c in children(data, parent[1] + 8, parent[1] + parent[2]):
        if c[0] == kind:
            return c
    return None


def find_moov(data):
    return next(b for b in top_boxes(data) if b[0] == b"moov")


def video_trak(data):
    moov = find_moov(data)
    for c in children(data, moov[1] + 8, moov[1] + moov[2]):
        if c[0] != b"trak":
            continue
        mdia = child(data, c, b"mdia")
        hdlr = child(data, mdia, b"hdlr")
        if data[hdlr[1] + 16:hdlr[1] + 20] == b"vide":
            return c
    raise AssertionError("no video trak")


def box_bytes(data, b):
    return data[b[1]:b[1] + b[2]] if b else None


def qt_meta(entries):
    """QuickTime-style meta box: hdlr 'mdta', keys, ilst. entries = [(key, utf8 value)]."""
    hdlr = box(b"hdlr", b"\0" * 4 + b"\0" * 4 + b"mdta" + b"\0" * 12 + b"\0")
    keys = box(b"keys", struct.pack(">II", 0, len(entries)) +
               b"".join(box(b"mdta", k.encode()) for k, _ in entries))
    items = b""
    for i, (_, v) in enumerate(entries, 1):
        data_box = box(b"data", struct.pack(">II", 1, 0) + v.encode())
        items += struct.pack(">I", 8 + len(data_box)) + struct.pack(">I", i) + data_box
    return box(b"meta", hdlr + keys + box(b"ilst", items))


def inject_apple_meta(path):
    """Append a top-level moov/meta and a video trak/meta (moov must be last, so mdat offsets stay valid)."""
    data = Path(path).read_bytes()
    tops = top_boxes(data)
    assert tops[-1][0] == b"moov", "fixture needs moov last"
    moov = tops[-1]
    top_meta = qt_meta([("com.apple.quicktime.creationdate", CREATIONDATE),
                        ("com.apple.quicktime.model", MODEL)])
    trak_meta = qt_meta([("com.apple.quicktime.camera.lens_model", LENS)])
    vt = video_trak(data)
    payload = b""
    for kind, off, size in children(data, moov[1] + 8, moov[1] + moov[2]):
        raw = data[off:off + size]
        if (kind, off) == (vt[0], vt[1]):
            raw = box(b"trak", raw[8:] + trak_meta)
        payload += raw
    new = data[:moov[1]] + box(b"moov", payload + top_meta)
    Path(path).write_bytes(new)
    os.utime(path, (OLD_MTIME, OLD_MTIME))


def make_apple_mov(path, size="320x240", seconds=2, crf=None):
    make_clip(path, vf=SDR_TAGS, size=size, seconds=seconds, crf=crf, extra=["-movflags", "0"])
    inject_apple_meta(path)
    tags = format_tags(path)
    assert tags.get("com.apple.quicktime.creationdate") == CREATIONDATE, f"fixture lost its tag: {tags}"
    return Path(path)


def fix_meta(*args):
    return subprocess.run(["python3", "-I", str(FIX_META), *map(str, args)], capture_output=True, text=True)


# ---------- test base ----------

class Base(unittest.TestCase):
    """Per-test temp area; every video-shrink call gets VS_MAC, VS_TRASH_DIR and XDG_CACHE_HOME set."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory(prefix="vs-test-")
        self.addCleanup(self._tmp.cleanup)
        self.tmp = Path(self._tmp.name)
        self.work = self.tmp / "work"
        self.trash = self.tmp / "trash"
        self.cache = self.tmp / "cache"
        for d in (self.work, self.trash):
            d.mkdir()

    @property
    def done_file(self):
        return self.cache / "video-shrink" / "done.txt"

    def done_text(self):
        return self.done_file.read_text() if self.done_file.exists() else ""

    def run_vs(self, *args, apply=False):
        env = dict(os.environ, VS_MAC="none", VS_TRASH_DIR=str(self.trash), XDG_CACHE_HOME=str(self.cache))
        cmd = [str(SCRIPT)] + (["--apply"] if apply else []) + [str(a) for a in args]
        return subprocess.run(cmd, capture_output=True, text=True, env=env, timeout=HANG_LIMIT)


def out_of(res):
    return res.stdout + res.stderr


@functools.cache
def fixture_dir():
    """Build the synthetic sources once per run: encoding them is a large part of this suite's CPU time."""
    tmp = tempfile.TemporaryDirectory(prefix="vs-src-")
    unittest.addModuleCleanup(tmp.cleanup)
    s = Path(tmp.name)
    make_clip(s / "plain.mov", vf=SDR_TAGS)
    make_clip(s / "low.mp4", vf=SDR_TAGS, crf=45)
    make_clip(s / "untagged.mov")
    make_clip(s / "pq.mov", vf=PQ_TAGS, codec="prores_ks", pix_fmt="yuv422p10le", extra=["-profile:v", "1"])
    make_clip(s / "hlg.mov", vf=HLG_TAGS, codec="prores_ks", pix_fmt="yuv422p10le", extra=["-profile:v", "1"])
    make_apple_mov(s / "iphone.mov")
    make_apple_mov(s / "iphone4k.mov", size="3840x160", seconds=1)
    return s


@unittest.skipUnless(LINUX and HAVE_FFMPEG, "video-shrink tests need Linux with ffmpeg/ffprobe")
class Fixtures(Base):
    """Cheap synthetic sources, copied (mtime preserved) into each test's work dir. Never write to src."""

    @classmethod
    def setUpClass(cls):
        cls.src = fixture_dir()

    def stage(self, **names):
        """stage(plain='a.mov') copies fixture plain.mov to work/a.mov. Returns the paths."""
        paths = []
        for key, name in names.items():
            fixture = next(self.src.glob(key + ".*"))
            dest = self.work / name
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(fixture, dest)
            paths.append(dest)
        return paths


# ---------- 1, 6, 7: planning, argument handling, name rules ----------

class PlanTests(Fixtures):
    def test_dry_run_changes_nothing(self):
        self.stage(plain="a.mov", iphone="b.MOV", low="c.mp4", hlg="d.m4v")
        before = snapshot(self.tmp)
        res = self.run_vs(self.work)
        self.assertEqual(res.returncode, 0, out_of(res))
        out = res.stdout
        self.assertIn("CONVERT a.mov (sdr) -> a.mp4", out)
        self.assertIn("CONVERT b.MOV (sdr) -> b.mp4", out)
        self.assertIn("CONVERT d.m4v (hlg) -> d.mp4", out)
        self.assertIn("plan: 4 to convert, 0 skipped (dry run, nothing changed; add --apply)", out)
        self.assertEqual(snapshot(self.tmp), before, "dry run touched files, mtimes, trash or cache")
        self.assertFalse((self.work / ".video-shrink-tmp").exists())
        self.assertEqual(self.done_text().strip(), "")

    def test_untagged_clip_is_sdr(self):
        # Spec: colour transfer "bt709 or untagged" is class sdr.
        self.stage(untagged="u.mov")
        res = self.run_vs(self.work)
        self.assertIn("CONVERT u.mov (sdr) -> u.mp4", res.stdout, out_of(res))

    def test_pq_is_skipped_as_not_tested(self):
        self.stage(pq="pq.mov")
        before = snapshot(self.tmp)
        for apply in (False, True):
            res = self.run_vs(self.work, apply=apply)
            self.assertRegex(res.stdout, r"SKIP pq\.mov: colour transfer .*smpte2084.* not tested")
            self.assertEqual(res.returncode, 0, out_of(res))
        self.assertEqual(snapshot(self.tmp), before)

    def test_iphone_4k_original_is_skipped(self):
        self.stage(iphone4k="big.mov")
        before = snapshot(self.work)
        for apply in (False, True):
            res = self.run_vs(self.work, apply=apply)
            self.assertIn("SKIP big.mov", res.stdout)
            self.assertNotIn("CONVERT big.mov", res.stdout)
        self.assertEqual(snapshot(self.work), before)

    def test_missing_path_exits_2(self):
        res = self.run_vs(self.tmp / "nope.mov")
        self.assertEqual(res.returncode, 2, out_of(res))
        res = self.run_vs(self.work, self.tmp / "nope.mov", apply=True)
        self.assertEqual(res.returncode, 2, out_of(res))

    def test_no_arguments_exits_2(self):
        for apply in (False, True):
            self.assertEqual(self.run_vs(apply=apply).returncode, 2)

    def test_help_exits_0_with_usage(self):
        for flag in ("-h", "--help"):
            res = subprocess.run([str(SCRIPT), flag], capture_output=True, text=True)
            self.assertEqual(res.returncode, 0)
            self.assertIn("--apply", out_of(res))

    def test_directory_scan_rules(self):
        self.stage(plain="top.mov", low="UPPER.MOV")
        self.stage(plain=".hidden.mov")
        self.stage(plain="sub/inner.mov")
        (self.work / "notes.txt").write_text("not a video")
        before = snapshot(self.tmp)
        res = self.run_vs(self.work)
        self.assertEqual(res.returncode, 0, out_of(res))
        self.assertIn("CONVERT top.mov (sdr) -> top.mp4", res.stdout)
        self.assertRegex(res.stdout, r"CONVERT UPPER\.MOV \(sdr\) -> UPPER\.mp4")
        self.assertNotIn("hidden", out_of(res))
        self.assertNotIn("inner", out_of(res))
        self.assertNotIn("notes", out_of(res))
        self.assertIn("plan: 2 to convert, 0 skipped", res.stdout)
        self.assertEqual(snapshot(self.tmp), before)

    def test_apply_does_not_recurse(self):
        self.stage(plain="top.mov")
        (inner,) = self.stage(plain="sub/inner.mov")
        inner_hash = sha(inner)
        res = self.run_vs(self.work, apply=True)
        self.assertEqual(res.returncode, 0, out_of(res))
        self.assertEqual(sha(inner), inner_hash)
        self.assertFalse((self.work / "sub" / "inner.mp4").exists())
        self.assertTrue((self.work / "top.mp4").exists())

    def test_name_collision_is_skipped_case_insensitively(self):
        (mov,) = self.stage(plain="clip.MOV")
        other = self.work / "Clip.MP4"  # a different source file with the same stem, other case
        make_clip(other, vf=SDR_TAGS, codec="libx265", pix_fmt="yuv420p10le", extra=["-tag:v", "hvc1"])
        before = snapshot(self.tmp)
        for apply in (False, True):
            res = self.run_vs(mov, apply=apply)
            self.assertRegex(res.stdout, r"SKIP clip\.MOV: .*already exists")
            self.assertEqual(res.returncode, 0, out_of(res))
        self.assertEqual(snapshot(self.tmp), before)
        self.assertEqual(self.done_text().strip(), "")


# ---------- 2, 3, 4, 5: the real conversion, run once and inspected many ways ----------

class ApplyTests(Fixtures):
    """One --apply over a folder holding an SDR clip, an iPhone-like clip, a HLG clip and a low-bitrate clip."""

    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        cls._area = tempfile.TemporaryDirectory(prefix="vs-apply-")
        a = Path(cls._area.name)
        cls.work, cls.trash, cls.cache = a / "work", a / "trash", a / "cache"
        cls.work.mkdir()
        cls.trash.mkdir()
        for fixture, name in (("plain.mov", "plain.mov"), ("iphone.mov", "iphone.MOV"),
                              ("hlg.mov", "hlg.mov"), ("low.mp4", "low.mp4")):
            shutil.copy2(cls.src / fixture, cls.work / name)
        cls.src_hash = {n: sha(cls.work / n) for n in ("plain.mov", "iphone.MOV", "hlg.mov", "low.mp4")}
        cls.src_audio = {n: audio_md5(cls.work / n) for n in ("plain.mov", "iphone.MOV", "hlg.mov")}
        cls.src_frames = {n: frame_count(cls.work / n) for n in ("plain.mov", "iphone.MOV", "hlg.mov")}
        cls.src_dims = {n: (video_info(cls.work / n)["width"], video_info(cls.work / n)["height"])
                        for n in ("plain.mov", "iphone.MOV", "hlg.mov")}
        cls.src_pts = {n: video_pts(cls.work / n) for n in ("plain.mov", "iphone.MOV")}
        cls.src_size = {n: (cls.work / n).stat().st_size for n in cls.src_hash}
        env = dict(os.environ, VS_MAC="none", VS_TRASH_DIR=str(cls.trash), XDG_CACHE_HOME=str(cls.cache))
        cls.res = subprocess.run([str(SCRIPT), "--apply", str(cls.work)], capture_output=True,
                                 text=True, env=env, timeout=HANG_LIMIT)
        cls.after_first = snapshot(cls.work)
        cls.res2 = subprocess.run([str(SCRIPT), "--apply", str(cls.work)], capture_output=True,
                                  text=True, env=env, timeout=HANG_LIMIT)
        cls.after_second = snapshot(cls.work)

    def setUp(self):
        pass  # keep the class-level work/trash/cache from the single shared run

    @classmethod
    def tearDownClass(cls):
        cls._area.cleanup()
        super().tearDownClass()

    def test_output_lines_and_exit_status(self):
        out = self.res.stdout
        self.assertRegex(out, r"(?m)^OK plain\.mov \(sdr, [\d.]+ MB -> [\d.]+ MB, .+, \d+ s\)")
        self.assertRegex(out, r"(?m)^OK iphone\.MOV \(sdr, ")
        self.assertRegex(out, r"(?m)^OK hlg\.mov \(hlg, ")
        self.assertRegex(out, r"(?m)^KEPT low\.mp4 \(sdr, .*\):\s*\n\s+FAIL saves under 10%")
        self.assertIn("done: 3 converted, 1 kept (failed a check), 0 skipped", out)
        self.assertIn("NOTE:", out_of(self.res))
        self.assertNotEqual(self.res.returncode, 0, "a KEPT file must make the exit status non-zero")

    def test_converted_file_is_hevc_10bit_hvc1_and_frame_exact(self):
        for name, new in (("plain.mov", "plain.mp4"), ("iphone.MOV", "iphone.mp4"), ("hlg.mov", "hlg.mp4")):
            with self.subTest(name):
                out = self.work / new
                self.assertTrue(out.exists())
                info = video_info(out)
                self.assertEqual((info["codec_name"], info["pix_fmt"], info["codec_tag_string"]),
                                 ("hevc", "yuv420p10le", "hvc1"))
                self.assertEqual((info["width"], info["height"]), self.src_dims[name])
                self.assertEqual(frame_count(out), self.src_frames[name])

    def test_timestamps_audio_mtime_and_size(self):
        for name, new in (("plain.mov", "plain.mp4"), ("iphone.MOV", "iphone.mp4")):
            with self.subTest(name):
                out = self.work / new
                self.assertEqual(video_pts(out), self.src_pts[name])
                self.assertEqual(audio_md5(out), self.src_audio[name])
                self.assertEqual(out.stat().st_mtime_ns, OLD_MTIME * 10**9)
                self.assertLess(out.stat().st_size, self.src_size[name] * 0.9)
        self.assertEqual(audio_md5(self.work / "hlg.mp4"), self.src_audio["hlg.mov"])

    def test_original_goes_to_trash_and_is_recorded(self):
        for name in ("plain.mov", "iphone.MOV", "hlg.mov"):
            self.assertFalse((self.work / name).exists(), f"{name} should have left the folder")
            self.assertEqual(sha(self.trash / name), self.src_hash[name], f"{name} in trash differs")
        recorded = self.done_lines()
        for name in ("plain.mov", "iphone.MOV", "hlg.mov"):
            self.assertIn(str(self.work / name), recorded)
        self.assertNotIn(str(self.work / "low.mp4"), recorded)
        self.assertTrue(all(os.path.isabs(p) for p in recorded))

    def done_lines(self):
        f = self.cache / "video-shrink" / "done.txt"
        return [x for x in f.read_text().splitlines() if x.strip()]

    def test_hlg_tags_survive(self):
        info = probe(self.work / "hlg.mp4", "stream=color_transfer,color_primaries,color_space",
                     stream="v:0")["streams"][0]
        self.assertEqual(info["color_transfer"], "arib-std-b67")
        self.assertEqual(info["color_primaries"], "bt2020")
        self.assertEqual(info["color_space"], "bt2020nc")

    def test_apple_metadata_survives(self):
        new = self.work / "iphone.mp4"
        tags = format_tags(new)
        self.assertEqual(tags.get("com.apple.quicktime.creationdate"), CREATIONDATE)
        res = fix_meta("--check", new, self.trash / "iphone.MOV")
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        data = new.read_bytes()
        self.assertIn(LENS.encode(), data)  # the video trak/meta lens tag was carried over
        self.assertIsNone(child(data, find_moov(data), b"udta") and
                          child(data, child(data, find_moov(data), b"udta"), b"meta"),
                          "ffmpeg's moov/udta/meta copy must be gone")

    def test_kept_file_is_untouched_and_leaves_no_trace(self):
        low = self.work / "low.mp4"
        self.assertEqual(sha(low), self.src_hash["low.mp4"])
        self.assertEqual(low.stat().st_mtime_ns, OLD_MTIME * 10**9)
        self.assertEqual(list(self.work.glob("low.*")), [low])
        self.assertFalse((self.trash / "low.mp4").exists())
        self.assertFalse((self.work / ".video-shrink-tmp").exists(),
                         "temp folder must be removed (empty) at the end")

    def test_only_expected_files_remain(self):
        self.assertEqual(sorted(p.name for p in self.work.iterdir()),
                         ["hlg.mp4", "iphone.mp4", "low.mp4", "plain.mp4"])

    def test_rerun_skips_converted_files_as_x265(self):
        out = self.res2.stdout
        for name in ("plain.mp4", "iphone.mp4", "hlg.mp4"):
            self.assertRegex(out, rf"SKIP {name}: already encoded with x265")
        for name in ("plain.mp4", "iphone.mp4", "hlg.mp4"):
            self.assertEqual(self.after_second[name], self.after_first[name], f"{name} changed on rerun")
        self.assertEqual(self.after_second.keys(), self.after_first.keys())
        self.assertNotIn("OK ", out)


class VariableFrameRateTests(Fixtures):
    def test_variable_frame_rate_timestamps_are_kept_exactly(self):
        # Timescale 600, gaps of about 15..22 ticks (some round together at 1/30 s): a frame-rate
        # filter in the encode path would snap or drop these; passthrough keeps every pts.
        src = self.work / "vfr.mov"
        vf = ("settb=1/600,setpts='18.5*N+2.5*sin(N*1.7)',"
              "setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709")
        ffmpeg("-f", "lavfi", "-i", "testsrc2=size=320x240:rate=30", "-f", "lavfi", "-i", "sine=frequency=440",
               "-t", "2", "-vf", vf, "-fps_mode", "passthrough", "-enc_time_base", "1/600", "-c:v", "libx264",
               "-qp", "0", "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest", "-video_track_timescale", "600", str(src))
        os.utime(src, (OLD_MTIME, OLD_MTIME))
        src_pts = video_pts(src)
        gaps = {round(b - a, 4) for a, b in zip(src_pts, src_pts[1:])}
        self.assertGreater(len(gaps), 8, f"fixture must be variable frame rate, gaps: {gaps}")
        self.assertGreaterEqual(len(src_pts), 40)
        src_frames = frame_count(src)
        res = self.run_vs(self.work, apply=True)
        self.assertRegex(res.stdout, r"(?m)^OK vfr\.mov \(sdr, ", out_of(res))
        out = self.work / "vfr.mp4"
        self.assertEqual(frame_count(out), src_frames)
        self.assertEqual(video_pts(out), src_pts)


class DoneRecordTests(Fixtures):
    def test_path_in_done_file_prints_done_before_and_is_untouched(self):
        (clip,) = self.stage(plain="x.mov")
        self.done_file.parent.mkdir(parents=True)
        self.done_file.write_text(str(clip) + "\n")
        before = snapshot(self.tmp)
        done_before = self.done_text()
        for apply in (False, True):
            res = self.run_vs(self.work, apply=apply)
            self.assertIn("DONE before: x.mov", res.stdout, out_of(res))
            self.assertNotIn("CONVERT x.mov", res.stdout)
            self.assertNotIn("OK x.mov", res.stdout)
        self.assertEqual(snapshot(self.tmp), before)
        self.assertEqual(self.done_text(), done_before)

    def test_done_record_is_per_absolute_path(self):
        # Same file name in another folder is a different file and must still be converted.
        (clip,) = self.stage(plain="x.mov")
        other = self.tmp / "elsewhere"
        other.mkdir()
        shutil.copy2(clip, other / "x.mov")
        self.done_file.parent.mkdir(parents=True)
        self.done_file.write_text(str(other / "x.mov") + "\n")
        res = self.run_vs(self.work)
        self.assertIn("CONVERT x.mov (sdr) -> x.mp4", res.stdout, out_of(res))


# ---------- 8: fix_meta.py ----------

class FailedCheckTests(Fixtures):
    """Each check that gates the trash fires on a copy broken in its way, and the original stays.

    A stub `touch` on PATH breaks the finished copy when video-shrink calls `touch -r src out`,
    the last step before the checks: it remuxes the copy with the row's ffmpeg arguments,
    or, for the file date row, does not touch it at all.
    """

    ROWS = (  # fixture, ffmpeg arguments applied to the copy (None: skip the touch), expected FAIL line
        ("plain", ["-map", "0", "-c", "copy", "-an"], "FAIL audio streams: 0, source has 1"),
        ("plain", ["-map", "0", "-c:v", "copy", "-c:a", "aac", "-b:a", "32k"], "FAIL audio not identical"),
        ("plain", ["-map", "0", "-c", "copy", "-bsf:v", "setts=ts=TS*2"], "FAIL frame timestamps differ from source"),
        ("plain", ["-map", "0", "-c", "copy", "-t", "1"], "FAIL duration differs"),
        ("plain", ["-itsoffset", "0.5", "-i", "{o}", "-map", "0:v", "-map", "1:a", "-c", "copy"],
         "FAIL video or audio start/length shifted (sync)"),
        ("plain", ["-map", "0", "-c:a", "copy", "-vf", "scale=160:120", "-c:v", "libx265", "-tag:v", "hvc1",
                   "-x265-params", "log-level=error"], "FAIL size 160x120, expected 320x240"),
        ("plain", ["-map", "0", "-c", "copy", "-color_primaries", "bt2020", "-color_trc", "arib-std-b67",
                   "-colorspace", "bt2020nc"],
         "FAIL colour tags differ"),
        ("plain", ["-map", "0", "-c", "copy", "-metadata", "creation_time=2001-02-03T04:05:06Z"],
         "FAIL metadata creation_time differs"),
        ("iphone", ["-map", "0", "-c", "copy", "-map_metadata", "0", "-movflags", "use_metadata_tags"],
         "FAIL Apple metadata boxes not copied"),
        ("plain", None, "FAIL file date differs"),
    )

    def break_copy_with(self, ffmpeg_args):
        stubs = self.tmp / "stubs"
        stubs.mkdir()
        if ffmpeg_args is None:
            hook = "exit 0"
        else:
            args = " ".join('"$o"' if a == "{o}" else shlex.quote(a) for a in ffmpeg_args)
            hook = f'ffmpeg -nostdin -v error -y -i "$o" {args} "$o.broken.mp4" && mv "$o.broken.mp4" "$o"'
        stub = stubs / "touch"
        stub.write_text(f'#!/bin/sh\nif [ "$1" = -r ]; then o=$3; {hook}; fi\nexec {shutil.which("touch")} "$@"\n')
        stub.chmod(0o755)
        return f"{stubs}:{os.environ['PATH']}"

    def test_each_check_keeps_the_original_and_names_its_failure(self):
        for i, (fixture, ffmpeg_args, fail) in enumerate(self.ROWS):
            with self.subTest(fail):
                self.setUp()
                (src,) = self.stage(**{fixture: f"c{i}.mov"})
                before = sha(src)
                env = dict(os.environ, PATH=self.break_copy_with(ffmpeg_args), VS_MAC="none",
                           VS_TRASH_DIR=str(self.trash), XDG_CACHE_HOME=str(self.cache))
                res = subprocess.run([str(SCRIPT), "--apply", str(src)], capture_output=True, text=True,
                                     env=env, timeout=HANG_LIMIT)
                self.assertRegex(res.stdout, rf"(?m)^KEPT c{i}\.mov ")
                self.assertIn("    " + fail + "\n", res.stdout)
                self.assertEqual(sha(src), before)
                self.assertEqual(list(self.trash.iterdir()), [])
                self.assertFalse((self.work / f"c{i}.mp4").exists())
                self.assertNotEqual(res.returncode, 0)


@unittest.skipUnless(LINUX and HAVE_FFMPEG, "video-shrink tests need Linux with ffmpeg/ffprobe")
class MacCheckDateTests(Base):
    """The creation date tag is pasted into an ssh command; a stub ssh/scp on PATH records what it gets."""

    def apply_with_date(self, date):
        clip = self.work / "c.mov"
        make_clip(clip, size="64x64", seconds=1, audio=False,
                  extra=["-metadata", f"com.apple.quicktime.creationdate={date}", "-movflags", "use_metadata_tags"])
        stubs, log = self.tmp / "stubs", self.tmp / "ssh.log"
        stubs.mkdir()
        for name in ("ssh", "scp"):
            stub = stubs / name
            stub.write_text(f'#!/bin/sh\nprintf "%s %s\\n" {name} "$*" >> "{log}"\necho "MAC OK"\n')
            stub.chmod(0o755)
        env = dict(os.environ, PATH=f"{stubs}:{os.environ['PATH']}", VS_MAC="stubmac",
                   VS_TRASH_DIR=str(self.trash), XDG_CACHE_HOME=str(self.cache))
        subprocess.run([str(SCRIPT), "--apply", str(clip)], capture_output=True, text=True, env=env, timeout=HANG_LIMIT)
        return [l for l in log.read_text().splitlines() if "vs-mac-check /tmp/vs-check.mp4" in l]

    def test_normal_creation_date_reaches_the_mac_check(self):
        calls = self.apply_with_date("2026-07-14T18:03:22+0200")
        self.assertEqual(len(calls), 1, calls)
        self.assertTrue(calls[0].endswith(" '2026-07-14T18:03:22+0200'"), calls[0])

    def test_creation_date_with_a_quote_never_reaches_ssh(self):
        calls = self.apply_with_date("2026-07-14T18:03:22+0200'; touch /tmp/x; '")
        self.assertEqual(len(calls), 1, calls)
        self.assertTrue(calls[0].endswith(" '-'"), calls[0])
        self.assertNotIn("touch", calls[0])


@unittest.skipUnless(LINUX and HAVE_FFMPEG, "fix_meta tests need Linux with ffmpeg/ffprobe")
class FixMetaTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls._tmp = tempfile.TemporaryDirectory(prefix="vs-fm-")
        t = cls.t = Path(cls._tmp.name)
        cls.src = make_apple_mov(t / "src.mov", seconds=1)
        make_clip(t / "plain_src.mov", vf=SDR_TAGS, seconds=1)
        # OUT candidates: moov last, with ffmpeg's own udta/meta (a title tag makes ffmpeg write it)
        cls.out = t / "out.mp4"
        ffmpeg("-i", str(t / "plain_src.mov"), "-c", "copy", "-metadata", "title=ffmpeg copy",
               "-movflags", "0", str(cls.out))
        cls.out_faststart = t / "out_fast.mp4"
        ffmpeg("-i", str(t / "plain_src.mov"), "-c", "copy", "-movflags", "+faststart", str(cls.out_faststart))
        cls.x265 = make_clip(t / "x265.mp4", vf=SDR_TAGS, codec="libx265", seconds=1, extra=["-tag:v", "hvc1"])
        cls.x264 = make_clip(t / "x264.mp4", vf=SDR_TAGS, seconds=1, crf=30)

    @classmethod
    def tearDownClass(cls):
        cls._tmp.cleanup()

    def copy_of(self, path, name):
        dest = self.t / name
        shutil.copyfile(path, dest)
        return dest

    def test_preconditions_of_the_fixtures(self):
        d = self.out.read_bytes()
        self.assertEqual(top_boxes(d)[-1][0], b"moov")
        udta = child(d, find_moov(d), b"udta")
        self.assertTrue(udta and child(d, udta, b"meta"), "fixture needs ffmpeg's moov/udta/meta")
        self.assertNotEqual(top_boxes(self.out_faststart.read_bytes())[-1][0], b"moov")

    def test_has(self):
        self.assertEqual(fix_meta("--has", self.src).returncode, 0)
        self.assertEqual(fix_meta("--has", self.out).returncode, 3)

    def test_copy_is_byte_exact_and_leaves_media_data_alone(self):
        out = self.copy_of(self.out, "copy_ok.mp4")
        before = out.read_bytes()
        mdat_before = box_bytes(before, next(b for b in top_boxes(before) if b[0] == b"mdat"))
        res = fix_meta(out, self.src)
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        after = out.read_bytes()
        s = self.src.read_bytes()
        # moov/meta and video trak/meta are byte-identical to the source's
        self.assertEqual(box_bytes(after, child(after, find_moov(after), b"meta")),
                         box_bytes(s, child(s, find_moov(s), b"meta")))
        self.assertEqual(box_bytes(after, child(after, video_trak(after), b"meta")),
                         box_bytes(s, child(s, video_trak(s), b"meta")))
        self.assertIsNotNone(child(after, find_moov(after), b"meta"))
        # ffmpeg's udta/meta is gone, mdat is unchanged and still first
        udta = child(after, find_moov(after), b"udta")
        self.assertFalse(udta and child(after, udta, b"meta"))
        mdat_after = box_bytes(after, next(b for b in top_boxes(after) if b[0] == b"mdat"))
        self.assertEqual(mdat_after, mdat_before)
        self.assertEqual(top_boxes(after)[-1][0], b"moov")
        # the result is still a valid, decodable file carrying the Apple tags
        self.assertEqual(format_tags(out).get("com.apple.quicktime.creationdate"), CREATIONDATE)
        dec = subprocess.run(["ffmpeg", "-v", "error", "-i", str(out), "-f", "null", "-"],
                             capture_output=True, text=True)
        self.assertEqual((dec.returncode, dec.stderr.strip()), (0, ""))
        self.assertEqual(fix_meta("--check", out, self.src).returncode, 0)

    def test_refuses_when_moov_is_not_last(self):
        out = self.copy_of(self.out_faststart, "copy_fast.mp4")
        before = out.read_bytes()
        res = fix_meta(out, self.src)
        self.assertNotEqual(res.returncode, 0)
        self.assertTrue((res.stdout + res.stderr).strip(), "must explain the refusal")
        self.assertEqual(out.read_bytes(), before)

    def test_refuses_when_out_already_has_moov_meta(self):
        out = self.copy_of(self.src, "copy_has_meta.mov")
        before = out.read_bytes()
        res = fix_meta(out, self.src)
        self.assertNotEqual(res.returncode, 0)
        self.assertEqual(out.read_bytes(), before)

    def test_check_detects_a_single_changed_byte(self):
        good = self.copy_of(self.out, "chk.mp4")
        self.assertEqual(fix_meta(good, self.src).returncode, 0)
        self.assertEqual(fix_meta("--check", good, self.src).returncode, 0)
        data = good.read_bytes()
        for label, needle in (("moov/meta", CREATIONDATE), ("trak/meta", LENS)):
            with self.subTest(label):
                self.assertEqual(data.count(needle.encode()), 1)
                i = data.index(needle.encode()) + 3
                bad = bytearray(data)
                bad[i] ^= 0x01
                p = self.t / f"chk_bad_{label.replace('/', '_')}.mp4"
                p.write_bytes(bytes(bad))
                self.assertNotEqual(fix_meta("--check", p, self.src).returncode, 0)

    def test_check_fails_when_out_has_no_meta(self):
        self.assertNotEqual(fix_meta("--check", self.out, self.src).returncode, 0)

    def test_x265_signature(self):
        self.assertEqual(fix_meta("--x265", self.x265).returncode, 0)
        self.assertEqual(fix_meta("--x265", self.x264).returncode, 3)


if __name__ == "__main__":
    unittest.main()
