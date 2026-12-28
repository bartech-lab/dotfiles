#!/usr/bin/env bash
set -euo pipefail

TEST_ROOT=$(mktemp -d)
pids=()
cleanup() { for p in "${pids[@]}"; do kill "$p" 2>/dev/null || true; done; rm -rf "$TEST_ROOT"; }
trap cleanup EXIT

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
eval "$(sed -n '/^agents_running() {/,/^}/p' "$REPO_ROOT/ai-caffeine/ai-caffeine")"

fail() { echo "FAIL: $*" >&2; exit 1; }

# A name of its own per run: agents_running looks at every process of the computer.
AGENT="aic$$"
ln -s "$(command -v sleep)" "$TEST_ROOT/$AGENT"
export PROCESSES=$AGENT

# The new process is a copy of this shell until its exec has happened.
wait_for_args() {
    for _ in {1..200}; do
        [[ "$(ps -o args= -p "$1")" == "$2"* ]] && return
        sleep 0.05
    done
    fail "the stand-in '$2' did not start within 10 s"
}

agents_running && fail "detected an agent with none running"

( exec -a "$AGENT app-server daemon" "$TEST_ROOT/$AGENT" 30 ) & pids+=($!)
wait_for_args "$!" "$AGENT app-server daemon"
if ! pgrep -x "$AGENT" >/dev/null; then
    echo "skip: this platform names a symlinked process after its target"
    exit 0
fi
agents_running && fail "an app-server daemon counted as an agent session"

( exec -a "$AGENT --cd /work" "$TEST_ROOT/$AGENT" 30 ) & pids+=($!)
wait_for_args "$!" "$AGENT --cd /work"
agents_running || fail "a real agent session beside the daemon was missed"

echo ok
