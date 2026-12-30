#!/bin/bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HEARTBEAT_SCRIPT="${HEARTBEAT_BIN:-${HEARTBEAT_SCRIPT:-$SCRIPT_DIR/heartbeat.sh}}"
JOB_STATUS_SCRIPT="${JOB_STATUS_SCRIPT:-$SCRIPT_DIR/job-status.sh}"
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/launchd-heartbeat-health.XXXXXX")
TEST_HOME="$TEST_ROOT/home"
MOCK_BIN="$TEST_ROOT/bin"
CONF_DIR="$TEST_HOME/.config/launchd-heartbeat"
LOG_FILE="$CONF_DIR/heartbeat.log"
ERROR_LOG="$CONF_DIR/error.log"
LAST_NOTIFIED="$CONF_DIR/last-notified"
PROBES="$CONF_DIR/probes.conf"
NOTIFY_LOG="$TEST_ROOT/notifications.log"
JOB_DIR="$TEST_ROOT/jobs"

cleanup() {
    rm -rf "$TEST_ROOT"
}
trap cleanup EXIT

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

assert_contains() {
    local file="$1" text="$2" message="$3"
    grep -F -- "$text" "$file" >/dev/null || fail "$message"
}

assert_not_contains() {
    local file="$1" text="$2" message="$3"
    if [[ -f "$file" ]] && grep -F -- "$text" "$file" >/dev/null; then
        fail "$message"
    fi
}

assert_eq() {
    [[ "$1" == "$2" ]] || fail "$3 (expected '$2', got '$1')"
}

assert_line() {
    printf '%s\n' "$1" | grep -E -- "$2" >/dev/null || fail "$3"
}

assert_no_line() {
    if printf '%s\n' "$1" | grep -E -- "$2" >/dev/null; then
        fail "$3"
    fi
}

notify_count() {
    if [[ -f "$NOTIFY_LOG" ]]; then wc -l < "$NOTIFY_LOG" | tr -d ' '; else echo 0; fi
}

record_value() {
    grep -m1 "^$2=" "$JOB_DIR/$1.status" | cut -d= -f2-
}

write_record() {
    local job="$1"
    shift
    printf '%s\n' "$@" > "$JOB_DIR/$job.status"
}

reset() {
    rm -rf "$CONF_DIR" "$JOB_DIR" "$NOTIFY_LOG" "$TEST_ROOT"/failed-units*
    mkdir -p "$CONF_DIR" "$JOB_DIR"
    printf '# no services\n' > "$CONF_DIR/monitored-labels.conf"
    : > "$PROBES"
}

heartbeat() {
    bash "$HEARTBEAT_SCRIPT" "$@"
}

mkdir -p "$MOCK_BIN"

cat > "$MOCK_BIN/uname" <<'EOF'
#!/bin/sh
echo Linux
EOF
cat > "$MOCK_BIN/systemctl" <<'EOF'
#!/bin/bash
case "$*" in
    *--failed*)
        [[ -e "$FAILED_UNITS.error" ]] && exit 1
        case "$*" in
            *--user*) cat "$FAILED_UNITS.user" 2>/dev/null ;;
            *) cat "$FAILED_UNITS.system" 2>/dev/null ;;
        esac
        exit 0
        ;;
    *"show casebook-ci-check.service --property=LoadState"*) echo loaded; exit 0 ;;
    *"show casebook-ci-check.service --property=ActiveState"*) echo failed; exit 0 ;;
    *"show casebook-ci-check.service --property=Result"*) echo exit-code; exit 0 ;;
esac
exit 1
EOF
cat > "$MOCK_BIN/notify-send" <<'EOF'
#!/bin/bash

printf '%s\n' "$*" >> "$NOTIFY_LOG"
EOF
chmod +x "$MOCK_BIN/uname" "$MOCK_BIN/systemctl" "$MOCK_BIN/notify-send"

export FAILED_UNITS="$TEST_ROOT/failed-units"
export NOTIFY_LOG JOB_STATUS_DIR="$JOB_DIR"
export HOME="$TEST_HOME"
export PATH="$MOCK_BIN:$PATH"
export HEARTBEAT_MAX_LOG_BYTES=1048576
export HEARTBEAT_BOOT_GRACE=0
unset HEARTBEAT_PROBE_TIMEOUT
PAUSE_FILE="$TEST_ROOT/pause"
export HEARTBEAT_PAUSE_FILE="$TEST_ROOT/no-such-pause-file"

