#!/bin/bash
# Installs the mic-camera-defaults LaunchAgent (macOS only). Safe to re-run.
set -euo pipefail

[[ "$(uname -s)" == "Darwin" ]] || { echo "mic-camera-defaults: macOS only, skipped"; exit 0; }

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LABEL=com.bartech.mic-camera-defaults
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
sed -e "s|__HOME__|$HOME|g" -e "s|__DOTFILES__|$DOTFILES_DIR|g" \
    "$DOTFILES_DIR/mic-camera-defaults/$LABEL.plist" > "$PLIST"

launchctl bootout "$DOMAIN/$LABEL" >/dev/null 2>&1 || true
# bootout is asynchronous: until the old service is gone, print still shows it and bootstrap fails.
for _ in {1..150}; do
    launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1 || break
    sleep 0.2
done
launchctl bootstrap "$DOMAIN" "$PLIST"

for _ in {1..50}; do
    launchctl print "$DOMAIN/$LABEL" 2>/dev/null | grep 'state = running' >/dev/null && break
    sleep 0.2
done
if launchctl print "$DOMAIN/$LABEL" 2>/dev/null | grep 'state = running' >/dev/null; then
    echo "✓ $LABEL running"
else
    echo "Warning: $LABEL is loaded but not running" >&2
    exit 1
fi
