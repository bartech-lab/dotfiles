#!/bin/bash
# Black-box tests for gaming-mode/gaming. Every external command is a PATH stub.

set -euo pipefail

[[ "$(uname -s)" == Linux ]] || { echo "SKIP: gaming is Linux-only (needs flock and systemd)"; exit 0; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GAMING_BIN="${GAMING_BIN:-$SCRIPT_DIR/gaming}"
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/gaming-mode-test.XXXXXX")
MOCK_BIN="$TEST_ROOT/bin"
T="$TEST_ROOT/work"
EVENTS="$T/events.log"
ACTIVE="$T/active"
FAIL_STOP="$T/fail-stop"
FAIL_START="$T/fail-start"
NOSUDO="$T/nosudo"
NOTIFY_LOG="$T/notify.log"
STATE_DIR="$T/state"
PAUSE_FILE="$T/pause"
APPS_FILE="$T/apps"

cleanup() { rm -rf "$TEST_ROOT"; }
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
assert_eq() { [[ "$1" == "$2" ]] || fail "$3 (expected '$2', got '$1')"; }
assert_has() { printf '%s\n' "$1" | grep -F -- "$2" >/dev/null || fail "$3"; }
assert_lacks() { if printf '%s\n' "$1" | grep -F -- "$2" >/dev/null; then fail "$3"; fi; }
assert_file_has() { grep -E -- "$2" "$1" >/dev/null 2>&1 || fail "$3"; }
assert_file_lacks() { if [[ -f "$1" ]] && grep -E -- "$2" "$1" >/dev/null; then fail "$3"; fi; }
assert_nonzero() { [[ "$1" != 0 ]] || fail "$2 (exit code was 0)"; }

mkdir -p "$MOCK_BIN"
export SLOW="$T/slow"
export EVENTS ACTIVE FAIL_STOP FAIL_START NOSUDO NOTIFY_LOG MOCK_BIN HEARTBEAT_PAUSE_FILE="$PAUSE_FILE"

cat > "$MOCK_BIN/systemctl" <<'STUB'
#!/bin/bash
echo "systemctl $*" >> "$EVENTS"
args=("$@")
[[ "${args[0]:-}" == --user ]] && args=("${args[@]:1}")
verb="${args[0]:-}"
case "$verb" in
    is-active)
        unit="${args[*]: -1}"
        grep -qxF -- "$unit" "$ACTIVE" 2>/dev/null
        ;;
    stop)
        unit="${args[1]:-}"
        echo "stop-saw-pause=$([[ -f "$HEARTBEAT_PAUSE_FILE" ]] && echo y || echo n)" >> "$EVENTS"
        if grep -qxF -- "$unit" "$FAIL_STOP" 2>/dev/null; then exit 1; fi
        if [[ -f "$ACTIVE" ]]; then grep -vxF -- "$unit" "$ACTIVE" > "$ACTIVE.new" || true; mv "$ACTIVE.new" "$ACTIVE"; fi
        ;;
    start)
        unit="${args[1]:-}"
        # While $SLOW exists, a start says it was reached and waits.
        if [[ -e "$SLOW" ]]; then
            touch "$SLOW.reached"
            while [[ -e "$SLOW" ]]; do sleep 0.05; done
        fi
        if grep -qxF -- "$unit" "$FAIL_START" 2>/dev/null; then exit 1; fi
        echo "$unit" >> "$ACTIVE"
        ;;
    *) exit 0 ;;
esac
STUB
cat > "$MOCK_BIN/sudo" <<'STUB'
#!/bin/bash
echo "sudo $*" >> "$EVENTS"
[[ -f "$NOSUDO" ]] && exit 1
args=()
for a in "$@"; do
    [[ "$a" == -n ]] && continue
    [[ "$a" == /usr/bin/systemctl ]] && a="$MOCK_BIN/systemctl"
    args+=("$a")