help_output=$(heartbeat --help)
[[ "$help_output" == *'Usage: heartbeat.sh'* ]] || fail '--help did not print usage'

echo "== probes"
reset
cat > "$PROBES" <<'EOF'
# commented-probe false

good-probe true
args-probe test 1 -eq 1
pipe-probe echo hi | grep -q hi
web-http false
EOF
heartbeat
assert_contains "$LOG_FILE" 'good-probe' 'healthy probe not logged to heartbeat.log'
assert_contains "$LOG_FILE" 'args-probe' 'probe with arguments not run as a command'
assert_contains "$LOG_FILE" 'pipe-probe' 'probe with a pipe not run through bash -c'
assert_contains "$ERROR_LOG" 'web-http' 'failed probe not logged to error.log'
assert_not_contains "$ERROR_LOG" 'good-probe' 'healthy probe logged as a problem'
assert_not_contains "$LOG_FILE" 'commented-probe' 'commented probe was run'
assert_not_contains "$ERROR_LOG" 'commented-probe' 'commented probe was run'
assert_contains "$NOTIFY_LOG" 'launchd heartbeat Failed or missing: web-http (failed)' \
    'notification did not name the failed probe'
assert_eq "$(notify_count)" 1 'one problem run must send one notification'
assert_not_contains "$NOTIFY_LOG" 'good-probe' 'notification included a healthy probe'

echo "== notify only on change"
heartbeat
assert_eq "$(notify_count)" 1 'identical second run notified again'
printf 'second-probe false\n' >> "$PROBES"
heartbeat
assert_eq "$(notify_count)" 2 'changed problem set did not notify'
assert_contains "$NOTIFY_LOG" 'second-probe (failed)' 'changed notification missed the new item'
: > "$PROBES"
heartbeat
assert_eq "$(notify_count)" 2 'recovery sent a notification'
[[ ! -s "$LAST_NOTIFIED" ]] || fail 'last-notified was not emptied on recovery'
printf 'web-http false\n' > "$PROBES"
heartbeat
assert_eq "$(notify_count)" 3 'same problem after recovery did not notify again'

echo "== --status"
reset
printf 'bad-probe false\nfine-probe true\n' > "$PROBES"
rc=0
out=$(heartbeat --status) || rc=$?
assert_eq "$rc" 2 '--status with a problem must exit 2'
assert_line "$out" '^FAIL .*bad-probe' '--status missing FAIL line for bad-probe'
assert_line "$out" '^ok .*fine-probe' '--status missing ok line for fine-probe'
assert_no_line "$out" '^ok .*bad-probe' '--status reported bad-probe as ok'
assert_eq "$(notify_count)" 0 '--status called notify-send'
[[ ! -s "$LAST_NOTIFIED" ]] || fail '--status wrote last-notified'
heartbeat
before=$(cat "$LAST_NOTIFIED")
printf 'other-probe false\n' >> "$PROBES"
rc=0
heartbeat --status > /dev/null || rc=$?
assert_eq "$rc" 2 '--status exit code with changed problem set'
assert_eq "$(cat "$LAST_NOTIFIED")" "$before" '--status changed last-notified'
assert_eq "$(notify_count)" 1 '--status notified on a changed problem set'
printf 'fine-probe true\n' > "$PROBES"
rc=0
out=$(heartbeat --status) || rc=$?
assert_eq "$rc" 0 '--status with no problem must exit 0'
assert_line "$out" '^ok .*fine-probe' '--status missing ok line when healthy'

echo "== probe timeout"
reset
printf 'slow-probe sleep 30\n' > "$PROBES"
SECONDS=0
HEARTBEAT_PROBE_TIMEOUT=1 heartbeat
(( SECONDS < 10 )) || fail "run took ${SECONDS}s with a 1s probe timeout"
assert_contains "$ERROR_LOG" 'slow-probe' 'timed-out probe not counted as failed'
assert_contains "$NOTIFY_LOG" 'slow-probe (failed)' 'timed-out probe not in notification'

