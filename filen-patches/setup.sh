#!/bin/bash

# filen-patches Setup Script
# Keeps the local Filen app.asar patches applied across Filen updates.
# macOS: LaunchAgent that reruns filen-fix-sync-retry when app.asar changes
# and at login (also called from install.sh when Filen.app is installed).
# Linux: pacman hook that reruns filen-fix-window and filen-fix-sync-retry
# after every filen-desktop-bin install or upgrade (needs sudo, opt-in).
# Both: rerun the patches when the patch tools change (e.g. after git pull),
# so a new patch reaches every machine without waiting for a Filen update.
# Linux does it with the filen-patches.path user unit (needs passwordless sudo).
# Safe to re-run.

set -euo pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_DIR="$DOTFILES_DIR/filen-patches"
LABEL="com.bartech.filen-fix-sync-retry"

if [[ "$(uname -s)" == "Darwin" ]]; then
    echo "Setting up filen-patches (macOS LaunchAgent)..."

    mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
    plist="$HOME/Library/LaunchAgents/$LABEL.plist"
    sed -e "s|__HOME__|$HOME|g" -e "s|__DOTFILES__|$DOTFILES_DIR|g" \
        "$SRC_DIR/$LABEL.plist" > "$plist"

    domain="gui/$(id -u)"
    launchctl bootout "$domain/$LABEL" >/dev/null 2>&1 || true
    # bootout is asynchronous: until the old service is gone, print still shows it and bootstrap fails.
    for _ in {1..150}; do
        launchctl print "$domain/$LABEL" >/dev/null 2>&1 || break
        sleep 0.2
    done
    launchctl bootstrap "$domain" "$plist"

    if launchctl print "$domain/$LABEL" >/dev/null 2>&1; then
        echo "LaunchAgent loaded"
    else
        echo "Warning: LaunchAgent not visible in launchctl print" >&2
        exit 1
    fi
    labels="$HOME/.config/launchd-heartbeat/monitored-labels.conf"
    if [[ -f "$labels" ]] && ! grep -qx "$LABEL" "$labels"; then
        echo "$LABEL" >> "$labels"
    fi
    echo "Logs: ~/Library/Logs/filen-fix-sync-retry.log"
else
    echo "Setting up filen-patches (pacman hook, requires sudo)..."

    hook=/etc/pacman.d/hooks/filen-desktop-patches.hook
    sudo mkdir -p /etc/pacman.d/hooks
    sed "s|__DOTFILES__|$DOTFILES_DIR|g" "$SRC_DIR/filen-desktop-patches.hook" \
        | sudo tee "$hook" >/dev/null
    echo "Installed $hook"

    unit_dir="$HOME/.config/systemd/user"
    mkdir -p "$unit_dir"
    for unit in filen-patches.path filen-patches.service; do
        ln -sf "$SRC_DIR/$unit" "$unit_dir/$unit"
    done
    systemctl --user daemon-reload
    systemctl --user enable --now filen-patches.path
    echo "Enabled filen-patches.path (reapplies patches when the tools change)"
fi

"$DOTFILES_DIR/scripts/bin/filen-fix-sync-retry"
"$DOTFILES_DIR/scripts/bin/filen-fix-sync-retry" --check
