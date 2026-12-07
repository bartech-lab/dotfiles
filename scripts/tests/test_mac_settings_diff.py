#!/usr/bin/env python3
"""mac-settings-diff prints the `defaults write` line for a setting changed between `start` and `show`."""
import json
import os
import subprocess
import tempfile
import time
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "mac-settings-diff")

# A stand-in for /usr/bin/defaults: dumps come from user.txt and host.txt, single values from values.json.
STUB = r'''#!/usr/bin/env python3
import json, os, sys
root = os.environ["STUB_ROOT"]
args = sys.argv[1:]
if os.path.exists(os.path.join(root, "fail")):
    sys.stderr.write("could not connect to cfprefsd\n"); sys.exit(1)
scope = "user"
if args[0] == "-currentHost":
    scope, args = "host", args[1:]
if args == ["read"]:
    sys.stdout.write(open(os.path.join(root, scope + ".txt")).read()); sys.exit(0)
if args[0] == "read" and len(args) == 2:
    keys = json.load(open(os.path.join(root, "domains.json")))[scope + "|" + args[1]]
    print("{"); [print(f"    {k} = {v};") for k, v in keys.items()]; print("}"); sys.exit(0)
values = json.load(open(os.path.join(root, "values.json")))
if "|".join([scope, args[1], args[2]]) not in values:
    sys.stderr.write(f"The domain/default pair of ({args[1]}, {args[2]}) does not exist\n"); sys.exit(1)
kind, value = values["|".join([scope, args[1], args[2]])]
print("Type is " + kind if args[0] == "read-type" else value)
'''


def dump(domains):
    """Render {domain: {key: value text}} the way `defaults read` prints it."""
    out = ["{"]
    for domain, keys in domains.items():
        out.append(f"    {domain} =     {{")
        out += [f"        {key} = {value};" for key, value in keys.items()]
        out.append("    };")
    return "\n".join(out + ["}"]) + "\n"


class MacSettingsDiffTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = self.tmp.name
        os.mkdir(os.path.join(self.root, "bin"))
        os.mkdir(os.path.join(self.root, "tmp"))
        stub = os.path.join(self.root, "bin", "defaults")
        with open(stub, "w") as fh:
            fh.write(STUB)
        os.chmod(stub, 0o755)
        self.env = {**os.environ, "PATH": os.path.join(self.root, "bin") + os.pathsep + os.environ["PATH"],
                    "STUB_ROOT": self.root, "TMPDIR": os.path.join(self.root, "tmp")}

    def tearDown(self):
        self.tmp.cleanup()

    def world(self, user, host=None, values=None):
        for name, domains in (("user.txt", user), ("host.txt", host or {})):
            with open(os.path.join(self.root, name), "w") as fh:
                fh.write(dump(domains))
        with open(os.path.join(self.root, "values.json"), "w") as fh:
            json.dump(values or {}, fh)

    def run_tool(self, *args):
        return subprocess.run(["python3", SCRIPT, *args], capture_output=True, text=True, env=self.env, timeout=30)

    def changed(self, before, after, values, host_before=None, host_after=None):
        self.world(before, host_before)
        self.assertEqual(self.run_tool("start").returncode, 0)
        self.world(after, host_after, values)
        result = self.run_tool("show")
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.splitlines()

    def test_each_scalar_type_gets_its_flag_and_value(self):
        before = {'"com.apple.dock"': {"tilesize": "36", "autohide": "0", "magnification": "0",
                                       "orientation": "left", '"expose-animation-duration"': '"0.1"'},
                  '"com.apple.finder"': {"tilesize": "36"}}
        after = {'"com.apple.dock"': {"tilesize": "48", "autohide": "1", "magnification": "0",
                                      "orientation": '"it\'s bottom"', '"expose-animation-duration"': '"0.25"'},
                 '"com.apple.finder"': {"tilesize": "36"}}
        values = {"user|com.apple.dock|tilesize": ["integer", "48"],
                  "user|com.apple.dock|autohide": ["boolean", "1"],
                  "user|com.apple.dock|orientation": ["string", "it's bottom"],
                  "user|com.apple.dock|expose-animation-duration": ["float", "0.25"]}
        self.assertEqual(self.changed(before, after, values), [
            "defaults write com.apple.dock autohide -bool true",
            "defaults write com.apple.dock expose-animation-duration -float 0.25",
            "defaults write com.apple.dock orientation -string 'it'\"'\"'s bottom'",
            "defaults write com.apple.dock tilesize -int 48",
        ])

    def test_a_per_host_setting_gets_currenthost_and_false_stays_false(self):
        host_before = {'"com.apple.Spotlight"': {"MenuItemHidden": "1"}}
        host_after = {'"com.apple.Spotlight"': {"MenuItemHidden": "0"}}
        same = {'"com.apple.Spotlight"': {"MenuItemHidden": "1"}}
        lines = self.changed(same, same, {"host|com.apple.Spotlight|MenuItemHidden": ["boolean", "0"]},
                             host_before, host_after)
        self.assertEqual(lines, ["defaults -currentHost write com.apple.Spotlight MenuItemHidden -bool false"])

    def test_a_new_key_is_written_and_a_removed_key_is_deleted(self):
        before = {'"com.apple.dock"': {"autohide": "1"}}
        after = {'"com.apple.dock"': {'"show-recents"': "0"}}
        lines = self.changed(before, after, {"user|com.apple.dock|show-recents": ["boolean", "0"]})
        self.assertEqual(lines, ["defaults delete com.apple.dock autohide",
                                 "defaults write com.apple.dock show-recents -bool false"])

    def test_a_change_inside_a_nested_value_names_the_top_level_key_once(self):
        nested = "        {\n            tilesize = %s;\n            other =             (\n                1\n            );\n        }"
        before = {'"com.apple.finder"': {"StandardViewSettings": nested % "36", "tilesize": "1"}}
        after = {'"com.apple.finder"': {"StandardViewSettings": nested % "48", "tilesize": "1"}}
        lines = self.changed(before, after, {"user|com.apple.finder|StandardViewSettings": ["dictionary", ""]})
        self.assertEqual(lines, ["# com.apple.finder StandardViewSettings: dictionary changed; "
                                 "see `defaults read com.apple.finder StandardViewSettings`"])

    def test_the_global_domain_is_written_as_nsglobaldomain(self):
        before = {'"Apple Global Domain"': {"AppleShowAllExtensions": "0"}}
        after = {'"Apple Global Domain"': {"AppleShowAllExtensions": "1"}}
        lines = self.changed(before, after, {"user|NSGlobalDomain|AppleShowAllExtensions": ["boolean", "1"]})
        self.assertEqual(lines, ["defaults write NSGlobalDomain AppleShowAllExtensions -bool true"])

    def test_no_change_says_so(self):
        same = {'"com.apple.dock"': {"autohide": "1"}}
        self.assertEqual(self.changed(same, same, {}), ["No setting changed since `start`."])

    def test_show_before_start_is_a_usage_error(self):
        self.world({})
        result = self.run_tool("show")
        self.assertEqual(result.returncode, 2)
        self.assertIn("mac-settings-diff start", result.stderr)

    def test_a_failing_defaults_at_start_leaves_no_snapshot(self):
        self.world({'"com.apple.dock"': {"autohide": "1"}})
        open(os.path.join(self.root, "fail"), "w").close()
        result = self.run_tool("start")
        self.assertEqual(result.returncode, 1)
        self.assertIn("could not connect", result.stderr)
        os.remove(os.path.join(self.root, "fail"))
        self.assertEqual(self.run_tool("show").returncode, 2)

    def since_last(self, *args):
        env = {**self.env, "MAC_SETTINGS_STATE": os.path.join(self.root, "state"),
               "MAC_SETTINGS_IGNORE": os.path.join(self.root, "ignore")}
        return subprocess.run(["python3", SCRIPT, "since-last", *args], capture_output=True, text=True,
                              env=env, timeout=30)

    def test_since_last_saves_a_baseline_first_then_reports_changes_until_accepted(self):
        with open(os.path.join(self.root, "ignore"), "w") as fh:
            fh.write("# noise\ncom.apple.spotlightknowledge  # whole domain\ncom.apple.dock last-*\n")
        before = {'"com.apple.dock"': {"tilesize": "36", '"last-messagetrace-stamp"': "1"},
                  '"com.apple.spotlightknowledge"': {"anything": "1"}}
        self.world(before)
        first = self.since_last()
        self.assertEqual((first.returncode, first.stdout.strip()), (0, "Baseline saved."))
        after = {'"com.apple.dock"': {"tilesize": "48", '"last-messagetrace-stamp"': "2"},
                 '"com.apple.spotlightknowledge"': {"anything": "2"}}
        self.world(after, values={"user|com.apple.dock|tilesize": ["integer", "48"]})
        self.assertEqual(self.since_last().stdout.splitlines(), ["defaults write com.apple.dock tilesize -int 48"])
        self.assertEqual(self.since_last().stdout.splitlines(), ["defaults write com.apple.dock tilesize -int 48"])
        self.assertEqual(self.since_last("--accept").stdout.strip(), "Baseline saved.")
        self.assertEqual(self.since_last().stdout.strip(), "No setting changed since the baseline.")

    def test_a_domain_defaults_cannot_read_by_name_gets_a_comment_and_the_rest_still_reports(self):
        before = {'"com.apple.dock"': {"tilesize": "36"}, "LighthouseBitacoraFramework": {"stamp": "1"}}
        after = {'"com.apple.dock"': {"tilesize": "48"}, "LighthouseBitacoraFramework": {"stamp": "2"}}
        self.world(before)
        self.since_last()
        self.world(after, values={"user|com.apple.dock|tilesize": ["integer", "48"]})
        result = self.since_last()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), [
            "# LighthouseBitacoraFramework stamp: changed, but `defaults` cannot read this domain by name",
            "defaults write com.apple.dock tilesize -int 48",
        ])

    def prefs(self, *files):
        """files: (relative path under ~/Library/Preferences, age in minutes)."""
        now = time.time()
        for rel, minutes in files:
            path = os.path.join(self.root, "Library", "Preferences", rel)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            open(path, "w").close()
            os.utime(path, (now - minutes * 60, now - minutes * 60))

    def run_recent(self, *args):
        return subprocess.run(["python3", SCRIPT, "recent", *args], capture_output=True, text=True,
                              env={**self.env, "HOME": self.root}, timeout=30)

    def test_recent_lists_domains_changed_in_the_window_newest_first(self):
        self.prefs(("com.apple.dock.plist", 30), ("com.apple.controlcenter.plist", 5),
                   ("ByHost/com.apple.Spotlight.C898C0BD-76F0-57C6-84C6-5F61529C728C.plist", 50),
                   ("com.apple.finder.plist", 3 * 60), ("notes.txt", 1))
        lines = self.run_recent("2").stdout.splitlines()
        self.assertEqual([line.split(" ago  ", 1)[1] for line in lines], [
            "defaults read com.apple.controlcenter",
            "defaults read com.apple.dock",
            "defaults -currentHost read com.apple.Spotlight",
        ])
        self.assertEqual(len(self.run_recent().stdout.splitlines()), 4)

    def test_recent_with_words_prints_the_matching_keys_as_lines(self):
        self.prefs(("com.apple.controlcenter.plist", 5), ("com.apple.dock.plist", 26 * 60))
        with open(os.path.join(self.root, "domains.json"), "w") as fh:
            json.dump({"user|com.apple.controlcenter": {"BatteryShowPercentage": "1", "NSStatusItem": "1"},
                       "user|com.apple.dock": {"BatteryShowPercentage": "1"}}, fh)
        self.world({}, values={"user|com.apple.controlcenter|BatteryShowPercentage": ["boolean", "1"]})
        self.assertEqual(self.run_recent("battery").stdout.splitlines(),
                         ["defaults write com.apple.controlcenter BatteryShowPercentage -bool true"])

    def test_an_unknown_argument_prints_the_usage(self):
        result = self.run_tool("watch")
        self.assertEqual(result.returncode, 2)
        self.assertIn("mac-settings-diff start", result.stderr)


if __name__ == "__main__":
    unittest.main()