echo "== job records"
reset
now=$(date +%s)
write_record recovered "last_failure=$((now - 500))" "last_success=$((now - 100))" "max_age_hours=24"
write_record newfail "last_success=$((now - 100))" "last_failure=$((now - 10))" 'reason=exit 3 key=value'
write_record onlyfail "last_failure=$((now - 10))"
write_record staleshort "last_success=$((now - 3 * 3600))" "max_age_hours=2"
write_record stalelong "last_success=$((now - 3 * 3600))" "max_age_hours=5"
write_record nosuccess "last_attempt=$((now - 10))" "max_age_hours=1"
write_record noage "last_success=$((now - 400 * 3600))"
write_record failwins "last_success=$((now - 9 * 3600))" "last_failure=$((now - 5))" "max_age_hours=1"
rc=0
out=$(heartbeat --status) || rc=$?
assert_eq "$rc" 2 'job problems must make --status exit 2'
assert_line "$out" '^ok .*recovered' 'last_failure older than last_success must be healthy'
assert_line "$out" '^FAIL .*newfail' 'last_failure newer than last_success must fail'
assert_line "$out" '^FAIL .*onlyfail' 'last_failure with no last_success must fail'
assert_line "$out" '^FAIL .*staleshort' 'success older than max_age_hours must be stale'
assert_line "$out" '^ok .*stalelong' 'stale check must use the record own max_age_hours'
assert_line "$out" '^FAIL .*nosuccess' 'max_age_hours with no last_success must be stale'
assert_line "$out" '^ok .*noage' 'a job without max_age_hours is never stale'
assert_line "$out" '^FAIL .*failwins.*failed' 'failed must win over stale'
heartbeat
assert_contains "$NOTIFY_LOG" 'staleshort (stale)' 'notification missing stale label'
assert_contains "$NOTIFY_LOG" 'newfail (failed)' 'notification missing failed label'
assert_contains "$NOTIFY_LOG" 'failwins (failed)' 'notification showed the wrong status for failwins'
assert_not_contains "$NOTIFY_LOG" 'recovered' 'notification included a recovered job'
assert_not_contains "$NOTIFY_LOG" 'stalelong' 'notification included a fresh job'
assert_contains "$ERROR_LOG" 'exit 3 key=value' 'error.log line for a failed job lacks the reason'
assert_contains "$LOG_FILE" 'recovered' 'healthy job not logged to heartbeat.log'

echo "== log rotation"
reset
pad=$(printf 'x%.0s' {1..300})
printf 'OLDHB %s\n' "$pad" > "$LOG_FILE"
printf 'OLDERR %s\n' "$pad" > "$ERROR_LOG"
printf 'STALE1\n' > "$LOG_FILE.1"
printf 'good-probe true\nbad-probe false\n' > "$PROBES"
HEARTBEAT_MAX_LOG_BYTES=100 heartbeat
assert_contains "$LOG_FILE.1" 'OLDHB' 'oversized heartbeat.log not moved to .1'
assert_not_contains "$LOG_FILE.1" 'STALE1' 'older heartbeat.log.1 not overwritten'
assert_not_contains "$LOG_FILE" 'OLDHB' 'heartbeat.log kept old content after rotation'
assert_contains "$LOG_FILE" 'good-probe' 'fresh heartbeat.log not written after rotation'
assert_contains "$ERROR_LOG.1" 'OLDERR' 'oversized error.log not moved to .1'
assert_not_contains "$ERROR_LOG" 'OLDERR' 'error.log kept old content after rotation'
assert_contains "$ERROR_LOG" 'bad-probe' 'fresh error.log not written after rotation'
reset
printf 'KEEP\n' > "$LOG_FILE"
heartbeat
assert_contains "$LOG_FILE" 'KEEP' 'small heartbeat.log was rotated'
[[ ! -e "$LOG_FILE.1" ]] || fail 'small heartbeat.log produced a .1 file'

