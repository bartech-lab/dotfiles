#!/bin/bash
# chromium-cdp with stubbed curl, lsof, pgrep, open and sleep; "Chromium" is a real background process of this test.
set -euo pipefail

TOOL="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/bin/chromium-cdp"
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/test-chromium-cdp.XXXXXX")
browser=""
trap '[[ -z "$browser" ]] || kill "$browser" 2>/dev/null || true; rm -rf "$ROOT"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir "$ROOT/bin"
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$ROOT/bin/$1"; chmod +x "$ROOT/bin/$1"; }
stub curl '[[ -e "$STATE/port-open" ]]'
stub lsof '[[ ! -e "$STATE/port-taken" ]] || printf "p1\\ncGoogle\\nf1\\n"'
stub pgrep '[[ -s "$STATE/pid" ]] && kill -0 "$(cat "$STATE/pid")" 2>/dev/null && cat "$STATE/pid"'
stub open 'echo "$*" >> "$STATE/opened"; [[ -e "$STATE/port-refused" ]] || touch "$STATE/port-open"'
stub sleep 'exec /bin/sleep 0.01'

scenario() {
    export STATE="$ROOT/$1"
    mkdir "$STATE"
    shift
    local mark
    for mark in "$@"; do touch "$STATE/$mark"; done
}
start_browser() {
    ( trap 'exit 0' TERM; while :; do /bin/sleep 0.05; done ) &
    browser=$!
    echo "$browser" > "$STATE/pid"
}
run() { rc=0; PATH="$ROOT/bin:$PATH" "$TOOL" 2>"$STATE/err" || rc=$?; }
opened() { cat "$STATE/opened" 2>/dev/null || true; }

scenario closed
run
[[ $rc -eq 0 ]] || fail "closed: exit $rc"
[[ "$(opened)" == "-a /Applications/Chromium.app --args --remote-debugging-port=9223" ]] || fail "closed: opened with '$(opened)'"

scenario port-already-open port-open
start_browser
run
[[ $rc -eq 0 ]] || fail "port already open: exit $rc"
kill -0 "$browser" 2>/dev/null || fail "port already open: the running Chromium was quit"
[[ "$(opened)" == "-a /Applications/Chromium.app" ]] || fail "port already open: opened with '$(opened)'"
kill "$browser"; wait "$browser" 2>/dev/null || true

scenario running-without-port
start_browser
run
[[ $rc -eq 0 ]] || fail "running without the port: exit $rc"
! kill -0 "$browser" 2>/dev/null || fail "running without the port: Chromium was not quit"
[[ "$(opened)" == *"--remote-debugging-port=9223 --restore-last-session" ]] || fail "running without the port: opened with '$(opened)'"
browser=""

scenario port-held-by-chrome port-taken
start_browser
run
[[ $rc -eq 1 ]] || fail "port held by Chrome: expected exit 1, got $rc"
kill -0 "$browser" 2>/dev/null || fail "port held by Chrome: Chromium was quit for nothing"
[[ -z "$(opened)" ]] || fail "port held by Chrome: opened with '$(opened)'"
grep -q "taken by Google" "$STATE/err" || fail "port held by Chrome: the message does not name it"
kill "$browser"; wait "$browser" 2>/dev/null || true
browser=""

scenario port-stays-closed port-refused
run
[[ $rc -eq 1 ]] || fail "port stays closed: expected exit 1, got $rc"
grep -q "9223 does not answer" "$STATE/err" || fail "port stays closed: no message"

echo "ok: chromium-cdp"
