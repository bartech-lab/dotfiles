#!/usr/bin/env zsh
emulate -R zsh

TEST_ROOT=$(mktemp -d)
trap 'rm -rf "$TEST_ROOT"' EXIT
REPO_ROOT=${0:A:h:h:h}
ZSH_BIN=$(command -v zsh)

fail() { print -u2 -- "FAIL: $*"; exit 1 }

FAKEBIN="$TEST_ROOT/fakebin"
mkdir -p "$FAKEBIN"
STORE="$TEST_ROOT/store"
WRITES="$TEST_ROOT/writes"
mkdir -p "$STORE"
: > "$WRITES"
print -rl -- '#!/bin/sh' 'case "$1" in -currentHost) shift ;; esac' \
  'if [ "$1" = read ]; then f="$STORE/$2 $3"; [ -f "$f" ] || exit 1; cat "$f"; exit 0; fi' \
  'if [ "$1" = write ]; then printf "%s\0" "$2" "$3" "$4" "$5" >> "$WRITES"; exit 0; fi' \
  'exit 1' > "$FAKEBIN/defaults"
print -rl -- '#!/bin/sh' 'exec "$@"' > "$FAKEBIN/sudo"
print -rl -- '#!/bin/sh' 'exit 0' > "$FAKEBIN/killall"
print -rl -- '#!/bin/sh' 'exit 0' > "$FAKEBIN/nvram"
print -rl -- '#!/bin/sh' 'echo today' > "$FAKEBIN/date"
chmod +x "$FAKEBIN"/*
export STORE WRITES
path=("$FAKEBIN" /usr/bin /bin)
for t in defaults sudo killall nvram; do
  [[ $(whence -p $t) == "$FAKEBIN/$t" ]] || fail "stub $t is not first on PATH"
done

export DOTFILES_OS=macos
source "$REPO_ROOT/zsh/functions/60-macos.zsh"

# A sudo step that fails is named in the result, and the result fails.
typeset -ga _macos_sudo_failed=()
_macos_sudo_step "works" true
out=$(_macos_defaults_result) || fail "result failed although every sudo step worked"
[[ $out == *"applied successfully"* ]] || fail "no success line: $out"
print -rl -- '#!/bin/sh' 'exit 1' > "$FAKEBIN/sudo"
_macos_sudo_step "firewall on" true
_macos_sudo_step "never sleep when idle" true
out=$(_macos_defaults_result) && fail "result passed although sudo failed"
[[ $out == *"2 setting(s)"*"firewall on"*"never sleep when idle"* ]] || fail "failed steps not named: $out"
[[ $out != *"applied successfully"* ]] || fail "success line shown although sudo failed"
print -rl -- '#!/bin/sh' 'exec "$@"' > "$FAKEBIN/sudo"

tricky="/Users/x/Bob's \"shots\" \$HOME \`id\`"
print -rn -- "$tricky" > "$STORE/com.apple.screencapture location"
print -rn -- "png" > "$STORE/com.apple.screencapture type"
print -rn -- "1" > "$STORE/com.apple.dock autohide"

macos-defaults-export > "$TEST_ROOT/restore.zsh" || fail "export failed"
"$ZSH_BIN" -n "$TEST_ROOT/restore.zsh" || fail "exported script does not parse"
out=$(HOME=/nohome "$ZSH_BIN" "$TEST_ROOT/restore.zsh" 2>&1) || fail "exported script failed: $out"

got=$(tr '\0' '\n' < "$WRITES" | paste -d'|' - - - -)
[[ $got == *"com.apple.screencapture|location|-string|$tricky"* ]] || fail "string value did not round-trip: $got"
[[ $got == *"com.apple.screencapture|type|-string|png"* ]] || fail "plain string value: $got"
[[ $got == *"com.apple.dock|autohide|-bool|1"* ]] || fail "bool value: $got"
[[ $got != *"tilesize"* ]] || fail "an unset key was exported: $got"

# macos-dock: the result counts only once the restarted Dock has taken over the list.
# This Dock keeps its state in $DOCK. After restart N it takes over the list, on the third look at
# mod-count, and then shows as many apps as word N of `shows` says ("never": it takes nothing over).
DOCK="$TEST_ROOT/dock"
export DOCK
mkdir "$DOCK"
print -rl -- '#!/bin/sh' 'cat "$DOCK/pid"' > "$FAKEBIN/pgrep"
print -rl -- '#!/bin/sh' 'echo "$*" >> "$DOCK/edits"' > "$FAKEBIN/dockutil"
print -rl -- '#!/bin/sh' 'echo $(( $(cat "$DOCK/pid") + 1 )) > "$DOCK/pid"; echo 0 > "$DOCK/looks"' > "$FAKEBIN/killall"
print -rl -- '#!/bin/sh' 'n=$(( $(cat "$DOCK/pid") - 100 )); set -- "$3" $(cat "$DOCK/shows"); key=$1; shift "$n"; show=$1' \
  'if [ "$key" = mod-count ]; then' \
  '  looks=$(( $(cat "$DOCK/looks") + 1 )); echo $looks > "$DOCK/looks"' \
  '  if [ $looks -ge 3 ] && [ "$show" != never ]; then echo $(( 50 + n )); else echo $(( 49 + n )); fi; exit 0; fi' \
  '[ "$(cat "$DOCK/looks")" -ge 3 ] || show=2' \
  'i=0; while [ $i -lt $show ]; do echo "\"tile-type\" = x;"; i=$((i+1)); done' > "$FAKEBIN/defaults"
chmod +x "$FAKEBIN"/*
rehash
MACOS_DOCK_APPS=("$TEST_ROOT/a.app" "$TEST_ROOT/b.app" "$TEST_ROOT/c.app" "$TEST_ROOT/missing.app")
mkdir "$TEST_ROOT"/{a,b,c}.app
sleep() { SECONDS=$(( SECONDS + 1 )) }  # the 20 s limit passes at once
run_dock() {
  print 100 > "$DOCK/pid"; print 0 > "$DOCK/looks"; print -r -- "$1" > "$DOCK/shows"; : > "$DOCK/edits"
  out=$(macos-dock 2>&1); dock_rc=$?
  restarts=$(( $(<"$DOCK/pid") - 100 ))
}
run_dock "3 3"
[[ $dock_rc == 0 && $restarts == 1 && $out == *"Dock set"* ]] || fail "right list: rc=$dock_rc restarts=$restarts $out"
[[ $(grep -c -- --add "$DOCK/edits") == 3 && $out == *"not installed: missing"* ]] || fail "apps added: $(<"$DOCK/edits") $out"
run_dock "2 3"
[[ $dock_rc == 0 && $restarts == 2 && $out == *"Dock set"* ]] || fail "old list once: rc=$dock_rc restarts=$restarts $out"
run_dock "2 2"
[[ $dock_rc == 1 && $out != *"Dock set"* && $out == *"2 apps instead of 3"* ]] || fail "old list twice: rc=$dock_rc $out"
run_dock "never never"
[[ $dock_rc == 1 && $out != *"Dock set"* && $out == *"unknown number"* ]] || fail "Dock that takes nothing over: rc=$dock_rc $out"
unfunction sleep

print -- "PASS: macos tests"