echo "== job-status.sh"
reset
before=$(date +%s)
bash "$JOB_STATUS_SCRIPT" start alpha
after=$(date +%s)
attempt=$(record_value alpha last_attempt)
(( attempt >= before && attempt <= after )) || fail 'start did not set last_attempt to now'
[[ -z "$(record_value alpha last_success)" ]] || fail 'start set last_success'
bash "$JOB_STATUS_SCRIPT" ok alpha --max-age 6
assert_eq "$(record_value alpha max_age_hours)" 6 'ok --max-age not stored'
success=$(record_value alpha last_success)
assert_eq "$(record_value alpha last_attempt)" "$success" 'ok must set last_attempt and last_success together'
(( success >= before )) || fail 'ok did not set last_success to now'
bash "$JOB_STATUS_SCRIPT" fail alpha $'first line\nsecond a=b'
assert_eq "$(record_value alpha reason)" 'first line second a=b' 'reason with newline and = not stored on one line'
assert_eq "$(grep -c '^reason=' "$JOB_DIR/alpha.status")" 1 'reason must occupy exactly one line'
assert_eq "$(wc -l < "$JOB_DIR/alpha.status" | tr -d ' ')" \
    "$(grep -c '=' "$JOB_DIR/alpha.status")" 'every record line must be key=value'
assert_eq "$(record_value alpha max_age_hours)" 6 'fail dropped max_age_hours'
assert_eq "$(record_value alpha last_success)" "$success" 'fail dropped last_success'
[[ -n "$(record_value alpha last_failure)" ]] || fail 'fail did not set last_failure'
bash "$JOB_STATUS_SCRIPT" ok alpha
assert_eq "$(record_value alpha max_age_hours)" 6 'ok without the flag dropped max_age_hours'
[[ -n "$(record_value alpha last_failure)" ]] || fail 'ok dropped last_failure'
assert_eq "$(record_value alpha reason)" 'first line second a=b' 'ok dropped the failure reason'
bash "$JOB_STATUS_SCRIPT" fail alpha reason2 --max-age 9
assert_eq "$(record_value alpha max_age_hours)" 9 'fail --max-age not stored'
assert_eq "$(record_value alpha reason)" reason2 'second fail did not replace reason'
bash "$JOB_STATUS_SCRIPT" fail alpha $'carriage\rreturn'
assert_eq "$(record_value alpha reason)" 'carriage return' 'a carriage return in the reason was not replaced'
snapshot=$(cat "$JOB_DIR/alpha.status")
for bad in 'fail alpha' 'ok alpha --max-age abc' 'ok alpha --max-age' 'ok alpha extra'; do
    rc=0
    # shellcheck disable=SC2086
    bash "$JOB_STATUS_SCRIPT" $bad 2>/dev/null || rc=$?
    assert_eq "$rc" 2 "'$bad' must exit 2"
done
assert_eq "$(cat "$JOB_DIR/alpha.status")" "$snapshot" 'a rejected call changed the record'
rc=0
bash "$JOB_STATUS_SCRIPT" ok '../x' || rc=$?
assert_eq "$rc" 2 'invalid job name must exit 2'
[[ ! -e "$TEST_ROOT/x.status" && ! -e "$JOB_DIR/../x.status" ]] || fail 'invalid job name wrote a file'
assert_eq "$(find "$JOB_DIR" -type f | wc -l | tr -d ' ')" 1 'invalid job name changed the job directory'
rc=0
bash "$JOB_STATUS_SCRIPT" explode alpha || rc=$?
assert_eq "$rc" 2 'unknown command must exit 2'

echo "== job-status then heartbeat"
reset
rm -rf "$JOB_DIR"
bash "$JOB_STATUS_SCRIPT" fail harvest 'VPN off: GitLab 404'
rc=0
out=$(heartbeat --status) || rc=$?
assert_eq "$rc" 2 'job marked fail must make --status exit 2'
assert_line "$out" '^FAIL .*harvest' 'failed job not reported by heartbeat'
heartbeat
assert_contains "$NOTIFY_LOG" 'harvest (failed)' 'failed job missing from notification'
assert_contains "$ERROR_LOG" 'VPN off: GitLab 404' 'failed job reason missing from error.log'
now=$(date +%s)
write_record harvest "last_failure=$((now - 60))" "last_success=$((now - 5))" 'reason=VPN off: GitLab 404'
rc=0
heartbeat --status > /dev/null || rc=$?
assert_eq "$rc" 0 'job with a newer success must be healthy'
heartbeat
assert_eq "$(notify_count)" 1 'recovery sent a notification'
[[ ! -s "$LAST_NOTIFIED" ]] || fail 'last-notified not emptied after job recovery'