done
exec "${args[@]}"
STUB
cat > "$MOCK_BIN/nvidia-smi" <<'STUB'
#!/bin/bash
echo 14336
STUB
cat > "$MOCK_BIN/notify-send" <<'STUB'
#!/bin/bash
echo "$*" >> "$NOTIFY_LOG"
STUB
chmod +x "$MOCK_BIN"/*

export PATH="$MOCK_BIN:$PATH"
export GAMING_STATE_DIR="$STATE_DIR" GAMING_APPS_FILE="$APPS_FILE"
export XDG_RUNTIME_DIR="$T/run"

SYS_UNITS=(docker.socket docker.service)
TIMERS=(system-update.timer toolsmith.timer logbook-sync.timer)
ALL_UNITS=("${SYS_UNITS[@]}" "${TIMERS[@]}")

reset() {
    rm -rf "$T"
    mkdir -p "$T/run" "$STATE_DIR"
    printf '%s\n' "${ALL_UNITS[@]}" > "$ACTIVE"
    : > "$EVENTS"
    : > "$APPS_FILE"
}

# run_gaming <args...>: sets out and rc
out="" rc=0
run_gaming() {
    rc=0
    out=$(bash "$GAMING_BIN" "$@" 2>&1) || rc=$?
}
clear_events() { : > "$EVENTS"; }

# Units of start/stop calls in call order, restricted to the known units.
calls() {
    local verb="$1" u
    { grep -E "^systemctl (--user )?$verb " "$EVENTS" || true; } | awk '{print $NF}' | while read -r u; do
        for k in "${ALL_UNITS[@]}"; do if [[ "$u" == "$k" ]]; then echo "$u"; fi; done
    done
}
sorted() { sort | tr '\n' ' '; }

echo "== on: stops active units, records state, pause file first"
reset
before=$(date +%s)
run_gaming on
after=$(date +%s)
assert_eq "$rc" 0 'on must exit 0 when every stop succeeds'
assert_has "$out" 'Game mode on' 'on did not print "Game mode on"'
printf '%s\n' "$out" | grep -E 'VRAM free: 14(\.0)? GB' >/dev/null || fail 'on did not print VRAM free 14 GB from nvidia-smi 14336 MiB'
[[ -s "$NOTIFY_LOG" ]] || fail 'on did not call notify-send'
for u in "${TIMERS[@]}"; do
    assert_file_has "$EVENTS" "^systemctl --user stop $u\$" "$u not stopped via systemctl --user stop"
done
for u in "${SYS_UNITS[@]}"; do
    assert_file_has "$EVENTS" "^sudo -n /usr/bin/systemctl stop $u\$" "$u not stopped via sudo -n /usr/bin/systemctl stop"
    assert_file_lacks "$EVENTS" "^systemctl --user stop $u\$" "system unit $u stopped with --user"
done
assert_file_lacks "$EVENTS" '^sudo .*timer' 'user timer stopped through sudo'
assert_eq "$(sort "$ACTIVE" | tr '\n' ' ')" 'gaming-gpu-log.service ' 'after on only the GPU logger may be active'
assert_file_lacks "$EVENTS" 'stop-saw-pause=n' 'a unit was stopped before the pause file existed'
assert_file_has "$EVENTS" 'stop-saw-pause=y' 'no stop observed (pause ordering untestable)'
[[ -f "$STATE_DIR/state" ]] || fail 'state file missing after on'

echo "== on: pause file contents"
[[ -f "$PAUSE_FILE" ]] || fail 'pause file missing after on'
since=$(grep -m1 '^since=' "$PAUSE_FILE" | cut -d= -f2)
[[ "$since" =~ ^[0-9]+$ ]] || fail "since is not an epoch: '$since'"
(( since >= before && since <= after )) || fail 'since is not the time of on'
assert_file_has "$PAUSE_FILE" '^owner=gaming$' 'pause file lacks owner=gaming'
assert_file_has "$PAUSE_FILE" '^max_age_hours=12$' 'pause file lacks max_age_hours=12'
assert_file_has "$PAUSE_FILE" "^busy_file=$STATE_DIR/gpu-busy\$" 'pause file lacks busy_file in the state directory'
assert_file_has "$PAUSE_FILE" '^max_total_hours=72$' 'pause file lacks max_total_hours=72'
for n in system-update.service toolsmith.service logbook-sync.service; do
    assert_file_has "$PAUSE_FILE" "^pause=$n\$" "pause file lacks pause=$n"
done
assert_eq "$(grep -vE '^(since|owner|max_age_hours|busy_file|max_total_hours|pause)=' "$PAUSE_FILE" | grep -c . || true)" 0 'pause file has lines outside the key=value format'

echo "== off: reverse order, state and pause removed"
stops=$(calls stop)
assert_eq "$(printf '%s\n' "$stops" | grep -c .)" 5 'expected one stop per active unit'
clear_events
run_gaming off
assert_eq "$rc" 0 'off must exit 0'
assert_has "$out" 'Game mode off' 'off did not print "Game mode off"'
starts=$(calls start)
assert_eq "$(printf '%s\n' "$starts" | tr '\n' ' ')" "$(printf '%s\n' "$stops" | tac | tr '\n' ' ')" 'start order is not the reverse of stop order'
for u in "${SYS_UNITS[@]}"; do
    assert_file_has "$EVENTS" "^sudo -n /usr/bin/systemctl start $u\$" "$u not started via sudo -n"
done
for u in "${TIMERS[@]}"; do
    assert_file_has "$EVENTS" "^systemctl --user start $u\$" "$u not started via systemctl --user start"
done
[[ ! -e "$STATE_DIR/state" ]] || fail 'state file survived off'
[[ ! -e "$PAUSE_FILE" ]] || fail 'pause file survived off'
assert_eq "$(sort "$ACTIVE" | tr '\n' ' ')" "$(printf '%s\n' "${ALL_UNITS[@]}" | sort | tr '\n' ' ')" 'off did not restore the active set (the GPU logger must be stopped)'

echo "== on twice keeps the first snapshot"
reset
run_gaming on
clear_events
snap=$(cksum < "$STATE_DIR/state")
run_gaming on
assert_eq "$rc" 0 'second on must exit 0'
assert_eq "$(calls stop | grep -c . || true)" 0 'second on made stop calls'
assert_eq "$(cksum < "$STATE_DIR/state")" "$snap" 'second on overwrote state'
assert_has "$out" 'Game mode on' 'second on did not print status'
run_gaming off
assert_eq "$(calls start | sorted)" "$(printf '%s\n' "${ALL_UNITS[@]}" | sorted)" 'off after double on lost the first snapshot'

echo "== units inactive before on are never started"
reset
printf '%s\n' docker.socket system-update.timer logbook-sync.timer > "$ACTIVE"
run_gaming on
assert_eq "$rc" 0 'on with partly inactive units must exit 0'
run_gaming off
assert_eq "$rc" 0 'off must exit 0'
assert_eq "$(calls start | sorted)" "$(printf '%s\n' docker.socket system-update.timer logbook-sync.timer | sorted)" 'off started a different set than was active'
assert_file_lacks "$EVENTS" 'start docker\.service' 'inactive docker.service was started'
assert_file_lacks "$EVENTS" 'start toolsmith\.timer' 'inactive toolsmith.timer was started'

echo "== off without on"
reset
run_gaming off
assert_eq "$rc" 0 'off without on must exit 0'
assert_has "$out" 'already off' 'off without on did not say already off'
assert_eq "$(calls start | grep -c . || true)" 0 'off without on started units'
assert_file_lacks "$EVENTS" ' start ' 'off without on called a start'
[[ ! -e "$STATE_DIR/state" ]] || fail 'off without on created state'

echo "== one unit fails to stop"
reset
echo toolsmith.timer > "$FAIL_STOP"
run_gaming on
assert_nonzero "$rc" 'stop failure must give a non-zero exit'
line=$(printf '%s\n' "$out" | grep -F 'Not stopped:' || true)
[[ -n "$line" ]] || fail 'no "Not stopped:" in output'
assert_has "$line" 'toolsmith.timer' 'failed unit not named after Not stopped:'
assert_lacks "$line" 'docker' 'Not stopped lists a unit that stopped'
assert_lacks "$line" 'system-update' 'Not stopped lists a timer that stopped'
assert_eq "$(calls stop | sorted)" "$(printf '%s\n' "${ALL_UNITS[@]}" | sorted)" 'a failure stopped the run early'
assert_eq "$(sort "$ACTIVE" | tr '\n' ' ')" 'gaming-gpu-log.service toolsmith.timer ' 'only the GPU logger and the failing unit may remain active'

echo "== sudo has no rule"
reset
: > "$NOSUDO"
run_gaming on
assert_nonzero "$rc" 'sudo failure must give a non-zero exit'
line=$(printf '%s\n' "$out" | grep -F 'Not stopped:' || true)
[[ -n "$line" ]] || fail 'no "Not stopped:" when sudo fails'
assert_has "$line" 'docker.socket' 'docker.socket not named'
assert_has "$line" 'docker.service' 'docker.service not named'
assert_lacks "$line" 'timer' 'timer reported though stopped without sudo'
assert_eq "$(sort "$ACTIVE" | tr '\n' ' ')" 'docker.service docker.socket gaming-gpu-log.service ' 'timers must stop even without sudo'

echo "== start failure on off"
reset
run_gaming on
echo toolsmith.timer > "$FAIL_START"
clear_events
run_gaming off
assert_nonzero "$rc" 'start failure must give a non-zero exit'
line=$(printf '%s\n' "$out" | grep -F 'Not started:' || true)
[[ -n "$line" ]] || fail 'no "Not started:" in output'
assert_has "$line" 'toolsmith.timer' 'failed unit not named after Not started:'
assert_lacks "$line" 'docker' 'Not started lists a unit that started'
assert_eq "$(calls start | sorted)" "$(printf '%s\n' "${ALL_UNITS[@]}" | sorted)" 'start failure stopped the loop early'

echo "== app patterns: an app that crashes while stopping leaves no failed unit"
reset
printf 'app-psensor@*.service\n' > "$APPS_FILE"
run_gaming on
stop_line=$(grep -n -F 'systemctl --user stop app-psensor@*.service' "$EVENTS" | cut -d: -f1)
reset_line=$({ grep -n -F 'systemctl --user reset-failed app-psensor@*.service' "$EVENTS" || true; } | cut -d: -f1)
[[ -n "$reset_line" ]] || fail 'on did not reset-failed the app pattern'
(( reset_line > stop_line )) || fail 'reset-failed ran before the app was stopped'
run_gaming off

echo "== app patterns"
reset
printf '# comment line\n\nsteam_app_*.scope\n  \nlutris-*\n' > "$APPS_FILE"
run_gaming on
assert_eq "$rc" 0 'on with app patterns must exit 0'
assert_file_has "$EVENTS" '^systemctl --user stop steam_app_\*\.scope$' 'pattern steam_app_* not passed literally to stop'
assert_file_has "$EVENTS" '^systemctl --user stop lutris-\*$' 'pattern lutris-* not stopped'
assert_file_lacks "$EVENTS" 'comment' 'comment line was treated as a pattern'
clear_events
run_gaming off
assert_file_lacks "$EVENTS" 'start (steam_app|lutris)' 'app pattern was started on off'
assert_file_lacks "$EVENTS" 'systemctl.* (steam_app|lutris)' 'app pattern touched on off'

echo "== status and toggle"
reset
run_gaming status
assert_eq "$rc" 0 'status exit code'
assert_has "$out" 'Game mode off' 'status when off'
run_gaming
assert_has "$out" 'Game mode on' 'bare gaming did not turn on'
[[ -f "$STATE_DIR/state" ]] || fail 'bare gaming did not create state'
run_gaming status
assert_has "$out" 'Game mode on since' 'status when on'
assert_has "$out" 'toolsmith.timer' 'status does not list stopped timers'
assert_has "$out" 'docker.socket' 'status does not list stopped system units'
run_gaming
assert_has "$out" 'Game mode off' 'bare gaming did not turn off'
[[ ! -e "$STATE_DIR/state" ]] || fail 'bare gaming off left state'

echo "== run"
reset
rc=0
bash "$GAMING_BIN" run -- sh -c 'test -f "$GAMING_STATE_DIR/state" && test -f "$HEARTBEAT_PAUSE_FILE" && touch "$GAMING_STATE_DIR/../ran"; exit 0' >/dev/null 2>&1 || rc=$?
assert_eq "$rc" 0 'run -- cmd must propagate exit 0'
[[ -f "$T/ran" ]] || fail 'command did not run with game mode on'
[[ ! -e "$STATE_DIR/state" ]] || fail 'run left game mode on'
assert_eq "$(calls start | sorted)" "$(printf '%s\n' "${ALL_UNITS[@]}" | sorted)" 'run did not start units back'
reset
run_gaming run -- false
assert_eq "$rc" 1 'run -- false must exit 1'
[[ ! -e "$STATE_DIR/state" ]] || fail 'run -- false left game mode on'
[[ ! -e "$PAUSE_FILE" ]] || fail 'run -- false left the pause file'
assert_eq "$(calls start | sorted)" "$(printf '%s\n' "${ALL_UNITS[@]}" | sorted)" 'off did not run after failing command'
reset
run_gaming run -- sh -c 'exit 7'
assert_eq "$rc" 7 'run did not propagate exit code 7'
[[ ! -e "$STATE_DIR/state" ]] || fail 'run -- exit 7 left game mode on'

echo "== run while already on"
reset
run_gaming on
clear_events
run_gaming run -- sh -c 'exit 3'
assert_eq "$rc" 3 'run while on did not propagate exit 3'
[[ -f "$STATE_DIR/state" ]] || fail 'run turned off game mode that was already on'
assert_eq "$(calls start | grep -c . || true)" 0 'run while on started units'
assert_eq "$(calls stop | grep -c . || true)" 0 'run while on stopped units again'
run_gaming off
assert_eq "$(calls start | sorted)" "$(printf '%s\n' "${ALL_UNITS[@]}" | sorted)" 'off after run-while-on lost the snapshot'

# wait_until <what> <command...>: up to 10 s for a state, then fail.
wait_until() {
    local what="$1" i
    shift
    for (( i = 0; i < 200; i++ )); do "$@" && return 0; sleep 0.05; done
    fail "timed out waiting: $what"
}
# hold <name>: a `gaming run` whose command lasts until $T/release-<name> exists.
hold() {
    bash "$GAMING_BIN" run -- bash -c 'touch "$1/in-$2"; while [[ ! -e "$1/release-$2" ]]; do sleep 0.05; done' _ "$T" "$1" >/dev/null 2>&1 &
    held=$!
    wait_until "$1 started" test -e "$T/in-$1"
}

echo "== two runs overlap: the last one to exit turns game mode off"
reset
hold first; first=$held
hold second; second=$held
touch "$T/release-first"; wait "$first"
[[ -f "$STATE_DIR/state" ]] || fail 'the first exit turned game mode off under the second run'
touch "$T/release-second"; wait "$second"
[[ ! -e "$STATE_DIR/state" ]] || fail 'the last exit left game mode on'

echo "== a run that was killed does not keep game mode on"
reset
hold killed
kill -KILL "$held"; wait "$held" 2>/dev/null || true
[[ -f "$STATE_DIR/state" ]] || fail 'harness: the killed run should have left game mode on'
run_gaming run -- true
[[ ! -e "$STATE_DIR/state" ]] || fail 'a killed run kept game mode on after the next game'
touch "$T/release-killed"

echo "== on by hand during a run stays on after it"
reset
hold game
run_gaming on
touch "$T/release-game"; wait "$held"
[[ -f "$STATE_DIR/state" ]] || fail 'the run turned off game mode that was switched on by hand'
run_gaming off
run_gaming run -- true
[[ ! -e "$STATE_DIR/state" ]] || fail 'the by-hand mark survived off'

echo "== off by hand during a run wins, also for the next run"
reset
hold comfy
run_gaming off
assert_eq "$rc" 0 'off during a run must exit 0'
[[ ! -e "$STATE_DIR/state" ]] || fail 'off during a run left game mode on'
run_gaming run -- true
[[ ! -e "$STATE_DIR/state" ]] || fail 'a run that off already released kept game mode on'
touch "$T/release-comfy"; wait "$held" || fail 'a run released by off must keep its exit code'

echo "== closing the terminal window turns game mode off"
reset
cat > "$T/program.sh" <<'PROGRAM'
# Closes on SIGHUP, but only once told to; notes whether switching off had waited for it.
closing() {
    trap '' HUP
    while [[ ! -e "$T/may-close" ]]; do sleep 0.05; done
    [[ -e "$SLOW.reached" ]] || touch "$T/off-waited"
    exit 0
}
trap closing HUP
touch "$T/in-window"
while :; do sleep 0.05; done
PROGRAM
# Like Ghostty: hang up the pty, then SIGHUP the process group until its leader is gone.
# The program and the first unit start are each held through 50 hangups.
T="$T" python3 - "$GAMING_BIN" <<'PY'
import os, pathlib, pty, signal, sys, time
work, slow = pathlib.Path(os.environ["T"]), pathlib.Path(os.environ["SLOW"])
pid, fd = pty.fork()
if pid == 0:
    os.execvp("bash", ["bash", sys.argv[1], "run", "--", "bash", str(work / "program.sh")])
end = time.time() + 20
while not (work / "in-window").exists():
    if time.time() > end: sys.exit("window: the program never started")
    time.sleep(0.02)
slow.touch()
os.close(fd)
closing = switching_off = 0
while os.waitpid(pid, os.WNOHANG)[0] == 0:
    if time.time() > end: sys.exit("window: the launcher never ended")
    try: os.killpg(pid, signal.SIGHUP)
    except ProcessLookupError: pass
    closing += 1
    if closing == 50: (work / "may-close").touch()
    if (work / "slow.reached").exists(): switching_off += 1
    if switching_off == 50: slow.unlink()
    time.sleep(0.01)
(work / "may-close").touch()
slow.unlink(missing_ok=True)
PY
[[ -e "$T/off-waited" ]] || fail 'switching off did not wait for the program to close'
[[ ! -e "$STATE_DIR/state" && ! -e "$PAUSE_FILE" ]] || fail 'closing the window left game mode on'
assert_eq "$(sort "$ACTIVE" | tr '\n' ' ')" "$(printf '%s\n' "${ALL_UNITS[@]}" | sort | tr '\n' ' ')" 'closing the window did not bring every unit back'

echo "== a game started while the last run is switching off still gets game mode"
reset
# Switching off waits at its first start until the next run is queued on the lock.
hold old; old=$held
touch "$SLOW" "$T/release-old"
wait_until 'old run switching off' test -e "$SLOW.reached"
bash "$GAMING_BIN" run -- bash -c 'touch "$1/new-ran"; while [[ ! -e "$1/old-done" ]]; do sleep 0.05; done; [[ -f "$GAMING_STATE_DIR/state" ]] && touch "$1/had-mode"' _ "$T" >/dev/null 2>&1 &
new=$!
lock_inode=$(stat -c %i "$STATE_DIR/lock")
queued_or_ran() { grep -q -- "-> FLOCK .*:$lock_inode " /proc/locks || [[ -e "$T/new-ran" ]]; }
wait_until 'new run queued' queued_or_ran
rm -f "$SLOW"
wait "$old"; touch "$T/old-done"
wait "$new" || true
[[ -e "$T/had-mode" ]] || fail 'the new game ran without game mode'
[[ ! -e "$STATE_DIR/state" ]] || fail 'the new game left game mode on'

echo "== a timer's service that is running now is named and left alone"
reset
echo system-update.service >> "$ACTIVE"
run_gaming on
assert_has "$out" 'system-update.service (running now, left alone)' 'on did not name the running timer service'
assert_lacks "$out" 'toolsmith.service' 'on named a timer service that was not running'
assert_file_has "$ACTIVE" '^system-update\.service$' 'on stopped a timer service that was running'

echo "== VRAM is unknown when nvidia-smi gives no number"
reset
cat > "$MOCK_BIN/nvidia-smi" <<'STUB'
#!/bin/bash
echo '[N/A]'
STUB
run_gaming status
assert_has "$out" 'VRAM free: ? GB' 'a non-numeric nvidia-smi answer was not reported as unknown'
printf '#!/bin/bash\necho 14336\n' > "$MOCK_BIN/nvidia-smi"

echo "== usage errors"
reset
run_gaming run
assert_eq "$rc" 2 'run without a command must exit 2'
assert_eq "$(calls stop)" '' 'run without a command must not stop anything'
run_gaming bogus
assert_eq "$rc" 2 'an unknown subcommand must exit 2'

echo 'PASS: gaming on/off/status/toggle/run, failures, pause file and app patterns'
