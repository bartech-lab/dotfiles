"""Behavior tests for wezterm-mem-guard. Run: python3 -m unittest linux/tests/test_wezterm_mem_guard.py"""

import os
from pathlib import Path
import select
import signal
import subprocess
import sys
import tempfile
import unittest

if not sys.platform.startswith('linux'):
    print('skip: Linux only')
    raise SystemExit(0)

GUARD = Path(__file__).resolve().parents[1] / "bin" / "wezterm-mem-guard"
GIB = 1 << 30
HIGH = 32 * GIB
UNIT = "app-org.wezfurlong.wezterm@abc.service"


class GuardTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(subprocess.run, ["rm", "-rf", str(self.tmp)])
        self.home = self.tmp / "home"
        (self.home / ".local/bin").mkdir(parents=True)
        self.notes = self.tmp / "notes"
        ops = self.home / ".local/bin/ops"
        ops.write_text(f'#!/bin/sh\nprintf "%s|" "$@" >> {self.notes}\necho >> {self.notes}\n')
        ops.chmod(0o755)
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        self.cg = self.tmp / "cg" / UNIT
        self.cg.mkdir(parents=True)
        self.procs = []

    def spawn(self, name, *args, mib=1, subgroup=None):
        exe = self.bin / name
        if not exe.exists():
            exe.symlink_to(os.path.realpath(sys.executable))
        code = f"import sys; a=b'x'*({mib}<<20); print('ready', flush=True); [print('here', flush=True) for _ in sys.stdin]"
        p = subprocess.Popen([str(exe), "-c", code, *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
        self.addCleanup(p.__exit__, None, None, None)
        self.addCleanup(p.kill)
        self.assertEqual(p.stdout.readline(), "ready\n")
        self.procs.append((p.pid, subgroup))
        return p

    def write_cgroup(self, anon, high=HIGH):
        groups = {}
        for pid, sub in self.procs:
            groups.setdefault(sub, []).append(str(pid))
        for sub, pids in groups.items():
            d = self.cg / sub if sub else self.cg
            d.mkdir(exist_ok=True)
            (d / "cgroup.procs").write_text("\n".join(pids) + "\n")
        (self.cg / "memory.high").write_text(("max" if high is None else str(high)) + "\n")
        (self.cg / "memory.stat").write_text(f"file 123\nanon {anon}\nshmem 0\n")

    def run_once(self):
        env = {**os.environ, "HOME": str(self.home), "WEZTERM_MEM_GUARD_ROOT": str(self.tmp / "cg")}
        out = subprocess.run([str(GUARD), "--once"], env=env, capture_output=True, text=True, timeout=30)
        self.assertEqual(out.returncode, 0, out.stderr)
        return out.stdout

    def assert_killed(self, p):
        self.assertEqual(p.wait(timeout=10), -signal.SIGKILL)

    def assert_alive(self, p):
        """The process answers. One that was sent SIGKILL never does, even if it still shows up for a moment."""
        try:
            p.stdin.write("\n")
        except BrokenPipeError:
            self.fail(f"{p.args[0]} is gone")
        answered, _, _ = select.select([p.stdout], [], [], 10)
        self.assertTrue(answered, f"{p.args[0]} does not answer within 10 s")
        self.assertEqual(p.stdout.readline(), "here\n", f"{p.args[0]} is gone")

    def test_below_warn_kills_nothing(self):
        browser = self.spawn("chromium", "--headless=new")
        self.write_cgroup(HIGH * 75 // 100 - 1)
        self.assertTrue(self.run_once().startswith("ok"))
        self.assert_alive(browser)
        self.assertFalse(self.notes.exists())

    def test_between_warn_and_act_warns_without_killing(self):
        browser = self.spawn("chromium", "--headless=new")
        self.write_cgroup(HIGH * 90 // 100 - 1)
        self.assertTrue(self.run_once().startswith("warn"))
        self.assert_alive(browser)

    def test_at_act_kills_only_headless_chromium(self):
        headless = [self.spawn("chromium", "--headless=new"), self.spawn("chrome-headless-shell", "--headless")]
        nested = self.spawn("chromium", "--headless", subgroup="tab")
        windowed = self.spawn("chromium", "--remote-debugging-port=9222")
        big_job = self.spawn("cc1plus", mib=64)
        self.write_cgroup(HIGH * 90 // 100 + 1)
        out = self.run_once()
        self.assertIn("Killed 3 headless Chromium", out)
        for p in headless + [nested]:
            self.assert_killed(p)
        self.assert_alive(windowed)
        self.assert_alive(big_job)
        self.assertIn("WezTerm memory guard acted", self.notes.read_text())

    def spawn_tree(self, argv0, child_argv0):
        """A parent whose cmdline is one space-joined string, as Chromium rewrites it, with one child.
        The parent answers only after its child has answered."""
        exe = self.bin / "chromium"
        if not exe.exists():
            exe.symlink_to(os.path.realpath(sys.executable))
        # When the parent dies, the child stays: only the guard may end it.
        child_code = "import sys,time; a=bytearray(8<<20); [print('here', flush=True) for _ in sys.stdin]; time.sleep(60)"
        code = ("import subprocess,sys; P=subprocess.PIPE; "
                "c=subprocess.Popen([%r,'-c',%r],executable=%r,stdin=P,stdout=P,text=True,bufsize=1); print(c.pid, flush=True); "
                "[(c.stdin.write(line), print(c.stdout.readline(), end='', flush=True)) for line in sys.stdin]"
                ) % (child_argv0, child_code, os.path.realpath(sys.executable))
        p = subprocess.Popen([argv0, "-c", code], executable=str(exe), stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
        self.addCleanup(p.__exit__, None, None, None)
        self.addCleanup(p.kill)
        child = int(p.stdout.readline())
        child_fd = os.pidfd_open(child)
        self.addCleanup(os.close, child_fd)
        self.addCleanup(self.kill_child, child_fd)
        self.procs += [(p.pid, None), (child, None)]
        return p, child_fd

    @staticmethod
    def kill_child(child_fd):
        try:
            signal.pidfd_send_signal(child_fd, signal.SIGKILL)
        except ProcessLookupError:
            pass

    def assert_child_killed(self, child_fd):
        ended, _, _ = select.select([child_fd], [], [], 10)  # a pidfd is readable once its process has ended
        self.assertTrue(ended, "the child process is still running")

    def test_rewritten_cmdline_and_renderer_children_are_killed(self):
        zygote, renderer = self.spawn_tree("chromium --type=zygote --headless=new", "chromium --type=renderer")
        window, _ = self.spawn_tree("chromium --type=zygote", "chromium --type=renderer")
        self.write_cgroup(HIGH)
        self.assertIn("Killed 2 headless Chromium", self.run_once())
        self.assert_killed(zygote)
        self.assert_child_killed(renderer)
        self.assert_alive(window)  # answers only through its renderer

    def test_headless_browser_outside_the_cgroup_dies_with_its_children(self):
        """Chromium moves its browser process into its own scope; its zygote stays in WezTerm."""
        browser, zygote = self.spawn_tree("chromium --headless=new --remote-debugging-pipe", "chromium --type=zygote --headless=new")
        self.procs.remove((browser.pid, None))
        self.write_cgroup(HIGH)
        self.assertIn("Killed 2 headless Chromium", self.run_once())
        self.assert_child_killed(zygote)
        self.assert_killed(browser)

    def test_without_browsers_kills_nothing_and_names_largest_unprotected(self):
        claude = self.spawn("claude", mib=128)
        shell = self.spawn("zsh", mib=96)
        small = self.spawn("pytest", mib=8)
        large = self.spawn("node", mib=48)
        mux = self.spawn("wezterm-mux-server", mib=160)
        self.write_cgroup(int(0.95 * HIGH))
        out = self.run_once()
        self.assertTrue(out.startswith("critical"), out)
        self.assertIn(f"kill {large.pid}", out)
        self.assertNotIn(f"kill {mux.pid}", out)
        for p in (claude, shell, small, large, mux):
            self.assert_alive(p)
        self.assertIn("nothing killed", self.notes.read_text())

    def test_only_protected_processes_kills_nothing(self):
        claude = self.spawn("claude", mib=64)
        self.write_cgroup(int(0.99 * HIGH))
        self.assertIn("Nothing was killed", self.run_once())
        self.assert_alive(claude)

    def test_unit_inside_app_sub_slice_is_guarded(self):
        self.cg = self.tmp / "cg" / "app-app\\x2dorg.wezfurlong.wezterm.slice" / UNIT
        self.cg.mkdir(parents=True)
        browser = self.spawn("chromium", "--headless")
        self.write_cgroup(HIGH)
        self.assertIn("Killed 1 headless Chromium", self.run_once())
        self.assert_killed(browser)

    def test_loop_alerts_once_per_episode_and_again_after_recovery(self):
        self.write_cgroup(0)
        env = {**os.environ, "HOME": str(self.home), "WEZTERM_MEM_GUARD_ROOT": str(self.tmp / "cg")}
        steps = [(85, "warn"), (85, None), (80, None), (95, "critical"), (95, None), (85, None),
                 (10, None), (85, "warn")]
        guard = subprocess.Popen([str(GUARD), "--ticks", str(len(steps))], env=env, text=True,
                                 stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.addCleanup(guard.kill)
        self.addCleanup(guard.stdout.close)
        self.addCleanup(guard.stdin.close)
        self.addCleanup(guard.stderr.close)
        seen = []
        for i, (percent, expected) in enumerate(steps):
            self.write_cgroup(HIGH * percent // 100)
            if i:
                guard.stdin.write("\n")
                guard.stdin.flush()
            self.assertEqual(guard.stdout.readline(), "tick\n", guard.stderr.read() if guard.poll() is not None else "")
            notes = self.notes.read_text().splitlines() if self.notes.exists() else []
            new, seen = notes[len(seen):], notes
            if expected is None:
                self.assertEqual(new, [], f"step {i} at {percent}%")
            else:
                self.assertEqual(len(new), 1, f"step {i} at {percent}%")
                self.assertIn("is critical" if expected == "critical" else "is high", new[0])
        guard.stdin.write("\n")
        guard.stdin.flush()
        self.assertEqual(guard.wait(timeout=10), 0)

    def test_alert_names_only_a_non_launcher_unit(self):
        self.write_cgroup(HIGH * 85 // 100)
        self.assertIn(f"in test unit {UNIT}", self.run_once())
        cg = self.cg
        for instance in ("0123456789abcdef" * 2, "server"):
            with self.subTest(instance):
                cg = cg.rename(self.tmp / "cg" / f"app-org.wezfurlong.wezterm@{instance}.service")
                out = self.run_once()
                self.assertTrue(out.startswith("warn"), out)
                self.assertNotIn("wezterm@", out)

    def test_process_with_chromium_comm_but_other_argv0_is_killed(self):
        exe = self.bin / "chromium"
        exe.symlink_to(os.path.realpath(sys.executable))
        code = "import sys,time; sys.stdout.write('r'); sys.stdout.flush(); time.sleep(60)"
        p = subprocess.Popen(["renderer-stand-in", "-c", code, "--headless=new"], executable=str(exe), stdout=subprocess.PIPE)
        self.addCleanup(p.stdout.close)
        self.addCleanup(p.wait)
        self.addCleanup(p.kill)
        self.assertEqual(p.stdout.read(1), b"r")
        self.assertIn("chromium", Path(f"/proc/{p.pid}/comm").read_text())
        self.assertNotIn("chrom", Path(f"/proc/{p.pid}/cmdline").read_bytes().split(b"\0")[0].decode())
        self.procs.append((p.pid, None))
        self.write_cgroup(HIGH)
        self.assertIn("Killed 1 headless Chromium", self.run_once())
        self.assert_killed(p)

    def test_loop_round_that_kills_sends_a_notification(self):
        browser = self.spawn("chromium", "--headless=new")
        self.write_cgroup(HIGH)
        env = {**os.environ, "HOME": str(self.home), "WEZTERM_MEM_GUARD_ROOT": str(self.tmp / "cg")}
        guard = subprocess.Popen([str(GUARD), "--ticks", "1"], env=env, text=True,
                                 stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.addCleanup(guard.kill)
        self.addCleanup(guard.stdout.close)
        self.addCleanup(guard.stdin.close)
        self.addCleanup(guard.stderr.close)
        self.assertEqual(guard.stdout.readline(), "tick\n", guard.stderr.read() if guard.poll() is not None else "")
        guard.stdin.write("\n")
        guard.stdin.flush()
        self.assertEqual(guard.wait(timeout=10), 0)
        self.assert_killed(browser)
        text = self.notes.read_text()
        self.assertIn("WezTerm memory guard acted", text)
        self.assertRegex(text.lower(), "killed.*headless chromium")

    def test_no_memory_high_is_ignored(self):
        browser = self.spawn("chromium", "--headless")
        self.write_cgroup(100 * GIB, high=None)
        self.assertTrue(self.run_once().startswith("ok"))
        self.assert_alive(browser)


if __name__ == "__main__":
    unittest.main()