echo "== a failure jobrun already alerted is not repeated"
reset
now=$(date +%s)
write_record sync "last_failure=$((now - 60))" "last_success=$((now - 7200))" 'reason=exit 1: timeout'
: > "$JOB_DIR/sync.alerted"
write_record backup "last_failure=$((now - 60))" 'reason=exit 2: disk full'
rc=0
out=$(heartbeat --status) || rc=$?
assert_eq "$rc" 2 'an alerted failure must still make --status exit 2'
assert_line "$out" '^FAIL sync failed' 'alerted failure missing from --status'
heartbeat
assert_eq "$(notify_count)" 1 'expected one summary for the unalerted failure'
assert_contains "$NOTIFY_LOG" 'backup (failed)' 'unalerted failure missing from the summary'
assert_not_contains "$NOTIFY_LOG" 'sync (failed)' 'jobrun-alerted failure repeated in the summary'
assert_contains "$ERROR_LOG" 'Label=sync status=failed' 'alerted failure missing from error.log'
reset
write_record sync "last_failure=$((now - 60))" 'reason=exit 1: timeout'
: > "$JOB_DIR/sync.alerted"
rc=0
heartbeat --status > /dev/null || rc=$?
assert_eq "$rc" 2 'an alerted failure alone must still make --status exit 2'
heartbeat
assert_eq "$(notify_count)" 0 'an alerted failure alone sent a summary'
reset
write_record nightly "last_success=$((now - 30 * 3600))" 'max_age_hours=26'
: > "$JOB_DIR/nightly.alerted"
heartbeat
assert_contains "$NOTIFY_LOG" 'nightly (stale)' 'a stale job must alert even with an old .alerted marker'

echo "== a failure jobrun holds until its deadline is not alerted until the deadline passes"
reset
now=$(date +%s)
write_record archive "last_failure=$((now - 60))" "last_success=$((now - 86400))" 'reason=exit 1: EAI_AGAIN'
echo "$((now + 1800))" > "$JOB_DIR/archive.deferred"
rc=0
out=$(heartbeat --status) || rc=$?
assert_eq "$rc" 2 'a held failure must still make --status exit 2'
assert_line "$out" '^FAIL archive failed' 'held failure missing from --status'
heartbeat
assert_eq "$(notify_count)" 0 'a failure held by jobrun sent a summary before its deadline'
reset
write_record archive "last_failure=$((now - 60))" "last_success=$((now - 86400))" 'reason=exit 1: EAI_AGAIN'
echo "$((now - 1))" > "$JOB_DIR/archive.deferred"
heartbeat
assert_eq "$(notify_count)" 0 'a hold that just expired must leave the alert to the next jobrun run'
reset
write_record archive "last_failure=$((now - 60))" "last_success=$((now - 86400))" 'reason=exit 1: EAI_AGAIN'
echo "$((now - 7201))" > "$JOB_DIR/archive.deferred"
heartbeat
assert_contains "$NOTIFY_LOG" 'archive (failed)' 'a hold expired 2 h ago with no jobrun run since must alert'
reset
write_record archive "last_failure=$((now - 60))" "last_success=$((now - 86400))" 'reason=exit 1: EAI_AGAIN'
echo 'soon' > "$JOB_DIR/archive.deferred"
heartbeat
assert_contains "$NOTIFY_LOG" 'archive (failed)' 'an unreadable hold deadline must not silence a failure'

echo "== pause file"
write_pause() {
    local since="$1" maxage="$2" owner="$3"
    shift 3
    { printf 'since=%s\nowner=%s\nmax_age_hours=%s\n' "$since" "$owner" "$maxage"
      local n; for n in "$@"; do printf 'pause=%s\n' "$n"; done; } > "$PAUSE_FILE"
}
now=$(date +%s)
hb() { HEARTBEAT_PAUSE_FILE="$PAUSE_FILE" heartbeat "$@"; }

reset
rm -f "$PAUSE_FILE"
printf 'down.service\n' > "$CONF_DIR/monitored-labels.conf"
printf 'p-paused false\np-live false\np-fine true\n' > "$PROBES"
rc=0
out=$(hb --status) || rc=$?
assert_eq "$rc" 2 'no pause file: failing checks must exit 2'
assert_no_line "$out" 'pause-' 'no pause file but a pause- line was printed'
assert_line "$out" '^FAIL .*p-paused' 'no pause file: p-paused must FAIL'
assert_line "$out" '^FAIL .*down\.service' 'no pause file: unavailable label must FAIL (harness sanity)'

