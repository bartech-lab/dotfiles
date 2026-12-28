#!/bin/bash
# gaming-gpu-log marks the GPU busy only while one process holds a large share
# of graphics memory, so the heartbeat counts idle time, not total game-mode time.
# Each row also names the process holding the most graphics memory.
set -u
[[ "$(uname -s)" == Linux ]] || { echo "SKIP: gaming-gpu-log is Linux-only (reads /proc)"; exit 0; }
HERE="$(cd "$(dirname "$0")/.." && pwd)"
ROOT=$(mktemp -d)
HOLDER=""
trap '[[ -n "$HOLDER" ]] && kill "$HOLDER" 2>/dev/null; rm -rf "$ROOT"' EXIT
mkdir -p "$ROOT/bin"
fail() { echo "FAIL: $*"; exit 1; }

# $1: "pid,MiB" lines the stub reports for --query-compute-apps.
run_logger() {
    cat > "$ROOT/bin/nvidia-smi" <<STUB
#!/bin/bash
case "\$*" in
    *query-compute-apps=pid,used_memory*) printf '%s\n' $1 | sed 's/,/, /' ;;
    *query-compute-apps*) ;;
    *) echo '15000, 16303' ;;
esac
STUB
    chmod +x "$ROOT/bin/nvidia-smi"
    rm -f "$ROOT/busy"
    local rows_before rows
    rows_before=$(rows)
    PATH="$ROOT/bin:$PATH" GAMING_GPU_LOG_DIR="$ROOT/log" GAMING_GPU_LOG_INTERVAL=0.2 \
        GAMING_GPU_BUSY_FILE="$ROOT/busy" "$HERE/gaming-gpu-log" &
    local logger=$!
    # Wait for two new rows, not a fixed time: the suite runs under nice on a busy machine.
    for _ in $(seq 300); do
        rows=$(rows)
        (( rows >= rows_before + 2 )) && break
        sleep 0.1
    done
    kill "$logger"
    wait "$logger" 2>/dev/null
    (( rows >= rows_before + 2 )) || fail 'the logger wrote no rows within 30 s'
}
log_file() { echo "$ROOT/log/gpu-log-$(date +%F).csv"; }
# Data rows in today's file whose header is the current one.
rows() {
    local f
    f=$(log_file)
    [[ -s "$f" && "$(head -n 1 "$f")" == *top_cwd ]] || { echo 0; return; }
    echo $(( $(wc -l < "$f") - 1 ))
}
# Column $1 (by header name) of the last row.
last_col() {
    awk -F, -v c="$1" 'NR == 1 { for (i = 1; i <= NF; i++) if ($i == c) n = i; next } { v = $n } END { print v }' "$(log_file)"
}

# A real process to stand in for ComfyUI: python in a directory whose name has a comma.
mkdir -p "$ROOT/Comfy,UI"
(cd "$ROOT/Comfy,UI" && exec sleep 300) &
HOLDER=$!
# Until the exec, the process is still this shell in this folder.
for _ in $(seq 300); do
    [[ "$(readlink "/proc/$HOLDER/exe")" == */sleep ]] && break
    sleep 0.1
done
[[ "$(readlink "/proc/$HOLDER/exe")" == */sleep ]] || fail 'the stand-in for ComfyUI did not start within 30 s'

echo "== desktop only: small processes do not mark busy"
run_logger "11,121 12,158 13,900"
[[ ! -e "$ROOT/busy" ]] || fail 'processes under the threshold marked the GPU busy'

echo "== one large process marks busy with the current epoch"
before=$(date +%s)
run_logger "11,121 $HOLDER,13400 13,900"
[[ -f "$ROOT/busy" ]] || fail 'a 13400 MiB process did not mark the GPU busy'
mark=$(cat "$ROOT/busy")
[[ "$mark" =~ ^[0-9]+$ ]] && (( mark >= before && mark <= $(date +%s) )) || fail "busy mark '$mark' is not the current epoch"

echo "== the row names the largest process by memory, not by text order"
[[ "$(last_col top_pid)" == "$HOLDER" ]] || fail "top_pid is '$(last_col top_pid)', want $HOLDER (13400 MiB beats 900)"
[[ "$(last_col top_vram_mib)" == 13400 ]] || fail "top_vram_mib is '$(last_col top_vram_mib)'"
[[ "$(last_col top_exe)" == sleep ]] || fail "top_exe is '$(last_col top_exe)', want sleep"
[[ "$(last_col top_cwd)" == "Comfy_UI" ]] || fail "top_cwd is '$(last_col top_cwd)', want Comfy_UI (comma replaced)"
awk -F, 'NR > 1 && NF != 11 { bad = 1 } END { exit bad }' "$(log_file)" || fail 'a row does not have the 11 header columns'

echo "== a process that exited still leaves a full row"
run_logger "4194303,9000"
[[ "$(last_col top_pid)" == 4194303 && -z "$(last_col top_exe)" ]] || fail 'a vanished top process broke the row'
awk -F, 'NR > 1 && NF != 11 { bad = 1 } END { exit bad }' "$(log_file)" || fail 'a row for a vanished process lost columns'

echo "== no answer from nvidia-smi does not mark busy"
run_logger ""
[[ ! -e "$ROOT/busy" ]] || fail 'an empty nvidia-smi answer marked the GPU busy'
[[ -z "$(last_col top_pid)" ]] || fail 'an empty answer still named a top process'

echo "== a file started with the old columns is set aside, not mixed"
old_header="time,vram_used_mib,vram_total_mib,chrome_gpu_pid,chrome_gpu_vram_mib,chrome_gpu_handles,handle_limit"
printf '%s\n%s\n' "$old_header" "10:00:00,1,2,,,," > "$(log_file)"
run_logger "11,121"
[[ "$(head -n 1 "$(log_file)")" == *top_cwd ]] || fail 'the day file did not restart with the new header'
old="${ROOT}/log/gpu-log-$(date +%F)-old.csv"
[[ "$(cat "$old" 2>/dev/null)" == "$(printf '%s\n%s' "$old_header" "10:00:00,1,2,,,,")" ]] || fail 'the old rows were not kept unchanged in -old.csv'

echo "PASS: gaming-gpu-log busy mark and top process"
