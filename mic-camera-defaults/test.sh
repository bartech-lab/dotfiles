#!/bin/bash
# The wrapper records a failure only for the LaunchAgent run (no arguments),
# never for a manual --status or --once run, which may die of SIGPIPE in a pipe.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/.local/bin" "$tmp/.local/libexec"
printf '#!/bin/bash\necho "$@" >> "%s/calls"\n' "$tmp" > "$tmp/.local/bin/job-status"
printf '#!/bin/bash\nexit "${FAKE_CODE:-0}"\n' > "$tmp/.local/libexec/mic-camera-defaults-agent"
chmod +x "$tmp/.local/bin/job-status" "$tmp/.local/libexec/mic-camera-defaults-agent"
touch -d '+1 hour' "$tmp/.local/libexec/mic-camera-defaults-agent" 2>/dev/null \
    || touch -A 010000 "$tmp/.local/libexec/mic-camera-defaults-agent"

fail=0
run() { HOME="$tmp" FAKE_CODE="$1" "$here/mic-camera-defaults" "${@:2}" 2>/dev/null; }

run 141 --status
[[ ! -e "$tmp/calls" ]] || { echo "FAIL: a manual --status run that died of SIGPIPE recorded: $(cat "$tmp/calls")"; fail=1; }

run 3
grep -q '^fail mic-camera-defaults agent exited with code 3' "$tmp/calls" 2>/dev/null \
    || { echo "FAIL: the LaunchAgent run exiting 3 recorded no failure"; fail=1; }

(( fail == 0 )) && echo "PASS: mic-camera-defaults wrapper reports only LaunchAgent failures"
exit "$fail"