write_pause "$((now - 60))" 12 gaming p-paused down.service
rc=0
out=$(hb --status) || rc=$?
assert_eq "$rc" 2 'unpaused probe p-live must still make --status exit 2'
assert_line "$out" '^paused p-paused owner=gaming' 'paused probe lacks paused line'
assert_line "$out" '^paused down\.service owner=gaming' 'paused label lacks paused line'
assert_no_line "$out" '^(ok|FAIL) .*p-paused' 'paused probe still reported ok/FAIL'
assert_no_line "$out" '^(ok|FAIL) .*down\.service' 'paused label still reported ok/FAIL'
assert_line "$out" '^FAIL .*p-live' 'probe not in pause= must still FAIL'
assert_line "$out" '^ok .*p-fine' 'unpaused healthy probe must be ok'
assert_line "$out" '^ok .*pause-gaming' 'fresh pause must report ok pause-gaming'
assert_no_line "$out" 'stale' 'fresh pause reported stale'

printf 'p-live false\n' > "$PROBES"
write_pause "$((now - 60))" 12 gaming p-paused down.service p-live
rc=0
out=$(hb --status) || rc=$?
assert_eq "$rc" 0 'everything paused and fresh must exit 0'
assert_line "$out" '^paused p-live owner=gaming' 'second pause= entry not honoured'
assert_no_line "$out" '^FAIL' 'paused-only run printed FAIL'
rm -f "$ERROR_LOG" "$LOG_FILE"
hb
assert_eq "$(notify_count)" 0 'paused checks must not notify'
assert_not_contains "$ERROR_LOG" 'p-live' 'paused probe was run and logged as failing'
assert_not_contains "$ERROR_LOG" 'down.service' 'paused label was checked and logged as a problem'

echo "== pause covers the job record of a paused unit"
reset
printf 'p-fine true\n' > "$PROBES"
write_record nightly "last_success=$((now - 35 * 3600))" 'max_age_hours=30'
write_record nightly-two "last_success=$((now - 35 * 3600))" 'max_age_hours=30'
write_pause "$((now - 60))" 12 gaming nightly.service
rc=0
out=$(hb --status) || rc=$?
assert_eq "$rc" 2 'the stale job that is not paused must still exit 2'
assert_line "$out" '^paused nightly owner=gaming' 'job record of a paused unit lacks paused line'
assert_no_line "$out" '^FAIL nightly ' 'job record of a paused unit still reported stale'
assert_line "$out" '^FAIL nightly-two stale' 'stale job not in pause= must still FAIL'
hb
assert_contains "$NOTIFY_LOG" 'nightly-two (stale)' 'stale job not in pause= must notify'
assert_not_contains "$NOTIFY_LOG" 'nightly (stale)' 'job record of a paused unit must not notify'
rm -f "$JOB_DIR"/nightly*.status

echo "== stale pause"
reset
printf 'p-paused false\n' > "$PROBES"
write_pause "$((now - 13 * 3600))" 12 gaming p-paused
rc=0
out=$(hb --status) || rc=$?
assert_eq "$rc" 2 'stale pause must make --status exit 2'
assert_line "$out" '^FAIL .*pause-gaming.*stale' 'stale pause must print FAIL pause-gaming stale'
assert_line "$out" '^paused p-paused owner=gaming' 'stale pause must still pause its checks'
hb
assert_contains "$NOTIFY_LOG" 'pause-gaming (stale)' 'stale pause not in notification'
assert_eq "$(notify_count)" 1 'stale pause must notify once'
write_pause "$((now - 11 * 3600))" 12 gaming p-paused
rc=0
out=$(hb --status) || rc=$?
assert_eq "$rc" 0 'pause younger than max_age_hours must be healthy'
assert_line "$out" '^ok .*pause-gaming' 'pause 11h old with 12h limit must be ok'
write_pause "$((now - 3 * 3600))" 2 other p-paused
rc=0
out=$(hb --status) || rc=$?
assert_eq "$rc" 2 'pause uses its own max_age_hours'
assert_line "$out" '^FAIL .*pause-other.*stale' 'owner name must appear in pause-<owner>'
write_pause "$((now - 60))" '' gaming p-paused
rc=0
out=$(hb --status) || rc=$?
assert_eq "$rc" 0 'a fresh pause without max_age_hours must be healthy'
assert_no_line "$out" 'stale' 'a fresh pause without max_age_hours reported stale'

