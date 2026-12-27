#!/bin/bash
# Black-box tests for openasar-patch and discord-check. curl and journalctl are PATH stubs.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OPENASAR_DIR="${OPENASAR_DIR:-$SCRIPT_DIR}"
TEST_ROOT=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/openasar-test.XXXXXX")" && pwd -P)
MOCK_BIN="$TEST_ROOT/bin"
T="$TEST_ROOT/work"

cleanup() { rm -rf "$TEST_ROOT"; }
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
assert_eq() { [[ "$1" == "$2" ]] || fail "$3 (expected '$2', got '$1')"; }
assert_has() { printf '%s\n' "$1" | grep -F -- "$2" >/dev/null || fail "$3"; }
assert_lacks() { if printf '%s\n' "$1" | grep -F -- "$2" >/dev/null; then fail "$3"; fi; }
assert_nonzero() { [[ "$1" != 0 ]] || fail "$2 (exit code was 0)"; }
assert_zero() { [[ "$1" == 0 ]] || fail "$2 (exit code was $1)"; }
assert_file_eq() { [[ -f "$1" ]] || fail "$3 (missing $1)"; [[ "$(cat "$1")" == "$2" ]] || fail "$3 (got '$(cat "$1")', expected '$2')"; }
assert_no_curl() { [[ ! -s "$CURL_LOG" ]] || fail "$1 (curl was called)"; }
assert_curl() { [[ -s "$CURL_LOG" ]] || fail "$1 (curl was not called)"; }

mkdir -p "$MOCK_BIN"

cat > "$MOCK_BIN/curl" <<'STUB'
#!/bin/bash
echo "curl $*" >> "$CURL_LOG"
[[ -f "$CURL_FAIL_FLAG" ]] && exit 22
out=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --output) out="$2"; shift 2 ;;
        --*) shift ;;
        -o|-[!-]*o) out="$2"; shift 2 ;;
        *) shift ;;
    esac
done
if [[ -n "$out" ]]; then cat "$CURL_CONTENT_FILE" > "$out"; else cat "$CURL_CONTENT_FILE"; fi
STUB
chmod +x "$MOCK_BIN/curl"

