#!/bin/bash

# safari-webdriver Setup Script (macOS only)
# Keeps Safari's WebDriver server running in the desktop session on 127.0.0.1:4445, so test tools started over
# SSH or by an agent can drive real Safari. Needs "Allow remote automation" once: sudo safaridriver --enable.
# Safe to re-run.

set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "safari-webdriver: macOS only, skipped"
    exit 0
fi

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_DIR="$DOTFILES_DIR/safari-webdriver"
LABEL=com.bartech.safari-webdriver
LAUNCH_DOMAIN="gui/$(id -u)"

echo "Setting up safari-webdriver (macOS LaunchAgent)..."
mkdir -p "$HOME/.local/bin" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
for script in safari-webdriver safari-reset; do
    # Atomic replace: a running shell keeps reading the old inode safely.
    cp "$SRC_DIR/$script" "$HOME/.local/bin/$script.tmp"
    chmod +x "$HOME/.local/bin/$script.tmp"
    mv -f "$HOME/.local/bin/$script.tmp" "$HOME/.local/bin/$script"
done

sed "s|__HOME__|$HOME|g" "$SRC_DIR/$LABEL.plist" > "$HOME/Library/LaunchAgents/$LABEL.plist"
launchctl bootout "$LAUNCH_DOMAIN/$LABEL" >/dev/null 2>&1 || true
# bootout is asynchronous: until the old service is gone, print still shows it and bootstrap fails.
for _ in {1..150}; do
    launchctl print "$LAUNCH_DOMAIN/$LABEL" >/dev/null 2>&1 || break
    sleep 0.2
done
launchctl bootstrap "$LAUNCH_DOMAIN" "$HOME/Library/LaunchAgents/$LABEL.plist"

for _ in {1..50}; do
    launchctl print "$LAUNCH_DOMAIN/$LABEL" 2>/dev/null | grep 'state = running' >/dev/null && break
    sleep 0.2
done
if ! launchctl print "$LAUNCH_DOMAIN/$LABEL" 2>/dev/null | grep 'state = running' >/dev/null; then
    echo "Warning: LaunchAgent loaded but not running" >&2
    exit 1
fi
echo "LaunchAgent running"
echo "Check: curl -s http://127.0.0.1:4445/status   Unstick: safari-reset   Log: ~/Library/Logs/safari-webdriver.log"