echo "== busy_file: idle time, not total time, makes a pause stale"
BUSY="$TEST_ROOT/gpu-busy"
pause_with_busy() {  # since, busy file content (or - for no file), [max_total_hours]
    write_pause "$1" 12 gaming p-paused
    printf 'busy_file=%s\n' "$BUSY" >> "$PAUSE_FILE"
    [[ -n "${3:-}" ]] && printf 'max_total_hours=%s\n' "$3" >> "$PAUSE_FILE"
    rm -f "$BUSY"
    [[ "$2" == - ]] || printf '%s\n' "$2" > "$BUSY"
}
pause_with_busy "$((now - 30 * 3600))" "$((now - 60))"
rc=0; out=$(hb --status) || rc=$?
assert_eq "$rc" 0 'old pause with a recent busy mark must be healthy'
assert_line "$out" '^ok .*pause-gaming' 'old pause with a recent busy mark must report ok'
pause_with_busy "$((now - 30 * 3600))" "$((now - 13 * 3600))"
rc=0; out=$(hb --status) || rc=$?
assert_eq "$rc" 2 'busy mark older than max_age_hours must be stale'
assert_line "$out" '^FAIL .*pause-gaming.*stale.*idle_hours=13' 'stale idle pause must name idle hours'
for bad in - '' 'abc' "$((now + 3600))"; do
    pause_with_busy "$((now - 13 * 3600))" "$bad"
    rc=0; out=$(hb --status) || rc=$?
    assert_eq "$rc" 2 "busy mark '$bad' must fall back to since and stay stale"
done
pause_with_busy "$((now - 30 * 3600))" "$((now - 60))" 24
rc=0; out=$(hb --status) || rc=$?
assert_eq "$rc" 2 'pause older than max_total_hours must be stale even while busy'
assert_line "$out" '^FAIL .*pause-gaming.*stale.*max_total_hours=24' 'ceiling breach must name max_total_hours'
pause_with_busy "$((now - 20 * 3600))" "$((now - 60))" 24
rc=0; out=$(hb --status) || rc=$?
assert_eq "$rc" 0 'busy pause under max_total_hours must be healthy'
rm -f "$BUSY"

unit_line() { printf '%s loaded failed failed x\n' "$1"; }
rm -f "$PAUSE_FILE"

echo "== failed units: system and user scope are named in the alert"
reset
unit_line docker.service > "$FAILED_UNITS.system"
unit_line wireplumber.service > "$FAILED_UNITS.user"
rc=0
out=$(hb --status) || rc=$?
assert_eq "$rc" 2 'a failed unit must make --status exit 2'
assert_line "$out" '^FAIL docker.service failed' 'failed system unit not named'
assert_line "$out" '^FAIL wireplumber.service failed' 'failed user unit not named'
hb
assert_contains "$NOTIFY_LOG" 'docker.service (failed)' 'failed system unit not in notification'
assert_contains "$NOTIFY_LOG" 'wireplumber.service (failed)' 'failed user unit not in notification'

echo "== failed units: the same set stays quiet, a second unit alerts again"
hb
assert_eq "$(notify_count)" 1 'unchanged failed units must not notify again'
unit_line tailscaled.service >> "$FAILED_UNITS.system"
hb
assert_eq "$(notify_count)" 2 'a second failed unit must notify'
tail -n 1 "$NOTIFY_LOG" > "$TEST_ROOT/last-notification"
assert_contains "$TEST_ROOT/last-notification" 'tailscaled.service (failed)' 'second failed unit not named'

echo "== failed units: desktop apps are ignored, in both scopes"
reset
unit_line 'app-discord@1bdbedf0.service' > "$FAILED_UNITS.user"
unit_line 'app-other.service' > "$FAILED_UNITS.system"
rc=0
out=$(hb --status) || rc=$?
assert_eq "$rc" 0 'a failed desktop app must stay healthy'
assert_line "$out" '^ok failed-units-system' 'clean system scope must print ok'
assert_line "$out" '^ok failed-units-user' 'clean user scope must print ok'