# Prints the newest line of JOURNAL_FILE that matches the -g pattern, like journalctl -r -n 1 -g.
cat > "$MOCK_BIN/journalctl" <<'STUB'
#!/bin/bash
while [[ $# -gt 0 && "$1" != -g ]]; do shift; done
grep -E -- "$2" "$JOURNAL_FILE" | tail -n 1 | grep .
STUB
chmod +x "$MOCK_BIN/journalctl"

new_case() {
    rm -rf "$T"
    HOME_D="$T/home"
    CFG="$T/config"
    DATA="$T/data"
    DISCORD="$CFG/discord"
    CACHE="$DATA/OpenAsarPersist/openasar.app.asar"
    CURL_LOG="$T/curl.log"
    CURL_CONTENT_FILE="$T/curl-content"
    CURL_FAIL_FLAG="$T/curl-fail"
    JOURNAL_FILE="$T/journal"
    mkdir -p "$HOME_D" "$CFG" "$DATA" "$DISCORD"
    : > "$CURL_LOG"
    : > "$JOURNAL_FILE"
    printf 'OpenAsar default download' > "$CURL_CONTENT_FILE"
}

set_download() { printf '%s' "$1" > "$CURL_CONTENT_FILE"; }
set_cache() { mkdir -p "$(dirname "$CACHE")"; printf '%s' "$1" > "$CACHE"; }
# mkinstall <version> <asar content> [with-core]
mkinstall() {
    local d="$DISCORD/app-$1"
    mkdir -p "$d/resources"
    printf '%s' "$2" > "$d/resources/app.asar"
    if [[ "${3:-}" == with-core ]]; then mkdir -p "$d/modules/discord_desktop_core-1/discord_desktop_core"; fi
}
asar() { echo "$DISCORD/app-$1/resources/app.asar"; }

OUT=""; ERR=""; RC=0
run_prog() {
    local prog="$1"; shift
    RC=0
    OUT=$(env -i HOME="$HOME_D" XDG_CONFIG_HOME="$CFG" XDG_DATA_HOME="$DATA" \
        PATH="$MOCK_BIN:/usr/bin:/bin" CURL_LOG="$CURL_LOG" \
        CURL_CONTENT_FILE="$CURL_CONTENT_FILE" CURL_FAIL_FLAG="$CURL_FAIL_FLAG" \
        JOURNAL_FILE="$JOURNAL_FILE" \
        sh "$OPENASAR_DIR/$prog" "$@" 2>"$T/err") || RC=$?
    ERR=$(cat "$T/err")
}

assert_check_exit() {
    local fails=0
    printf '%s\n' "$OUT" | grep -q '^FAIL' && fails=1
    if [[ $fails == 1 ]]; then assert_eq "$RC" 1 "exit must be 1 when a FAIL line is printed"
    else assert_eq "$RC" 0 "exit must be 0 when no FAIL line is printed"; fi
}
count_ok() { printf '%s\n' "$OUT" | grep -c '^ok   ' || true; }

# ---- openasar-patch ----

test_patch_download_and_patch() {
    new_case
    set_download 'OpenAsar nightly build'
    mkinstall 1.0.1 'stock asar'
    run_prog openasar-patch
    assert_zero "$RC" "patch run"
    assert_has "$OUT" "cached $CACHE" "cached line missing"
    assert_has "$OUT" "patched $(asar 1.0.1)" "patched line missing"
    assert_file_eq "$CACHE" 'OpenAsar nightly build' "cache content"
    assert_file_eq "$(asar 1.0.1)" 'OpenAsar nightly build' "asar content"
    assert_curl "missing cache must trigger download"
}

test_patch_validation_accepts_any_case() {
    new_case
    set_download 'xx OPENASAR yy'
    run_prog openasar-patch
    assert_zero "$RC" "uppercase marker accepted"
    assert_file_eq "$CACHE" 'xx OPENASAR yy' "cache content"
}

test_patch_bad_download_keeps_cache() {
    new_case
    set_cache 'OpenAsar old good'
    set_download '<html>404 not found</html>'
    mkinstall 1.0.1 'stock asar'
    run_prog openasar-patch --refresh
    assert_eq "$RC" 1 "bad download exit code"
    assert_has "$ERR" 'download is not OpenAsar' "stderr message"
    assert_file_eq "$CACHE" 'OpenAsar old good' "cache must be unchanged"
    assert_file_eq "$(asar 1.0.1)" 'stock asar' "asar must not be patched from a bad download"
    assert_lacks "$OUT" "cached" "no cached line on bad download"
}

test_patch_bad_download_empty_cache() {
    new_case
    set_cache ''
    set_download 'garbage'
    run_prog openasar-patch
    assert_eq "$RC" 1 "bad download with empty cache"
    assert_has "$ERR" 'download is not OpenAsar' "stderr message"
    [[ ! -e "$CACHE.new" ]] || fail "a rejected download must not leave $CACHE.new behind"
}

test_patch_curl_failure() {
    new_case
    set_cache 'OpenAsar old good'
    : > "$CURL_FAIL_FLAG"
    mkinstall 1.0.1 'stock asar'
    run_prog openasar-patch --refresh
    assert_nonzero "$RC" "curl failure must fail the script"
    assert_file_eq "$CACHE" 'OpenAsar old good' "cache must be unchanged"
    assert_file_eq "$(asar 1.0.1)" 'stock asar' "asar must be untouched"
}

test_patch_curl_failure_no_cache() {
    new_case
    : > "$CURL_FAIL_FLAG"
    mkinstall 1.0.1 'stock asar'
    run_prog openasar-patch
    assert_nonzero "$RC" "curl failure with no cache"
    assert_file_eq "$(asar 1.0.1)" 'stock asar' "asar must be untouched"
}

test_patch_cached_no_download() {
    new_case
    set_cache 'OpenAsar cached'
    mkinstall 1.0.1 'stock asar'
    run_prog openasar-patch
    assert_zero "$RC" "run with cache"
    assert_no_curl "non-empty cache without --refresh"
    assert_file_eq "$(asar 1.0.1)" 'OpenAsar cached' "asar patched from cache"
    assert_has "$OUT" "patched $(asar 1.0.1)" "patched line"
}

test_patch_empty_cache_downloads() {
    new_case
    set_cache ''
    set_download 'OpenAsar fresh'
    run_prog openasar-patch
    assert_zero "$RC" "empty cache run"
    assert_curl "empty cache must trigger download"
    assert_file_eq "$CACHE" 'OpenAsar fresh' "cache content"
}

test_patch_refresh_downloads_with_cache() {
    new_case
    set_cache 'OpenAsar old'
    set_download 'OpenAsar new'
    run_prog openasar-patch --refresh
    assert_zero "$RC" "refresh run"
    assert_curl "--refresh must download"
    assert_file_eq "$CACHE" 'OpenAsar new' "cache replaced"
}

test_patch_already_patched_untouched() {
    new_case
    set_cache 'OpenAsar cached'
    mkinstall 1.0.1 'custom OPENASAR build'
    run_prog openasar-patch
    assert_zero "$RC" "run"
    assert_file_eq "$(asar 1.0.1)" 'custom OPENASAR build' "patched asar must be left alone"
    assert_lacks "$OUT" "patched" "no patched line"
}

test_patch_refresh_replaces_differing() {
    new_case
    set_cache 'OpenAsar old'
    set_download 'OpenAsar new'
    mkinstall 1.0.1 'OpenAsar old'
    run_prog openasar-patch --refresh
    assert_zero "$RC" "run"
    assert_file_eq "$(asar 1.0.1)" 'OpenAsar new' "differing asar replaced"
    assert_has "$OUT" "patched $(asar 1.0.1)" "patched line"
}

test_patch_refresh_identical_not_reported() {
    new_case
    set_cache 'OpenAsar same'
    set_download 'OpenAsar same'
    mkinstall 1.0.1 'OpenAsar same'
    mkinstall 1.0.2 'stock asar'
    run_prog openasar-patch --refresh
    assert_zero "$RC" "run"
    assert_lacks "$OUT" "patched $(asar 1.0.1)" "identical file must not be reported"
    assert_has "$OUT" "patched $(asar 1.0.2)" "stock file still patched"
    assert_file_eq "$(asar 1.0.1)" 'OpenAsar same' "identical file content"
}

test_patch_empty_asar_skipped() {
    new_case
    set_cache 'OpenAsar cached'
    mkinstall 1.0.1 ''
    run_prog openasar-patch
    assert_zero "$RC" "run"
    [[ ! -s "$(asar 1.0.1)" ]] || fail "empty asar must stay empty"
    assert_lacks "$OUT" "patched" "no patched line for empty asar"
}

test_patch_multiple_installs() {
    new_case
    set_cache 'OpenAsar cached'
    mkinstall 1.0.1 'stock one'
    mkinstall 1.0.2 'stock two'
    mkinstall 1.0.10 'stock three'
    mkinstall 1.0.3 'already OpenAsar'
    run_prog openasar-patch
    assert_zero "$RC" "run"
    local v
    for v in 1.0.1 1.0.2 1.0.10; do
        assert_file_eq "$(asar "$v")" 'OpenAsar cached' "app-$v patched"
        assert_has "$OUT" "patched $(asar "$v")" "patched line for app-$v"
    done
    assert_file_eq "$(asar 1.0.3)" 'already OpenAsar' "already patched install untouched"
}

test_patch_no_installs() {
    new_case
    set_download 'OpenAsar nightly'
    run_prog openasar-patch
    assert_zero "$RC" "no installs must exit 0"
    assert_has "$OUT" "cached $CACHE" "download step still ran"
    assert_file_eq "$CACHE" 'OpenAsar nightly' "cache content"
}

# ---- discord-check ----

run_watch() {
    OPENASAR_WATCH_STATE="$T/watch" OPS_BIN="$T/ops" JOB_STATUS_BIN="$T/no-job-status" \
        CURL_LOG="$CURL_LOG" CURL_CONTENT_FILE="$CURL_CONTENT_FILE" CURL_FAIL_FLAG="$CURL_FAIL_FLAG" \
        PATH="$MOCK_BIN:/usr/bin:/bin" "$OPENASAR_DIR/../openasar-watch" >/dev/null 2>&1
}

watch_case() {
    new_case
    printf '#!/bin/bash\necho "$*" >> "%s/ops.log"\n[[ -f "%s/ops-fail" ]] && exit 1\nexit 0\n' "$T" "$T" > "$T/ops"
    chmod +x "$T/ops"
}

set_nightly() { printf '{\n  "tag_name": "nightly",\n  "published_at": "%s",\n  "assets": []\n}\n' "$1" > "$CURL_CONTENT_FILE"; }
notify_count() { [[ -f "$T/ops.log" ]] && wc -l < "$T/ops.log" | tr -d ' ' || echo 0; }

test_watch_notifies_once_per_new_build() {
    watch_case
    set_nightly 2026-07-24T02:01:15Z
    run_watch || fail "first watch run failed"
    assert_eq "$(notify_count)" 0 "first run only records the current build"
    run_watch || fail "unchanged watch run failed"
    assert_eq "$(notify_count)" 0 "unchanged build does not notify"
    set_nightly 2027-01-10T00:00:00Z
    run_watch || fail "new-build watch run failed"
    assert_eq "$(notify_count)" 1 "new build notifies"
    assert_has "$(cat "$T/ops.log")" "2027-01-10T00:00:00Z" "notification names the build date"
    run_watch || fail "repeat watch run failed"
    assert_eq "$(notify_count)" 1 "the same new build notifies only once"
}

test_watch_failures_keep_state() {
    watch_case
    set_nightly 2026-07-24T02:01:15Z
    run_watch || fail "first watch run failed"
    touch "$CURL_FAIL_FLAG"
    local rc=0; run_watch || rc=$?
    assert_nonzero "$rc" "API failure exits non-zero"
    assert_file_eq "$T/watch/last-seen" 2026-07-24T02:01:15Z "API failure keeps the recorded build"
    rm -f "$CURL_FAIL_FLAG"
    set_nightly 2027-01-10T00:00:00Z
    touch "$T/ops-fail"
    rc=0; run_watch || rc=$?
    assert_nonzero "$rc" "notify failure exits non-zero"
    assert_file_eq "$T/watch/last-seen" 2026-07-24T02:01:15Z "notify failure keeps the old build so the next run retries"
}

test_apply_refuses_macos_launcher() {
    [[ "$(uname -s)" == Darwin ]] || return 0
    new_case
    local app="$T/Discord.app"
    mkdir -p "$app/Contents/Resources"
    : > "$app/Contents/Resources/launcher.conf"
    local out rc=0
    out=$(DISCORD_APP_PATH="$app" CURL_LOG="$CURL_LOG" PATH="$MOCK_BIN:$PATH" "$OPENASAR_DIR/../apply-openasar.sh" --yes 2>&1) || rc=$?
    assert_nonzero "$rc" "apply must refuse the new macOS launcher"
    assert_has "$out" "new macOS launcher" "refusal names the reason"
    assert_no_curl "apply must not download on the new macOS launcher"
}

test_check_no_install() {
    new_case
    run_prog discord-check
    assert_eq "$RC" 1 "exit code"
    assert_has "$OUT" "no Discord install" "message"
    assert_has "$OUT" "FAIL" "FAIL prefix"
    assert_lacks "$OUT" "ok   " "must stop immediately"
}

test_check_healthy() {
    new_case
    mkinstall 1.0.5 'OpenAsar build' with-core
    run_prog discord-check
    assert_eq "$(printf '%s\n' "$OUT" | head -n1)" 'ok   newest install: app-1.0.5' "first line"
    assert_has "$OUT" 'ok   OpenAsar applied' "OpenAsar ok"
    assert_lacks "$OUT" 'discord_desktop_core missing' "core present"
    assert_lacks "$OUT" 'OpenAsar not applied' "asar patched"
    assert_check_exit
}

test_check_newest_is_version_order() {
    new_case
    mkinstall 1.0.9 'stock asar'
    mkinstall 1.0.10 'openasar build' with-core
    run_prog discord-check
    assert_eq "$(printf '%s\n' "$OUT" | head -n1)" 'ok   newest install: app-1.0.10' "1.0.10 beats 1.0.9"
    assert_lacks "$OUT" 'discord_desktop_core missing' "core checked in newest"
    assert_lacks "$OUT" 'OpenAsar not applied' "asar checked in newest"
    assert_check_exit
}

test_check_core_missing_in_newest() {
    new_case
    mkinstall 1.0.1 'OpenAsar build' with-core
    mkinstall 1.0.2 'OpenAsar build'
    run_prog discord-check
    assert_eq "$(printf '%s\n' "$OUT" | head -n1)" 'ok   newest install: app-1.0.2' "newest"
    assert_has "$OUT" 'FAIL' "FAIL expected"
    assert_has "$OUT" 'FAIL discord_desktop_core missing' "core missing line"
    assert_eq "$RC" 1 "exit code"
}

test_check_openasar_not_applied() {
    new_case
    mkinstall 1.0.1 'stock asar' with-core
    run_prog discord-check
    assert_has "$OUT" 'FAIL OpenAsar not applied' "line"
    assert_lacks "$OUT" 'OpenAsar applied' "no ok line"
    assert_eq "$RC" 1 "exit code"
}

test_check_openasar_case_insensitive() {
    new_case
    mkinstall 1.0.1 'OPENASAR BUILD' with-core
    run_prog discord-check
    assert_has "$OUT" 'ok   OpenAsar applied' "uppercase marker"
}

test_check_symlink_good() {
    new_case
    mkinstall 1.0.9 'stock asar'
    mkinstall 1.0.10 'OpenAsar build' with-core
    run_prog discord-check
    local base; base=$(count_ok)
    ln -s "$DISCORD/app-1.0.10" "$DISCORD/Discord"
    run_prog discord-check
    assert_lacks "$OUT" 'half-finished update' "good link"
    assert_eq "$(count_ok)" "$((base + 1))" "link adds exactly one ok line"
    assert_check_exit
    rm "$DISCORD/Discord"
    ln -s app-1.0.10 "$DISCORD/Discord"
    run_prog discord-check
    assert_lacks "$OUT" 'half-finished update' "relative good link"
    assert_eq "$(count_ok)" "$((base + 1))" "relative link adds one ok line"
    rm "$DISCORD/Discord"
    : > "$DISCORD/app-1.0.10/Discord"
    ln -s app-1.0.10/Discord "$DISCORD/Discord"
    run_prog discord-check
    assert_lacks "$OUT" 'half-finished update' "link to the binary inside the newest install"
    assert_eq "$(count_ok)" "$((base + 1))" "inside link adds one ok line"
}

test_check_symlink_stale() {
    new_case
    mkinstall 1.0.9 'OpenAsar build' with-core
    mkinstall 1.0.10 'OpenAsar build' with-core
    ln -s "$DISCORD/app-1.0.9" "$DISCORD/Discord"
    run_prog discord-check
    assert_has "$OUT" 'FAIL Discord link points at' "stale link"
    assert_has "$OUT" 'half-finished update' "stale link"
    assert_eq "$RC" 1 "exit code"
}

test_check_no_symlink_no_link_line() {
    new_case
    mkinstall 1.0.1 'OpenAsar build' with-core
    run_prog discord-check
    local base; base=$(count_ok)
    assert_lacks "$OUT" 'half-finished update' "no link"
    mkdir "$DISCORD/Discord"
    run_prog discord-check
    assert_lacks "$OUT" 'half-finished update' "real directory is not a link"
    assert_eq "$(count_ok)" "$base" "no extra ok line for a non-symlink"
    assert_check_exit
}

test_check_quickstart() {
    new_case
    mkinstall 1.0.1 'OpenAsar build' with-core
    printf '{\n  "openasar": {\n    "quickstart": false\n  }\n}\n' > "$DISCORD/settings.json"
    run_prog discord-check
    assert_lacks "$OUT" 'FAIL OpenAsar quickstart' "quickstart off"
    assert_check_exit
    printf '{"openasar":{"quickstart":true}}' > "$DISCORD/settings.json"
    run_prog discord-check
    assert_has "$OUT" 'FAIL OpenAsar quickstart is on' "quickstart on"
    assert_eq "$RC" 1 "exit code"
}

test_check_last_start_crash() {
    new_case
    mkinstall 1.0.1 'OpenAsar build' with-core
    local start='[OpenAsar > Init] OpenAsar nightly-5a44615'
    local crash="Error: Cannot find module 'discord_desktop_core'"
    printf '%s\n' "$start" "$crash" 'Require stack:' > "$JOURNAL_FILE"
    run_prog discord-check
    assert_has "$OUT" 'FAIL last start crashed' "crash after the last start"
    assert_eq "$RC" 1 "exit code"
    printf '%s\n' "$start" 'WARN [updater]' >> "$JOURNAL_FILE"
    run_prog discord-check
    assert_lacks "$OUT" 'FAIL last start' "a later good start clears the old crash"
    assert_has "$OUT" 'ok   last start loaded its modules' "good start line"
    assert_check_exit
}

tests=(
    test_watch_notifies_once_per_new_build
    test_watch_failures_keep_state
    test_apply_refuses_macos_launcher
    test_patch_download_and_patch
    test_patch_validation_accepts_any_case
    test_patch_bad_download_keeps_cache
    test_patch_bad_download_empty_cache
    test_patch_curl_failure
    test_patch_curl_failure_no_cache
    test_patch_cached_no_download
    test_patch_empty_cache_downloads
    test_patch_refresh_downloads_with_cache
    test_patch_already_patched_untouched
    test_patch_refresh_replaces_differing
    test_patch_refresh_identical_not_reported
    test_patch_empty_asar_skipped
    test_patch_multiple_installs
    test_patch_no_installs
    test_check_no_install
    test_check_healthy
    test_check_newest_is_version_order
    test_check_core_missing_in_newest
    test_check_openasar_not_applied
    test_check_openasar_case_insensitive
    test_check_symlink_good
    test_check_symlink_stale
    test_check_no_symlink_no_link_line
    test_check_quickstart
    test_check_last_start_crash
)
for t in "${tests[@]}"; do
    "$t"
    echo "ok: $t"
done
echo "All ${#tests[@]} openasar tests passed"
