#!/bin/bash

# ai-caffeine Setup Script
# Keeps the machine awake while AI agent sessions (claude, codex) run.
# macOS: LaunchAgent wrapping caffeinate. Linux: systemd user unit using
# logind inhibitors plus a temporary KDE auto-lock disable. Safe to re-run.

set -euo pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_DIR="$DOTFILES_DIR/ai-caffeine"
LAUNCH_DOMAIN="gui/$(id -u)"

install_script() {
    # Atomic replace: a running bash keeps reading the old inode safely.
    cp "$SRC_DIR/ai-caffeine" "$1.tmp"
    chmod +x "$1.tmp"
    mv -f "$1.tmp" "$1"
}

if [[ "$(uname -s)" == "Darwin" ]]; then
    echo "Setting up ai-caffeine (macOS LaunchAgent)..."

    mkdir -p "$HOME/.local/bin" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
    install_script "$HOME/.local/bin/ai-caffeine"

    sed "s|__HOME__|$HOME|g" "$SRC_DIR/com.bartech.ai-caffeine.plist" \
        > "$HOME/Library/LaunchAgents/com.bartech.ai-caffeine.plist"

    SERVICE="$LAUNCH_DOMAIN/com.bartech.ai-caffeine"
    launchctl bootout "$SERVICE" >/dev/null 2>&1 || true

    # bootout returns at once, but the old watcher handles SIGTERM only after
    # its current sleep ends. Until it exits, print still shows it and bootstrap
    # fails with 5, so wait for it to go (launchd SIGKILLs it after 20 s).
    for _ in $(seq 1 30); do
        launchctl print "$SERVICE" >/dev/null 2>&1 || break
        sleep 1
    done

    launchctl bootstrap "$LAUNCH_DOMAIN" "$HOME/Library/LaunchAgents/com.bartech.ai-caffeine.plist"

    # Only a running copy counts: a copy that is still shutting down prints too.
    for _ in $(seq 1 10); do
        launchctl print "$SERVICE" 2>/dev/null | grep -q 'state = running' && break
        sleep 1
    done
    if launchctl print "$SERVICE" 2>/dev/null | grep -q 'state = running'; then
        echo "LaunchAgent running"
    else
        echo "Warning: LaunchAgent not running" >&2
        exit 1
    fi

    echo ""
    echo "Setup complete."
    echo "Verify while an agent runs: pgrep -fl caffeinate"
    echo "Logs: ~/Library/Logs/ai-caffeine.log"
else
    echo "Setting up ai-caffeine (Linux systemd user unit)..."

    mkdir -p "$HOME/.local/bin" "$HOME/.config/systemd/user"
    install_script "$HOME/.local/bin/ai-caffeine"

    cp "$SRC_DIR/ai-caffeine.service" "$HOME/.config/systemd/user/ai-caffeine.service"
    systemctl --user daemon-reload
    if systemctl --user is-active --quiet ai-caffeine.service; then
        systemctl --user restart ai-caffeine.service
    else
        systemctl --user enable --now ai-caffeine.service
    fi
    # A same-instant stop/start can lose the single-instance race; re-start.
    systemctl --user start ai-caffeine.service || true

    if systemctl --user is-active --quiet ai-caffeine.service; then
        echo "Service active"
    else
        echo "Warning: service not active" >&2
        exit 1
    fi

    echo ""
    echo "Setup complete."
    echo "Verify while an agent runs: systemd-inhibit --list | grep ai-caffeine"
    echo "Logs: journalctl --user -u ai-caffeine -f"
fi