echo "== failed units: only the app- prefix is ignored"
reset
unit_line 'my-app-sync.service' > "$FAILED_UNITS.user"
rc=0
out=$(hb --status) || rc=$?
assert_eq "$rc" 2 'a unit with app- inside its name is not a desktop app'

echo "== failed units: an interactive run0 command is ignored, a scheduled transient unit is not"
reset
unit_line 'run-p4123566-i50204375.service' > "$FAILED_UNITS.system"
rc=0
hb --status > /dev/null || rc=$?
assert_eq "$rc" 0 'a failed run0 command must stay healthy'
unit_line 'run-u42.service' >> "$FAILED_UNITS.system"
rc=0
hb --status > /dev/null || rc=$?
assert_eq "$rc" 2 'a failed systemd-run unit is a scheduled job and must fail'

echo "== failed units: DrKonqi's crash hand-over is ignored, its other units are not"
reset
unit_line 'drkonqi-coredump-processor@75-37572-1481261_81133900-0.service' > "$FAILED_UNITS.system"
rc=0
hb --status > /dev/null || rc=$?
assert_eq "$rc" 0 'a failed crash hand-over must stay healthy'
unit_line 'drkonqi-coredump-cleanup.service' > "$FAILED_UNITS.user"
rc=0
hb --status > /dev/null || rc=$?
assert_eq "$rc" 2 'another failed DrKonqi unit must fail'

echo "== failed units: a unit in the label list is not reported twice"
reset
printf 'down.service\n' > "$CONF_DIR/monitored-labels.conf"
unit_line down.service > "$FAILED_UNITS.user"
out=$(hb --status) || true
assert_eq "$(printf '%s\n' "$out" | grep -c '^FAIL down.service')" 1 'monitored unit reported twice'

echo "== failed units: a unit run by jobrun is judged by its job record, so its alert is not repeated"
reset
write_record casebook-ci-check "last_failure=$((now - 60))" 'reason=exit 1: Suite failure'
: > "$JOB_DIR/casebook-ci-check.alerted"
unit_line casebook-ci-check.service > "$FAILED_UNITS.user"
hb
assert_eq "$(notify_count)" 0 'a jobrun-alerted unit alerted again through the failed-units check'

echo "== a watched unit run by jobrun does not repeat jobrun's alert, but alerts when jobrun did not"
reset
printf 'casebook-ci-check.service\n' > "$CONF_DIR/monitored-labels.conf"
write_record casebook-ci-check "last_failure=$((now - 60))" 'reason=exit 1: Suite failure'
: > "$JOB_DIR/casebook-ci-check.alerted"
hb
assert_eq "$(notify_count)" 0 'a jobrun-alerted watched unit alerted again'
rm "$JOB_DIR/casebook-ci-check.alerted"
hb
assert_contains "$NOTIFY_LOG" 'casebook-ci-check.service (failed)' 'an unalerted watched unit failure was silenced'

echo "== failed units: a paused label is not reported by this check"
reset
printf 'down.service\n' > "$CONF_DIR/monitored-labels.conf"
unit_line down.service > "$FAILED_UNITS.user"
write_pause "$now" 12 gaming down.service
rc=0
out=$(hb --status) || rc=$?
assert_eq "$rc" 0 'paused label must not fail through the failed-units check'
rm -f "$PAUSE_FILE"

echo "== failed units: no answer from systemctl is a problem, not a clean result"
reset
touch "$FAILED_UNITS.error"
rc=0
out=$(hb --status) || rc=$?
assert_eq "$rc" 2 'unknown failed units must not read as healthy'
assert_line "$out" '^FAIL failed-units-system unknown' 'system scope must report unknown'
assert_line "$out" '^FAIL failed-units-user unknown' 'user scope must report unknown'

echo "== failed units: macOS has no systemd, so the check is skipped"
reset
touch "$FAILED_UNITS.error"
printf '#!/bin/sh\necho Darwin\n' > "$MOCK_BIN/uname"
rc=0
out=$(hb --status) || rc=$?
printf '#!/bin/sh\necho Linux\n' > "$MOCK_BIN/uname"
assert_eq "$rc" 0 'Darwin must skip the failed-units check'

echo 'PASS: launchd-heartbeat probes, job records, status, rotation and pause'
