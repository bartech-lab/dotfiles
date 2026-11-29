#!/bin/bash
# Installs the mic-voice-isolation LaunchAgent (macOS only). Safe to re-run.
set -euo pipefail

[[ "$(uname -s)" == "Darwin" ]] || { echo "mic-voice-isolation: macOS only, skipped"; exit 0; }

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LABEL=com.bartech.mic-voice-isolation
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
sed -e "s|__HOME__|$HOME|g" -e "s|__DOTFILES__|$DOTFILES_DIR|g" \
    "$DOTFILES_DIR/mic-voice-isolation/$LABEL.plist" > "$PLIST"

launchctl bootout "$DOMAIN/$LABEL" >/dev/null 2>&1 || true
# bootout is asynchronous; an immediate bootstrap can fail with error 5.
for _ in 1 2 3; do
    launchctl bootstrap "$DOMAIN" "$PLIST" 2>/dev/null && break
    sleep 1
done

if launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
    echo "✓ $LABEL loaded"
else
    echo "Warning: $LABEL not visible in launchctl print" >&2
    exit 1
fi
