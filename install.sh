#!/bin/bash

# Unified Automation Installer
# Sets up all background services: git-auto-pull, launchd-heartbeat, system-update, ai-caffeine
# Works on both macOS (LaunchAgents) and Linux (systemd user timers)

set -e

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Must be initialised: every `[[ "$DRY_RUN" == false ]]` block is skipped when unset.
DRY_RUN=false

# Parse arguments
for arg in "$@"; do
    case "$arg" in
        --dry-run)
            DRY_RUN=true
            ;;
        --help|-h)
            echo "Usage: install.sh [--dry-run]"
            echo ""
            echo "Install dotfiles and dependencies"
            echo ""
            echo "Options:"
            echo "  --dry-run    Show what would be installed without making changes"
            echo "  --help       Show this help message"
            exit 0
            ;;
    esac
done

# Backup variables — used by ensure_backup_dir()
BACKUP_ROOT="$HOME/.dotfiles-backups"
BACKUP_DIR="$BACKUP_ROOT/$(date +%Y%m%d-%H%M%S)"
BACKUP_CREATED=false

if [[ "$DRY_RUN" == true ]]; then
    echo "🚀 Dotfiles Installer (DRY RUN)"
    echo "================================"
    echo ""
else
    echo "🚀 Installing dotfiles..."
    set -e
fi

# Platform detection
case "$(uname -s)" in
  Darwin) DOTFILES_OS=macos ;;
  Linux)  DOTFILES_OS=linux ;;
  *)      echo "❌ Unsupported OS: $(uname -s)" >&2; exit 1 ;;
esac

echo "==> OS detected: $DOTFILES_OS"
echo "==> Dotfiles root: $DOTFILES_DIR"
echo ""

# Check runtime-critical dependencies
CRITICAL_DEPS=(git curl)
for dep in "${CRITICAL_DEPS[@]}"; do
    if ! command -v "$dep" &> /dev/null; then
        echo "❌ Critical dependency missing: $dep"
        echo "   This environment cannot run the installer"
        exit 1
    fi
done

# Helper: create backup dir only when needed
ensure_backup_dir() {
    if [[ "$BACKUP_CREATED" == false ]]; then
        if [[ "$DRY_RUN" == true ]]; then
            echo ""
            echo "Backup:"
            echo "  → Would create: $BACKUP_DIR"
        else
            mkdir -p "$BACKUP_DIR"
            echo ""
            echo "📦 Backup location: $BACKUP_DIR"
            
            # Keep only last 5 backups
            ls -1dt "$BACKUP_ROOT"/* 2>/dev/null | tail -n +6 | xargs -r rm -rf
        fi
        BACKUP_CREATED=true
    fi
}

# Install Homebrew if missing (macOS only)
# macOS LaunchAgent plists for background services
ensure_launchagent_plist() {
    local label="$1" script="$2" interval="$3"
    local plist="$HOME/Library/LaunchAgents/${label}.plist"
    if [[ ! -f "$plist" ]]; then
        if [[ "$DRY_RUN" == true ]]; then
            echo "  → Would create: $plist"
        else
            mkdir -p "$HOME/Library/LaunchAgents"
            cat > "$plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${label}</string>
    <key>ProgramArguments</key>
    <array>
        <string>${script}</string>
    </array>
    <key>StartInterval</key>
    <integer>${interval}</integer>
    <key>RunAtLoad</key>
    <true/>
</dict>
</plist>
PLIST
            if launchctl bootstrap "gui/$(id -u)" "$plist"; then
                echo "✓ Created and loaded $label"
            else
                echo "⚠️  Created $label but did not load it; rerun: launchctl bootstrap gui/$(id -u) $plist" >&2
            fi
        fi
    fi
}

if [[ "$DOTFILES_OS" == macos ]]; then
if [[ ! -x /opt/homebrew/bin/brew ]]; then
    echo "📦 Installing Homebrew..."
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi

# Hard guarantee brew works in THIS shell
if [[ -x /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
else
    echo "❌ Homebrew installation failed"
    exit 1
fi

echo "✓ Homebrew ready"

AUTOUPDATE_INTERVAL=86400

# Check Brewfile packages (dry-run only, with more detail)
if [[ "$DRY_RUN" == true && -f "$DOTFILES_DIR/Brewfile" ]]; then
    echo ""
    echo "Homebrew packages to install:"
    
    # Cache brew lists once for fast lookup
    installed_formulae=$(brew list --formula 2>/dev/null)
    installed_casks=$(brew list --cask 2>/dev/null)
    
    missing=0
    while read -r type name; do
        if [[ "$type" == "brew" ]]; then
            if ! echo "$installed_formulae" | grep -qx "$name"; then
                echo "  → $name"
                missing=$((missing + 1))
            fi
        else
            if ! echo "$installed_casks" | grep -qx "$name"; then
                echo "  → $name (cask)"
                missing=$((missing + 1))
            fi
        fi
    done < <(
        grep -E '^(brew|cask)[[:space:]]+"' "$DOTFILES_DIR/Brewfile" |
        sed -E 's/^(brew|cask)[[:space:]]+"([^"]+)".*/\1 \2/'
    )
    
    if [[ $missing -eq 0 ]]; then
        echo "  ✓ All Brewfile packages already installed"
    fi
fi

# Install Homebrew dependencies (actual run)
if [[ "$DRY_RUN" == false && -f "$DOTFILES_DIR/Brewfile" ]]; then
    echo "📦 Installing Homebrew packages (this may take a minute)..."

    # Ensure bundle tap is available (required for brew bundle)
    brew tap homebrew/bundle 2>/dev/null || true

    set +e
    brew_output=$(brew bundle --file="$DOTFILES_DIR/Brewfile" 2>&1)
    brew_status=$?
    set -e
    # pnpm shim that follows each project's packageManager pin. Yarn has a program of its own, see yarn_switch:
    # Homebrew comes before ~/.local/bin in PATH, so the yarn shim of corepack would hide it.
    if command -v corepack > /dev/null 2>&1; then
        corepack enable pnpm
        corepack disable yarn
    fi
    # Register the keg-only Homebrew JDK for the user, so /usr/libexec/java_home (zshrc, Gradle) finds it without sudo.
    if [[ -d /opt/homebrew/opt/openjdk@25/libexec/openjdk.jdk ]]; then
        mkdir -p "$HOME/Library/Java/JavaVirtualMachines"
        ln -sfn /opt/homebrew/opt/openjdk@25/libexec/openjdk.jdk "$HOME/Library/Java/JavaVirtualMachines/openjdk-25.jdk"
    fi

    # Parse results using ripgrep if available, fallback to grep
    if command -v rg > /dev/null 2>&1; then
        match() { rg -c "$1" <<< "$brew_output" 2>/dev/null || echo 0; }
        filter() { rg "$1" <<< "$brew_output" 2>/dev/null; }
    else
        match() { grep -c "$1" <<< "$brew_output" 2>/dev/null || echo 0; }
        filter() { grep -E "$1" <<< "$brew_output" 2>/dev/null; }
    fi

    installed=$(match '^Installing'); installed=${installed:-0}
    upgraded=$(match '^Upgrading'); upgraded=${upgraded:-0}
    failed=$(match 'Error|failed|Failure|Warning'); failed=${failed:-0}

    if (( brew_status == 0 )); then
        if (( installed > 0 || upgraded > 0 )); then
            echo "✓ Brew updated: $installed installed, $upgraded upgraded"
        else
            echo "✓ Brew already up to date"
        fi
    else
        echo "✗ Brew bundle failed (exit code: $brew_status)"
    fi

    # Show errors if any
    if (( brew_status != 0 || failed > 0 )); then
        echo ""
        echo "⚠️ Brew reported issues:"
        filter 'Error|failed|Failure|Warning'
    fi
fi

# Configure Homebrew autoupdate (once per day, formulae only)
# Casks are upgraded interactively with `brewup`; see brew-autoupdate/autoupdate.sh
# for why an unattended cask upgrade pollutes App Management.
# Detect the legacy agent by its plist, not via `brew autoupdate status`: the
# tap may already be untapped, which leaves the agent loaded but the command gone.
LEGACY_AUTOUPDATE_PLIST="$HOME/Library/LaunchAgents/com.github.domt4.homebrew-autoupdate.plist"
legacy_autoupdate_running=false
[[ -f "$LEGACY_AUTOUPDATE_PLIST" ]] && legacy_autoupdate_running=true

if [[ "$DRY_RUN" == true ]]; then
    echo ""
    echo "Homebrew autoupdate:"
    if [[ "$legacy_autoupdate_running" == true ]]; then
        echo "  → Would run: brew autoupdate delete (replaced by com.user.brewautoupdate)"
    fi
    echo "  → Would install ~/.config/brew-autoupdate/brew-autoupdate"
    echo "  → Would create LaunchAgent com.user.brewautoupdate every ${AUTOUPDATE_INTERVAL}s"
else
    echo ""
    echo "🔄 Configuring Homebrew autoupdate..."

    if [[ "$legacy_autoupdate_running" == true ]]; then
        brew autoupdate delete >/dev/null 2>&1 \
            || { launchctl bootout "gui/$(id -u)/com.github.domt4.homebrew-autoupdate" 2>/dev/null
                 rm -f "$LEGACY_AUTOUPDATE_PLIST"; }
        echo "✓ Removed domt4/autoupdate agent (upgraded casks unattended)"
    fi

    mkdir -p ~/.config/brew-autoupdate
    cp "$DOTFILES_DIR/brew-autoupdate/autoupdate.sh" ~/.config/brew-autoupdate/brew-autoupdate
    chmod +x ~/.config/brew-autoupdate/brew-autoupdate
fi

ensure_launchagent_plist "com.user.brewautoupdate" "$HOME/.config/brew-autoupdate/brew-autoupdate" "$AUTOUPDATE_INTERVAL"

# macOS background services (git-auto-pull + heartbeat)
# Copy scripts to ~/.config (same as Linux, but use LaunchAgents)
if [[ "$DRY_RUN" == false ]]; then
    mkdir -p ~/.config/git-auto-pull
    cp "$DOTFILES_DIR/git-auto-pull/pull.sh" ~/.config/git-auto-pull/git-auto-pull
    chmod +x ~/.config/git-auto-pull/git-auto-pull

    mkdir -p ~/.config/launchd-heartbeat
    cp "$DOTFILES_DIR/launchd-heartbeat/heartbeat.sh" ~/.config/launchd-heartbeat/launchd-heartbeat
    chmod +x ~/.config/launchd-heartbeat/launchd-heartbeat
    mkdir -p ~/.local/bin
    install -m 755 "$DOTFILES_DIR/launchd-heartbeat/job-status.sh" ~/.local/bin/job-status
    if [[ "$(hostname -s)" == privmac ]]; then
        ln -sfn "$DOTFILES_DIR/launchd-heartbeat/probes.privmac.conf" ~/.config/launchd-heartbeat/probes.conf
    fi

    if [[ ! -f ~/.config/git-auto-pull/repos.conf ]]; then
        cat > ~/.config/git-auto-pull/repos.conf << 'GITCONF'
# Git Auto-Pull Configuration
# Format: /path/to/repo:branch-name
# Lines starting with # are ignored
GITCONF
    fi
    if [[ ! -f ~/.config/launchd-heartbeat/monitored-labels.conf ]]; then
        cat > ~/.config/launchd-heartbeat/monitored-labels.conf << 'HEARTBEATCONF'
# LaunchAgent labels to monitor
# One label per line
com.user.gitautopull
com.user.launchdheartbeat
com.user.brewautoupdate
com.bartech.ai-caffeine
com.bartech.logbook-sync
com.bartech.chrome-share-extensions
com.bartech.mic-camera-defaults
com.bartech.safari-webdriver
com.bartech.diag-report-cleanup
com.bartech.ad-identifier-off
com.bartech.siri-suggestions-off
com.bartech.openasar-watch
HEARTBEATCONF
    else
        for label in com.bartech.chrome-share-extensions com.bartech.mic-camera-defaults com.bartech.safari-webdriver com.bartech.diag-report-cleanup com.bartech.ad-identifier-off com.bartech.siri-suggestions-off com.bartech.openasar-watch; do
            grep -qx "$label" ~/.config/launchd-heartbeat/monitored-labels.conf \
                || echo "$label" >> ~/.config/launchd-heartbeat/monitored-labels.conf
        done
        # The domt4 agent is gone; monitoring its label alerts forever.
        sed -i '' 's|^com\.github\.domt4\.homebrew-autoupdate$|com.user.brewautoupdate|' \
            ~/.config/launchd-heartbeat/monitored-labels.conf
    fi
fi

ensure_launchagent_plist "com.user.gitautopull" "$HOME/.config/git-auto-pull/git-auto-pull" 3600
ensure_launchagent_plist "com.user.launchdheartbeat" "$HOME/.config/launchd-heartbeat/launchd-heartbeat" 3600
# Share hand-installed Chrome extensions with every Chrome profile (scripts/browser-prefs.py --share-installed)
ensure_launchagent_plist "com.bartech.chrome-share-extensions" "$DOTFILES_DIR/scripts/chrome-share-extensions" 3600
# Delete the resource and stall reports macOS uploads to Apple even with analytics off (scripts/diag-report-cleanup)
ensure_launchagent_plist "com.bartech.diag-report-cleanup" "$DOTFILES_DIR/scripts/diag-report-cleanup" 300
# Turn the advertising identifier off again after the daily Apple account sync (scripts/ad-identifier-off)
ensure_launchagent_plist "com.bartech.ad-identifier-off" "$DOTFILES_DIR/scripts/ad-identifier-off" 300
# Siri Suggestions off for apps installed after macos-defaults (scripts/siri-suggestions-off)
ensure_launchagent_plist "com.bartech.siri-suggestions-off" "$DOTFILES_DIR/scripts/siri-suggestions-off" 3600
# Daily: notify when a new OpenAsar nightly is out, to retest it on Discord's macOS launcher (discord/openasar/openasar-watch)
ensure_launchagent_plist "com.bartech.openasar-watch" "$DOTFILES_DIR/discord/openasar/openasar-watch" 86400

# Default mic mode and camera effects for every app (macOS only; see mic-camera-defaults/README.md)
if [[ "$DOTFILES_OS" == macos ]]; then
    if [[ "$DRY_RUN" == true ]]; then
        echo "  → Would run mic-camera-defaults/setup.sh (LaunchAgent com.bartech.mic-camera-defaults)"
    else
        bash "$DOTFILES_DIR/mic-camera-defaults/setup.sh"
    fi
fi

# Safari WebDriver server in the desktop session, for real-Safari tests over SSH (macOS only; see safari-webdriver/README.md)
if [[ "$DOTFILES_OS" == macos ]]; then
    if [[ "$DRY_RUN" == true ]]; then
        echo "  → Would run safari-webdriver/setup.sh (LaunchAgent com.bartech.safari-webdriver)"
    else
        bash "$DOTFILES_DIR/safari-webdriver/setup.sh"
    fi
fi

# Reapply Filen auto-retry patch after Filen.app updates (macOS only when Filen is installed)
if [[ "$DOTFILES_OS" == macos && -f /Applications/Filen.app/Contents/Resources/app.asar ]]; then
    if [[ "$DRY_RUN" == true ]]; then
        echo "  → Would run filen-patches/setup.sh (LaunchAgent com.bartech.filen-fix-sync-retry)"
    else
        bash "$DOTFILES_DIR/filen-patches/setup.sh" ||
            echo "⚠️  the Filen patch agent was not set up; rerun: bash $DOTFILES_DIR/filen-patches/setup.sh" >&2
    fi
fi

# ai-caffeine service (keep awake while AI agent sessions run; KeepAlive daemon)
if [[ "$DRY_RUN" == true ]]; then
    echo "  → Would run ai-caffeine/setup.sh (LaunchAgent com.bartech.ai-caffeine)"
else
    bash "$DOTFILES_DIR/ai-caffeine/setup.sh"
fi

# Linux package installation (pacman/yay)
elif [[ "$DOTFILES_OS" == linux ]]; then

    # --- Ensure base-devel + git (needed for yay build) ---
    if [[ "$DRY_RUN" == false ]]; then
        sudo pacman -S --needed --noconfirm base-devel git
    fi

    # --- Install yay AUR helper ---
    if ! command -v yay &>/dev/null; then
        if [[ "$DRY_RUN" == false ]]; then
            echo "📦 Installing yay AUR helper..."
            yay_tmp=$(mktemp -d)
            git clone https://aur.archlinux.org/yay.git "$yay_tmp"
            (cd "$yay_tmp" && makepkg -si --noconfirm)
            rm -rf "$yay_tmp"
            echo "✓ yay installed"
        fi
    fi

    # --- Install official packages ---
    if [[ "$DRY_RUN" == true ]]; then
        echo ""
        echo "Pacman packages to install (from linux/pkglist/pacman.txt):"
        while IFS= read -r pkg; do
            [[ -z "$pkg" || "$pkg" == \#* ]] && continue
            pacman -Qi "$pkg" &>/dev/null || echo "  → $pkg"
        done < "$DOTFILES_DIR/linux/pkglist/pacman.txt"
    else
        echo "📦 Installing pacman packages..."
        pkgs=()
        while IFS= read -r pkg; do
            [[ -z "$pkg" || "$pkg" == \#* ]] && continue
            pkgs+=("$pkg")
        done < "$DOTFILES_DIR/linux/pkglist/pacman.txt"
        sudo pacman -S --needed --noconfirm "${pkgs[@]}"
        echo "✓ Pacman packages installed"
    fi

    # --- Install AUR packages ---
    # An AUR package that replaces an installed one is left to a manual switch:
    # pacman asks to remove the old package, --noconfirm answers no, and the
    # whole AUR step fails. wezterm-nightly-bin replaces the Arch wezterm, whose
    # removal would close every open WezTerm tab.
    aur_replaces() {
        case "$1" in
            wezterm-nightly-bin) echo wezterm ;;
        esac
    }
    aur_skip() {
        local old
        old=$(aur_replaces "$1")
        [[ -n "$old" ]] && pacman -Q "$old" &>/dev/null && ! pacman -Q "$1" &>/dev/null
    }
    if [[ "$DRY_RUN" == true ]]; then
        echo ""
        echo "AUR packages to install (from linux/pkglist/aur.txt):"
        while IFS= read -r pkg; do
            [[ -z "$pkg" || "$pkg" == \#* ]] && continue
            if aur_skip "$pkg"; then
                echo "  ⚠ Would skip $pkg: it replaces the installed $(aur_replaces "$pkg"); switch by hand"
                continue
            fi
            yay -Qi "$pkg" &>/dev/null || echo "  → $pkg"
        done < "$DOTFILES_DIR/linux/pkglist/aur.txt"
    else
        echo "📦 Installing AUR packages..."
        aur_pkgs=()
        while IFS= read -r pkg; do
            [[ -z "$pkg" || "$pkg" == \#* ]] && continue
            if aur_skip "$pkg"; then
                echo "⚠ Skipping $pkg: it replaces the installed $(aur_replaces "$pkg"); switch by hand"
                continue
            fi
            aur_pkgs+=("$pkg")
        done < "$DOTFILES_DIR/linux/pkglist/aur.txt"
        yay -S --needed --noconfirm "${aur_pkgs[@]}"
        echo "✓ AUR packages installed"
    fi

    # --- fnm (Fast Node Manager) ---
    if ! command -v fnm &>/dev/null; then
        if [[ "$DRY_RUN" == false ]]; then
            echo "📦 Installing fnm..."
            curl -fsSL https://fnm.vercel.app/install | bash
            echo "✓ fnm installed"
        fi
    fi

    # --- Set zsh as default shell ---
    if [[ "$SHELL" != *zsh ]]; then
        if [[ "$DRY_RUN" == false ]]; then
            echo "Setting zsh as default shell..."
            chsh -s /usr/bin/zsh
        fi
    fi

    # --- pipx ensurepath ---
    if command -v pipx &>/dev/null; then
        if [[ "$DRY_RUN" == false ]]; then
            pipx ensurepath 2>/dev/null || true
        fi
    fi

    # --- git-auto-pull setup (script + config) ---
    mkdir -p ~/.config/git-auto-pull
    if [[ "$DRY_RUN" == false ]]; then
        cp "$DOTFILES_DIR/git-auto-pull/pull.sh" ~/.config/git-auto-pull/git-auto-pull
        chmod +x ~/.config/git-auto-pull/git-auto-pull
    fi

    if [[ ! -f ~/.config/git-auto-pull/repos.conf ]]; then
        if [[ "$DRY_RUN" == false ]]; then
            cat > ~/.config/git-auto-pull/repos.conf << 'GITCONF'
# Git Auto-Pull Configuration
# Format: /path/to/repo:branch-name
# Lines starting with # are ignored
#
# Example:
# ~/Projects/my-app:main
GITCONF
            echo "✓ Created git-auto-pull config"
        fi
    fi

    # --- heartbeat setup (script + config) ---
    mkdir -p ~/.config/launchd-heartbeat
    if [[ "$DRY_RUN" == false ]]; then
        cp "$DOTFILES_DIR/launchd-heartbeat/heartbeat.sh" ~/.config/launchd-heartbeat/launchd-heartbeat
        chmod +x ~/.config/launchd-heartbeat/launchd-heartbeat
        mkdir -p ~/.local/bin
        install -m 755 "$DOTFILES_DIR/launchd-heartbeat/job-status.sh" ~/.local/bin/job-status
        # archpc probes (ntfy, filen, gh runner) live in dotfiles; edit them there
        if [[ "$(hostname)" == archpc ]]; then
            ln -sfn "$DOTFILES_DIR/launchd-heartbeat/probes.archpc.conf" ~/.config/launchd-heartbeat/probes.conf
        fi
    fi

    if [[ ! -f ~/.config/launchd-heartbeat/monitored-labels.conf ]]; then
        if [[ "$DRY_RUN" == false ]]; then
            cat > ~/.config/launchd-heartbeat/monitored-labels.conf << 'HEARTBEATCONF'
# Monitored systemd user services
# One unit name per line
git-auto-pull.service
launchd-heartbeat.service
HEARTBEATCONF
            echo "✓ Created heartbeat config"
        fi
    fi

    # --- systemd user timers ---
    if [[ "$DRY_RUN" == false ]]; then
        echo "⚙️  Setting up systemd user timers..."
        mkdir -p ~/.config/systemd/user
        cp "$DOTFILES_DIR/git-auto-pull/systemd/git-auto-pull.service" ~/.config/systemd/user/
        cp "$DOTFILES_DIR/git-auto-pull/systemd/git-auto-pull.timer" ~/.config/systemd/user/
        cp "$DOTFILES_DIR/launchd-heartbeat/systemd/launchd-heartbeat.service" ~/.config/systemd/user/
        cp "$DOTFILES_DIR/launchd-heartbeat/systemd/launchd-heartbeat.timer" ~/.config/systemd/user/
        cp "$DOTFILES_DIR/system-update/system-update.service" ~/.config/systemd/user/
        cp "$DOTFILES_DIR/system-update/system-update.timer" ~/.config/systemd/user/
        systemctl --user daemon-reload
        systemctl --user enable --now git-auto-pull.timer launchd-heartbeat.timer system-update.timer
        echo "✓ systemd user timers enabled"
    fi

    # --- ai-caffeine service (keep awake while AI agent sessions run) ---
    if [[ "$DRY_RUN" == true ]]; then
        echo ""
        echo "Background service to install:"
        echo "  → ai-caffeine (systemd user unit via ai-caffeine/setup.sh)"
    else
        bash "$DOTFILES_DIR/ai-caffeine/setup.sh"
    fi

    # --- System performance configs (sysctl, modprobe) ---
    if [[ "$DRY_RUN" == true ]]; then
        echo ""
        echo "System configs to deploy (requires sudo):"
        echo "  → /etc/sysctl.d/99-performance.conf (vm.swappiness=10, vm.max_map_count)"
        echo "  → /etc/modprobe.d/nvidia.conf (blacklist nouveau/nova_core, DRM modeset)"
        echo "  → /etc/opt/chrome/policies/recommended/plain.json (Google Chrome defaults)"
        echo "  → /etc/udev/rules.d/99-brio500.rules (Brio 500 keeps 30 fps in low light, never autosuspends)"
        echo "  → /etc/xdg/reflector/reflector.conf (fastest package servers in Poland and Germany)"
    else
        echo ""
        echo "⚙️  Deploying system performance configs..."
        sudo cp "$DOTFILES_DIR/linux/etc/sysctl.d/99-performance.conf" /etc/sysctl.d/
        sudo cp "$DOTFILES_DIR/linux/etc/modprobe.d/nvidia.conf" /etc/modprobe.d/
        sudo install -Dm644 "$DOTFILES_DIR/linux/etc/opt/chrome/policies/recommended/plain.json" /etc/opt/chrome/policies/recommended/plain.json
        sudo install -Dm644 "$DOTFILES_DIR/linux/etc/udev/rules.d/99-brio500.rules" /etc/udev/rules.d/99-brio500.rules
        sudo install -Dm644 "$DOTFILES_DIR/linux/etc/xdg/reflector/reflector.conf" /etc/xdg/reflector/reflector.conf
        sudo sysctl --system >/dev/null 2>&1
        echo "✓ System configs deployed (sysctl, modprobe, Chrome policies, udev, reflector)"
    fi

    # --- GameMode config ---
    if [[ "$DRY_RUN" == true ]]; then
        echo ""
        echo "User configs to deploy:"
        echo "  → ~/.config/gamemode.ini"
    else
        mkdir -p ~/.config
        cp "$DOTFILES_DIR/linux/gamemode.ini" ~/.config/gamemode.ini
        echo "✓ GameMode config deployed"
    fi

    # --- Enable system timers (fstrim, reflector) ---
    if [[ "$DRY_RUN" == true ]]; then
        echo ""
        echo "System timers to enable:"
        echo "  → fstrim.timer (weekly SSD TRIM)"
        echo "  → reflector.timer (mirror optimization)"
    else
        sudo systemctl enable --now fstrim.timer 2>/dev/null || true
        sudo systemctl enable --now reflector.timer 2>/dev/null || true
        echo "✓ fstrim.timer and reflector.timer enabled"
    fi

    # --- mkinitcpio instructions (never auto-modify) ---
    echo ""
    echo "📌 MANUAL STEP: Add NVIDIA modules to /etc/mkinitcpio.conf:"
    echo "   MODULES=(nvidia nvidia_modeset nvidia_uvm nvidia_drm)"
    echo "   Then run: sudo mkinitcpio -P"

fi  # End Linux package install

# --- ntfy binary (alert server on archpc, subscriber on both; units live in the private agents repo) ---
if [[ "$DRY_RUN" == true ]]; then
    echo ""
    echo "Binary to install:"
    bash "$DOTFILES_DIR/scripts/install-ntfy.sh" --dry-run
else
    if ! bash "$DOTFILES_DIR/scripts/install-ntfy.sh"; then
        NTFY_FAILED=true
        echo "⚠️  ntfy was not installed; rerun: bash $DOTFILES_DIR/scripts/install-ntfy.sh" >&2
    fi
fi

# Create ~/.config if needed
if [[ ! -d ~/.config ]]; then
    if [[ "$DRY_RUN" == true ]]; then
        echo ""
        echo "Directories:"
        echo "  → Would create: ~/.config"
    else
        mkdir -p ~/.config
        echo "✓ Created ~/.config"
    fi
fi

# Backup existing global gitignore if present (not symlink)
if [[ -f ~/.gitignore_global && ! -L ~/.gitignore_global ]]; then
    ensure_backup_dir
    if [[ "$DRY_RUN" == true ]]; then
        echo "  → Would backup: ~/.gitignore_global"
    else
        cp ~/.gitignore_global "$BACKUP_DIR/"
        echo "✓ Backed up existing .gitignore_global"
    fi
fi

# Backup existing loader if present (not symlink)
if [[ -f ~/.config/zsh-dotfiles-loader.zsh && ! -L ~/.config/zsh-dotfiles-loader.zsh ]]; then
    ensure_backup_dir
    if [[ "$DRY_RUN" == true ]]; then
        echo "  → Would backup: ~/.config/zsh-dotfiles-loader.zsh"
    else
        cp ~/.config/zsh-dotfiles-loader.zsh "$BACKUP_DIR/"
        echo "✓ Backed up existing zsh-dotfiles-loader.zsh"
    fi
fi

# Symlink the functions loader
if [[ "$DRY_RUN" == true ]]; then
    echo ""
    echo "Symlinks:"
    if [[ -L ~/.gitignore_global ]]; then
        echo "  → Would update: ~/.gitignore_global → $DOTFILES_DIR/config/git/gitignore_global"
    else
        echo "  → Would create: ~/.gitignore_global → $DOTFILES_DIR/config/git/gitignore_global"
    fi
    if ! git config --global --includes core.excludesfile | grep -q "gitignore_global"; then
        echo "  → Would set: git config --global core.excludesfile ~/.gitignore_global"
    fi

    if [[ "$(git -C "$DOTFILES_DIR" config core.hooksPath)" != ".githooks" ]]; then
        echo "  → Would set: git core.hooksPath → .githooks (dotfiles repo only)"
    fi
    if [[ -L ~/.config/zsh-dotfiles-loader.zsh ]]; then
        echo "  → Would update: ~/.config/zsh-dotfiles-loader.zsh → $DOTFILES_DIR/zsh/functions.zsh"
    else
        echo "  → Would create: ~/.config/zsh-dotfiles-loader.zsh → $DOTFILES_DIR/zsh/functions.zsh"
    fi
    if [[ -L ~/.config/zsh-git-autoswitch.zsh ]]; then
        echo "  → Would update: ~/.config/zsh-git-autoswitch.zsh → $DOTFILES_DIR/zsh/zshenv.zsh"
    else
        echo "  → Would create: ~/.config/zsh-git-autoswitch.zsh → $DOTFILES_DIR/zsh/zshenv.zsh"
    fi
    if [[ -e ~/.local/bin/git && ! -L ~/.local/bin/git ]]; then
        echo "  ⚠ Would keep existing regular file: ~/.local/bin/git"
    elif [[ -L ~/.local/bin/git ]]; then
        echo "  → Would update: ~/.local/bin/git → $DOTFILES_DIR/scripts/bin/git-autoswitch"
    else
        echo "  → Would create: ~/.local/bin/git → $DOTFILES_DIR/scripts/bin/git-autoswitch"
    fi
    if [[ -e ~/.local/bin/git-local-patch && ! -L ~/.local/bin/git-local-patch ]]; then
        echo "  ⚠ Would keep existing regular file: ~/.local/bin/git-local-patch"
    else
        echo "  → Would link: ~/.local/bin/git-local-patch → $DOTFILES_DIR/scripts/bin/git-local-patch"
    fi
else
    if [[ -L ~/.gitignore_global ]]; then
        ln -sf "$DOTFILES_DIR/config/git/gitignore_global" ~/.gitignore_global
        echo "✓ Updated global gitignore symlink"
    else
        ln -sf "$DOTFILES_DIR/config/git/gitignore_global" ~/.gitignore_global
        echo "✓ Linked global gitignore"
    fi

    if ! git config --global --includes core.excludesfile | grep -q "gitignore_global"; then
        git config --global core.excludesfile ~/.gitignore_global
        echo "✓ Set git core.excludesfile → ~/.gitignore_global"
    fi

    if [[ "$(git -C "$DOTFILES_DIR" config core.hooksPath)" != ".githooks" ]]; then
        git -C "$DOTFILES_DIR" config core.hooksPath .githooks
        echo "✓ Set git core.hooksPath → .githooks (dotfiles repo only)"
    fi

    if [[ -L ~/.config/zsh-dotfiles-loader.zsh ]]; then
        ln -sf "$DOTFILES_DIR/zsh/functions.zsh" ~/.config/zsh-dotfiles-loader.zsh
        echo "✓ Updated loader symlink"
    else
        ln -sf "$DOTFILES_DIR/zsh/functions.zsh" ~/.config/zsh-dotfiles-loader.zsh
        echo "✓ Linked functions loader"
    fi

    if [[ -L ~/.config/zsh-git-autoswitch.zsh ]]; then
        ln -sf "$DOTFILES_DIR/zsh/zshenv.zsh" ~/.config/zsh-git-autoswitch.zsh
        echo "✓ Updated git-autoswitch symlink"
    else
        ln -sf "$DOTFILES_DIR/zsh/zshenv.zsh" ~/.config/zsh-git-autoswitch.zsh
        echo "✓ Linked git-autoswitch wrapper"
    fi

    mkdir -p ~/.local/bin
    if [[ -e ~/.local/bin/git && ! -L ~/.local/bin/git ]]; then
        echo "⚠ Kept existing regular file: ~/.local/bin/git"
    elif [[ -L ~/.local/bin/git ]]; then
        ln -sf "$DOTFILES_DIR/scripts/bin/git-autoswitch" ~/.local/bin/git
        echo "✓ Updated ~/.local/bin/git autoswitch shim"
    else
        ln -s "$DOTFILES_DIR/scripts/bin/git-autoswitch" ~/.local/bin/git
        echo "✓ Linked ~/.local/bin/git autoswitch shim"
    fi

    if [[ -e ~/.local/bin/git-local-patch && ! -L ~/.local/bin/git-local-patch ]]; then
        echo "⚠ Kept existing regular file: ~/.local/bin/git-local-patch"
    else
        ln -sf "$DOTFILES_DIR/scripts/bin/git-local-patch" ~/.local/bin/git-local-patch
        echo "✓ Linked ~/.local/bin/git-local-patch"
    fi
fi

# Ghostty config (macOS path)
if [[ "$DOTFILES_OS" == macos ]]; then
GHOSTTY_CONFIG_DIR="$HOME/Library/Application Support/com.mitchellh.ghostty"
GHOSTTY_CONFIG="$GHOSTTY_CONFIG_DIR/config"

if [[ -f "$GHOSTTY_CONFIG" && ! -L "$GHOSTTY_CONFIG" ]]; then
    ensure_backup_dir
    if [[ "$DRY_RUN" == true ]]; then
        echo "  → Would backup: $GHOSTTY_CONFIG"
    else
        cp "$GHOSTTY_CONFIG" "$BACKUP_DIR/ghostty-config"
        echo "✓ Backed up existing Ghostty config"
    fi
fi

if [[ "$DRY_RUN" == true ]]; then
    if [[ -L "$GHOSTTY_CONFIG" ]]; then
        echo "  → Would update: $GHOSTTY_CONFIG → $DOTFILES_DIR/config/ghostty/config"
    else
        echo "  → Would create: $GHOSTTY_CONFIG → $DOTFILES_DIR/config/ghostty/config"
    fi
else
    mkdir -p "$GHOSTTY_CONFIG_DIR"
    ln -sf "$DOTFILES_DIR/config/ghostty/config" "$GHOSTTY_CONFIG"
    echo "✓ Linked Ghostty config"
fi

fi  # End macOS Ghostty config

# Hammerspoon config (macOS): autoclicker hotkey
if [[ "$DOTFILES_OS" == macos ]]; then
    if [[ "$DRY_RUN" == true ]]; then
        echo "  → Would link: ~/.hammerspoon/init.lua → $DOTFILES_DIR/config/hammerspoon/init.lua"
    else
        mkdir -p "$HOME/.hammerspoon"
        ln -sf "$DOTFILES_DIR/config/hammerspoon/init.lua" "$HOME/.hammerspoon/init.lua"
        echo "✓ Linked Hammerspoon config"
    fi
fi

# Finicky (macOS): link router rules; the rules file is private because it names work domains
FINICKY_CONFIG="$HOME/.agents/repos/dotfiles/finicky.js"
if [[ "$DOTFILES_OS" == macos && -f "$FINICKY_CONFIG" ]]; then
    if [[ "$DRY_RUN" == true ]]; then
        echo "  → Would link: ~/.finicky.js → $FINICKY_CONFIG"
    else
        ln -sfn "$FINICKY_CONFIG" "$HOME/.finicky.js"
        echo "✓ Linked Finicky config"
    fi
fi

# Ghostty XDG config (in addition to macOS path)
XDG_GHOSTTY_DIR="$HOME/.config/ghostty"
XDG_GHOSTTY_CONFIG="$XDG_GHOSTTY_DIR/config"

if [[ -f "$XDG_GHOSTTY_CONFIG" && ! -L "$XDG_GHOSTTY_CONFIG" ]]; then
    ensure_backup_dir
    if [[ "$DRY_RUN" == true ]]; then
        echo "  → Would backup: $XDG_GHOSTTY_CONFIG"
    else
        cp "$XDG_GHOSTTY_CONFIG" "$BACKUP_DIR/ghostty-xdg-config"
        echo "✓ Backed up existing XDG Ghostty config"
    fi
fi

if [[ "$DRY_RUN" == true ]]; then
    if [[ -L "$XDG_GHOSTTY_CONFIG" ]]; then
        echo "  → Would update: $XDG_GHOSTTY_CONFIG → $DOTFILES_DIR/config/ghostty/config"
    else
        echo "  → Would create: $XDG_GHOSTTY_CONFIG → $DOTFILES_DIR/config/ghostty/config"
    fi
else
    mkdir -p "$XDG_GHOSTTY_DIR"
    ln -sf "$DOTFILES_DIR/config/ghostty/config" "$XDG_GHOSTTY_CONFIG"
    echo "✓ Linked XDG Ghostty config"
fi

# ============================================================================
# Cross-Platform Config Symlinks
# ============================================================================

config_symlinks() {
    local src="$1" dest="$2" label="$3"
    local dest_dir
    dest_dir="$(dirname "$dest")"
    if [[ -f "$dest" && ! -L "$dest" ]]; then
        ensure_backup_dir
        if [[ "$DRY_RUN" == true ]]; then
            echo "  → Would backup: $dest"
        else
            cp "$dest" "$BACKUP_DIR/$(basename "$dest_dir")-$(basename "$dest")"
            echo "✓ Backed up existing $label"
        fi
    fi
    if [[ "$DRY_RUN" == true ]]; then
        if [[ -L "$dest" ]]; then
            echo "  → Would update: $dest → $src"
        else
            echo "  → Would create: $dest → $src"
        fi
    else
        mkdir -p "$dest_dir"
        ln -sfn "$src" "$dest"
        echo "✓ Linked $label"
    fi
}

# WezTerm config (cross-platform path)
config_symlinks "$DOTFILES_DIR/config/wezterm/wezterm.lua" "$HOME/.wezterm.lua" "WezTerm config"

# git global config
#
# ~/.gitconfig is a real file, not a symlink, so that `git config --global`
# writes (safe.directory entries added by project hooks, IDEs, containers)
# land in this untracked file instead of the tracked dotfiles config.
git_config_include() {
    local src="$DOTFILES_DIR/config/git/gitconfig"
    local dest="$HOME/.gitconfig"
    local include_line="    path = $src"

    if [[ -f "$dest" && ! -L "$dest" ]] && grep -Fqx "$include_line" "$dest"; then
        [[ "$DRY_RUN" == true ]] && echo "  → git global config already includes dotfiles" \
            || echo "✓ git global config already includes dotfiles"
        return
    fi

    if [[ "$DRY_RUN" == true ]]; then
        if [[ -L "$dest" ]]; then
            echo "  → Would replace symlink $dest with a real file including $src"
        else
            echo "  → Would add include of $src to $dest"
        fi
        return
    fi

    local existing=""
    if [[ -f "$dest" && ! -L "$dest" ]]; then
        existing="$(cat "$dest")"
    fi

    rm -f "$dest"
    {
        echo "[include]"
        echo "$include_line"
        if [[ -n "$existing" ]]; then
            echo
            echo "$existing"
        fi
    } > "$dest"
    echo "✓ Linked git global config (include in real ~/.gitconfig)"
}

git_config_include

# npm: wait 7 days before a new version, in every npm and npx command
#
# ~/.npmrc is a real file, not a symlink: `npm login` writes its token there,
# and this repository is public.
npm_release_wait() {
    local dest="$HOME/.npmrc" line="min-release-age=7"
    if grep -qs '^min-release-age=' "$dest"; then
        [[ "$DRY_RUN" == true ]] && echo "  → npm already waits before a new version" \
            || echo "✓ npm already waits before a new version"
    elif [[ "$DRY_RUN" == true ]]; then
        echo "  → Would add $line to $dest"
    else
        (umask 077 && echo "$line" >> "$dest")
        echo "✓ npm waits 7 days before a new version"
    fi
}

npm_release_wait

# Yarn: a small program that runs the version a project names in package.json
#
# Yarn's own installer does the same and also adds a line to ~/.zshrc and ~/.bashrc.
yarn_switch() {
    local version="6.0.0-rc.25" bin="$HOME/.yarn/switch/bin/yarn" target sum tmp
    case "$(uname -sm)" in
        "Linux x86_64") target=x86_64-unknown-linux-musl sum=b2e3144884f33e20c25a7ecb8eabebe584ec3f7fed76166e9cc6753053524819 ;;
        "Darwin arm64") target=aarch64-apple-darwin sum=65afa9ced133e05afe094c859fc547d1633fe1527309d20aba2537a91d7d3025 ;;
        *) echo "⚠ Yarn: no download is set for $(uname -sm)"; return 0 ;;
    esac
    if [[ "$DRY_RUN" == true ]]; then
        echo "  → Would make sure that Yarn $version is in $bin"
        return 0
    fi
    if [[ "$("$bin" switch --version 2>/dev/null)" != "$version" ]]; then
        tmp=$(mktemp -d)
        if ! { curl -fsSL -o "$tmp/yarn.zip" "https://github.com/yarnpkg/zpm/releases/download/v$version/yarn-$target.zip" &&
            echo "$sum  $tmp/yarn.zip" | sha256sum -c - >/dev/null &&
            bsdtar -xf "$tmp/yarn.zip" -C "$tmp" yarn; }; then
            rm -rf "$tmp"
            echo "⚠ Yarn $version was not installed: the download failed or its checksum is wrong"
            return 0
        fi
        mkdir -p "${bin%/*}"
        mv -f "$tmp/yarn" "$bin"
        rm -rf "$tmp"
    fi
    mkdir -p "$HOME/.local/bin"
    ln -sfn "$bin" "$HOME/.local/bin/yarn"
    echo "✓ Yarn $version"
}

yarn_switch

# curl
config_symlinks "$DOTFILES_DIR/config/curl/curlrc" "$HOME/.curlrc" "curl config"

# ripgrep
config_symlinks "$DOTFILES_DIR/config/ripgrep/ripgreprc" "$HOME/.ripgreprc" "ripgrep config"

# yt-dlp
config_symlinks "$DOTFILES_DIR/config/yt-dlp/config" "$HOME/.config/yt-dlp/config" "yt-dlp config"

# aria2
config_symlinks "$DOTFILES_DIR/config/aria2/aria2.conf" "$HOME/.aria2/aria2.conf" "aria2 config"

# bottom
config_symlinks "$DOTFILES_DIR/config/bottom/bottom.toml" "$HOME/.config/bottom/bottom.toml" "bottom config"

# GitHub CLI
config_symlinks "$DOTFILES_DIR/config/gh/config.yml" "$HOME/.config/gh/config.yml" "gh config"

# Haruna: startup command that raises the volume slider cap to 200%
if [[ "$DOTFILES_OS" == linux ]]; then
    config_symlinks "$DOTFILES_DIR/config/haruna/custom-commands.conf" "$HOME/.config/haruna/custom-commands.conf" "Haruna custom commands"
fi

# Spicetify extensions. noHomeRedirect.js is the one enabled (Liked Songs at start, no Home redirect).
# The links alone do not activate anything: run `bash ~/dotfiles/scripts/spicetify-setup.sh` once.
config_symlinks "$DOTFILES_DIR/config/spicetify/Extensions/startLikedSongs.js" "$HOME/.config/spicetify/Extensions/startLikedSongs.js" "spicetify startLikedSongs extension"
config_symlinks "$DOTFILES_DIR/config/spicetify/Extensions/noHomeRedirect.js" "$HOME/.config/spicetify/Extensions/noHomeRedirect.js" "spicetify noHomeRedirect extension"

# VS Code (shared settings.json, different target per platform)
if [[ "$DOTFILES_OS" == macos ]]; then
    config_symlinks "$DOTFILES_DIR/config/vscode/settings.json" "$HOME/Library/Application Support/Code/User/settings.json" "VS Code settings"
    config_symlinks "$DOTFILES_DIR/config/vscode/keybindings.json" "$HOME/Library/Application Support/Code/User/keybindings.json" "VS Code keybindings"
else
    # Arch's `code` package is the OSS build and reads ~/.config/Code - OSS
    config_symlinks "$DOTFILES_DIR/config/vscode/settings.json" "$HOME/.config/Code - OSS/User/settings.json" "VS Code settings"
    config_symlinks "$DOTFILES_DIR/config/vscode/keybindings.json" "$HOME/.config/Code - OSS/User/keybindings.json" "VS Code keybindings"
fi

# ============================================================================
# macOS-Specific Symlinks
# ============================================================================

if [[ "$DOTFILES_OS" == macos ]]; then
    # IINA mpv config
    config_symlinks "$DOTFILES_DIR/config/iina/mpv.conf" "$HOME/Library/Application Support/iina/mpv.conf" "IINA mpv config"

    # Docker CLI (colima daemon): find the Homebrew compose plugin and use the keychain helper
    if [[ "$DRY_RUN" == true ]]; then
        echo "  → Would set cliPluginsExtraDirs and credsStore in ~/.docker/config.json"
    else
        mkdir -p ~/.docker
        python3 - "$HOME/.docker/config.json" <<'PY'
import json, os, sys
path = sys.argv[1]
config = json.load(open(path)) if os.path.exists(path) else {}
config.setdefault("cliPluginsExtraDirs", ["/opt/homebrew/lib/docker/cli-plugins"])
config.setdefault("credsStore", "osxkeychain")
json.dump(config, open(path, "w"), indent=2)
PY
    fi

    # Chrome recommended policies: the same file Linux installs under /etc/opt/chrome
    if [[ "$DRY_RUN" == true ]]; then
        python3 "$DOTFILES_DIR/scripts/chrome-policies-macos.py" --dry-run
    else
        python3 "$DOTFILES_DIR/scripts/chrome-policies-macos.py"
    fi

    # System preferences, the pinned Dock apps and the bloatware removal: the same
    # zsh commands a user can rerun by hand. macos-defaults asks for the sudo password.
    if [[ "$DRY_RUN" == true ]]; then
        echo "  → Would run: macos-defaults, macos-dock, macos-sidebar, macos-login-items, macos-debloat --yes"
        python3 "$DOTFILES_DIR/scripts/macos-app-settings.py" apply --dry-run || true
        echo "  → Would set default apps from config/utiluti/types.plist"
        echo "  → Would run: macos-disable-notification-sounds, Tips notifications off"
        echo "  → Would run: macos-disable-notification-center"
    else
        python3 "$DOTFILES_DIR/scripts/macos-app-settings.py" apply || true
        # Text and code files open in CotEditor. macOS asks once to confirm a few
        # types (plain text, property lists) that a system app owns.
        utiluti manage --type-file "$DOTFILES_DIR/config/utiluti/types.plist" \
            || echo "⚠️  Default apps not set; rerun: utiluti manage --type-file ~/dotfiles/config/utiluti/types.plist" >&2
        DOTFILES_OS=macos zsh -c 'source "$1" && macos-defaults && macos-dock && macos-sidebar && macos-login-items && macos-debloat --yes' \
            _ "$DOTFILES_DIR/zsh/functions/60-macos.zsh" \
            || echo "⚠️  macOS settings did not finish; rerun: macos-defaults && macos-dock && macos-sidebar && macos-login-items && macos-debloat --yes" >&2
        # Notification sounds off for every app in System Settings. It clicks through
        # System Settings, so the terminal needs Accessibility access first.
        zsh "$DOTFILES_DIR/scripts/macos-disable-notification-sounds.sh" \
            || echo "⚠️  Notification sounds not turned off; give the terminal Accessibility access, then rerun: macos-disable-notification-sounds" >&2
        zsh "$DOTFILES_DIR/scripts/macos-disable-notification-sounds.sh" --target allow --only Tips \
            || echo "⚠️  Tips notifications not turned off; rerun: macos-disable-notification-sounds --target allow --only Tips" >&2
        # Nothing kept in Notification Center for any app installed so far.
        "$DOTFILES_DIR/scripts/bin/notification-center-off" \
            || echo "⚠️  Notification Center not turned off; rerun: macos-disable-notification-center" >&2
    fi
fi

# Spotify audio settings (config/spotify/user-prefs), written only while Spotify is closed
if [[ "$DRY_RUN" == true ]]; then
    python3 "$DOTFILES_DIR/scripts/spotify-prefs.py" --dry-run || true
else
    python3 "$DOTFILES_DIR/scripts/spotify-prefs.py" || true
fi

# WebCatalog and its web apps (config/webcatalog), macOS only
if [[ "$DOTFILES_OS" == macos ]]; then
    if [[ "$DRY_RUN" == true ]]; then
        python3 "$DOTFILES_DIR/scripts/webcatalog-settings.py" --dry-run || true
    else
        python3 "$DOTFILES_DIR/scripts/webcatalog-settings.py" || true
    fi
fi

# Browser settings from config/<browser>/preferences.json (Brave: new tab page, toolbar
# buttons, privacy; Brave and Chrome: extensions on macOS; Chromium: remote debugging that
# asks before each connection), written into the browser's own files, so only while that
# browser is closed.
for browser in brave chrome chromium; do
    if [[ "$DRY_RUN" == true ]]; then
        python3 "$DOTFILES_DIR/scripts/browser-prefs.py" "$browser" --dry-run || true
    else
        python3 "$DOTFILES_DIR/scripts/browser-prefs.py" "$browser" || true
    fi
done

# Logbook helpers (both machines): `apps` prints the applications tracker, `chatgpt-import` and `gemini-import` import ChatGPT and Gemini exports
for script in apps chatgpt-import gemini-import; do
    config_symlinks "$DOTFILES_DIR/scripts/bin/$script" "$HOME/.local/bin/$script" "$script"
done

# ============================================================================
# Linux-Specific Config Symlinks
# ============================================================================

if [[ "$DOTFILES_OS" == linux ]]; then
    # Brave and Chrome GPU flags (one file each: only Chrome gets the WebGPU game flags)
    config_symlinks "$DOTFILES_DIR/linux/brave-flags.conf" "$HOME/.config/brave-flags.conf" "Brave flags"
    config_symlinks "$DOTFILES_DIR/linux/chrome-flags.conf" "$HOME/.config/chrome-flags.conf" "Chrome flags"
    config_symlinks "$DOTFILES_DIR/linux/chromium-flags.conf" "$HOME/.config/chromium-flags.conf" "Chromium flags (CDP port 9223)"
    config_symlinks "$DOTFILES_DIR/linux/spotify-flags.conf" "$HOME/.config/spotify-flags.conf" "Spotify flags"

    # Portal only starts once the session has WAYLAND_DISPLAY (else it picks gtk.portal and Dolphin aborts)
    config_symlinks "$DOTFILES_DIR/linux/systemd/xdg-desktop-portal.service.d/require-session.conf" "$HOME/.config/systemd/user/xdg-desktop-portal.service.d/require-session.conf" "Portal session condition"

    # DrKonqi: drop Playwright browser crash notifications, cap each launcher at 10 min
    config_symlinks "$DOTFILES_DIR/linux/systemd/drkonqi-coredump-launcher@.service.d/playwright-filter.conf" "$HOME/.config/systemd/user/drkonqi-coredump-launcher@.service.d/playwright-filter.conf" "DrKonqi Playwright filter unit"
    config_symlinks "$DOTFILES_DIR/linux/systemd/drkonqi-coredump-launcher@.service.d/runtime-limit.conf" "$HOME/.config/systemd/user/drkonqi-coredump-launcher@.service.d/runtime-limit.conf" "DrKonqi runtime limit"
    config_symlinks "$DOTFILES_DIR/linux/bin/drkonqi-launcher-filter" "$HOME/.local/bin/drkonqi-launcher-filter" "DrKonqi Playwright filter"

    # Spectacle draws on the CPU, so a full NVIDIA card (ComfyUI) cannot crash screenshots; recordings need its EGL on KWin's GPU
    [[ "$DRY_RUN" == true ]] || rm -f "$HOME/.config/systemd/user/app-org.kde.spectacle.service.d/amd-gpu.conf"
    config_symlinks "$DOTFILES_DIR/linux/systemd/app-org.kde.spectacle.service.d/software-render.conf" "$HOME/.config/systemd/user/app-org.kde.spectacle.service.d/software-render.conf" "Spectacle CPU drawing"

    # WezTerm (every agent session and its tests): throttle at 55% of RAM, kill inside WezTerm only at 70%, keep other tabs alive
    config_symlinks "$DOTFILES_DIR/linux/systemd/app-org.wezfurlong.wezterm@.service.d/memory-cap.conf" "$HOME/.config/systemd/user/app-org.wezfurlong.wezterm@.service.d/memory-cap.conf" "WezTerm memory cap"
    config_symlinks "$DOTFILES_DIR/linux/systemd/app-org.wezfurlong.wezterm@server.service" "$HOME/.config/systemd/user/app-org.wezfurlong.wezterm@server.service" "WezTerm tab server unit"
    config_symlinks "$DOTFILES_DIR/linux/systemd/wezterm-mem-guard.service" "$HOME/.config/systemd/user/wezterm-mem-guard.service" "WezTerm memory guard unit"
    config_symlinks "$DOTFILES_DIR/linux/bin/wezterm-mem-guard" "$HOME/.local/bin/wezterm-mem-guard" "WezTerm memory guard"


    # Autoclicker (Ctrl+Alt+. toggles it through the desktop entry)
    config_symlinks "$DOTFILES_DIR/linux/systemd/autoclicker.service" "$HOME/.config/systemd/user/autoclicker.service" "Autoclicker unit"
    config_symlinks "$DOTFILES_DIR/linux/bin/ydotool-autoclick-toggle" "$HOME/.local/bin/ydotool-autoclick-toggle" "Autoclicker toggle"
    config_symlinks "$DOTFILES_DIR/linux/desktop-overrides/autoclicker-toggle.desktop" "$HOME/.local/share/applications/autoclicker-toggle.desktop" "Autoclicker desktop entry"

    # Keep the free Render e2e-casebook demo awake
    config_symlinks "$DOTFILES_DIR/linux/systemd/demo-wake-ping.service" "$HOME/.config/systemd/user/demo-wake-ping.service" "Demo wake ping unit"
    config_symlinks "$DOTFILES_DIR/linux/systemd/demo-wake-ping.timer" "$HOME/.config/systemd/user/demo-wake-ping.timer" "Demo wake ping timer"

    # Daily check that privmac sent no diagnostics to Apple and keeps its ad identifier off
    config_symlinks "$DOTFILES_DIR/linux/bin/privmac-telemetry-check" "$HOME/.local/bin/privmac-telemetry-check" "privmac telemetry check"
    config_symlinks "$DOTFILES_DIR/linux/systemd/privmac-telemetry-check.service" "$HOME/.config/systemd/user/privmac-telemetry-check.service" "privmac telemetry check unit"
    config_symlinks "$DOTFILES_DIR/linux/systemd/privmac-telemetry-check.timer" "$HOME/.config/systemd/user/privmac-telemetry-check.timer" "privmac telemetry check timer"

    # Every 3 days: notify when watched upstream reports change
    config_symlinks "$DOTFILES_DIR/linux/bin/upstream-reports-watch" "$HOME/.local/bin/upstream-reports-watch" "upstream reports watch"
    config_symlinks "$DOTFILES_DIR/linux/systemd/upstream-reports-watch.service" "$HOME/.config/systemd/user/upstream-reports-watch.service" "upstream reports watch unit"
    config_symlinks "$DOTFILES_DIR/linux/systemd/upstream-reports-watch.timer" "$HOME/.config/systemd/user/upstream-reports-watch.timer" "upstream reports watch timer"

    # Keep Wayland clipboard contents after the source app exits (no 0-byte Spectacle captures)
    config_symlinks "$DOTFILES_DIR/linux/systemd/wl-clip-persist.service" "$HOME/.config/systemd/user/wl-clip-persist.service" "wl-clip-persist unit"
    if [[ "$DRY_RUN" != true ]]; then
        systemctl --user daemon-reload
        systemctl --user enable --now demo-wake-ping.timer
        systemctl --user enable --now privmac-telemetry-check.timer
        systemctl --user enable --now upstream-reports-watch.timer
        systemctl --user enable wl-clip-persist.service
        systemctl --user enable --now wezterm-mem-guard.service
    fi

    # Personal scripts
    for script in ark-extract-delete check-browser-logout-hook chrome-launch comfyui cpu-uv-check cpu-uv-test hw-log photo-dupes photo-shrink sgsearch video-shrink; do
        config_symlinks "$DOTFILES_DIR/linux/bin/$script" "$HOME/.local/bin/$script" "$script"
    done

    # Logout hook: SIGTERM browsers before Plasma closes their windows (KDE bug 514571)
    config_symlinks "$DOTFILES_DIR/linux/bin/plasma-shutdown-browsers" "$HOME/.local/bin/plasma-shutdown-browsers" "Browser logout hook"
    config_symlinks "$DOTFILES_DIR/linux/dbus/org.kde.Shutdown.service" "$HOME/.local/share/dbus-1/services/org.kde.Shutdown.service" "org.kde.Shutdown override"

    # Desktop overrides (Wayland for Electron apps)
    config_symlinks "$DOTFILES_DIR/linux/desktop-overrides/code-oss.desktop" "$HOME/.local/share/applications/code-oss.desktop" "Code - OSS desktop"
    config_symlinks "$DOTFILES_DIR/linux/desktop-overrides/standard-notes.desktop" "$HOME/.local/share/applications/standard-notes.desktop" "Standard Notes desktop"
    config_symlinks "$DOTFILES_DIR/linux/desktop-overrides/standard-notes.desktop" "$HOME/.config/autostart/standard-notes.desktop" "Standard Notes autostart"
    config_symlinks "$DOTFILES_DIR/linux/desktop-overrides/filen-desktop.desktop" "$HOME/.local/share/applications/filen-desktop.desktop" "Filen Desktop desktop"
    config_symlinks "$DOTFILES_DIR/linux/desktop-overrides/google-chrome.desktop" "$HOME/.local/share/applications/google-chrome.desktop" "Google Chrome open-file limit"
    config_symlinks "$DOTFILES_DIR/linux/autostart/google-chrome.desktop" "$HOME/.config/autostart/google-chrome.desktop" "Google Chrome autostart"
    config_symlinks "$DOTFILES_DIR/linux/autostart/chromium.desktop" "$HOME/.config/autostart/chromium.desktop" "Chromium autostart"
    config_symlinks "$DOTFILES_DIR/linux/autostart/discord.desktop" "$HOME/.config/autostart/discord.desktop" "Discord autostart"

    config_symlinks "$DOTFILES_DIR/linux/desktop-overrides/org.wezfurlong.wezterm.desktop" "$HOME/.local/share/applications/org.wezfurlong.wezterm.desktop" "WezTerm reconnect launcher"

    # Link router (Finicky equivalent) as the default browser; the rules file is private because it names work domains
    URL_ROUTER="$HOME/.agents/repos/dotfiles/url-router"
    if [[ -f "$URL_ROUTER" ]]; then
        config_symlinks "$URL_ROUTER" "$HOME/.local/bin/url-router" "URL router"
        config_symlinks "$DOTFILES_DIR/linux/desktop-overrides/url-router.desktop" "$HOME/.local/share/applications/url-router.desktop" "URL router desktop entry"
        if [[ "$DRY_RUN" != true ]]; then
            update-desktop-database "$HOME/.local/share/applications"
            xdg-settings set default-web-browser url-router.desktop
        fi
    fi
fi

# p10k prompt theme
if [[ -f "$HOME/.p10k.zsh" && ! -L "$HOME/.p10k.zsh" ]]; then
    ensure_backup_dir
    if [[ "$DRY_RUN" == true ]]; then
        echo "  → Would backup: ~/.p10k.zsh"
    else
        cp "$HOME/.p10k.zsh" "$BACKUP_DIR/p10k.zsh"
        echo "✓ Backed up existing .p10k.zsh"
    fi
fi
config_symlinks "$DOTFILES_DIR/zsh/p10k.zsh" "$HOME/.p10k.zsh" "p10k theme"

# Add to .zshrc if not present
if ! grep -q "zsh-dotfiles-loader.zsh" ~/.zshrc 2>/dev/null; then
    if [[ "$DRY_RUN" == true ]]; then
        echo ""
        echo "Shell integration:"
        echo "  → Would add to ~/.zshrc: source ~/.config/zsh-dotfiles-loader.zsh"
    else
        echo "" >> ~/.zshrc
        echo "# Load dotfiles functions" >> ~/.zshrc
        echo 'source ~/.config/zsh-dotfiles-loader.zsh' >> ~/.zshrc
        echo "✓ Added loader to ~/.zshrc"
    fi
fi

# Add to .zshenv if not present so non-interactive shells (agent sessions)
# also get the git push auto-switch wrapper
if ! grep -q "zsh-git-autoswitch.zsh" ~/.zshenv 2>/dev/null; then
    if [[ "$DRY_RUN" == true ]]; then
        echo "  → Would add to ~/.zshenv: source ~/.config/zsh-git-autoswitch.zsh"
    else
        echo "" >> ~/.zshenv
        echo "# Load git push auto-switch wrapper" >> ~/.zshenv
        echo 'source ~/.config/zsh-git-autoswitch.zsh' >> ~/.zshenv
        echo "✓ Added git-autoswitch source to ~/.zshenv"
    fi
fi

# Pre-download gitstatus binary to prevent console output on first run
# This ensures gitstatusd is ready before the first interactive shell session
if [[ "$DRY_RUN" == false ]]; then
    GITSTATUS_CACHE="$HOME/.cache/gitstatus"
    ARCH=$(uname -m)
    
    # Platform-aware binary name
    case "$DOTFILES_OS" in
        macos) gs_os="darwin" ;;
        linux) gs_os="linux" ;;
    esac
    
    if [[ ! -f "$GITSTATUS_CACHE/gitstatusd-${gs_os}-$ARCH" ]]; then
        # Try multiple locations where powerlevel10k might be installed
        p10k_paths=(
            "$HOME/.zinit/plugins/romkatv---powerlevel10k"
            "/opt/homebrew/opt/powerlevel10k"
            "/usr/local/opt/powerlevel10k"
            "/usr/share/zsh/plugins/powerlevel10k"
        )
        
        for p10k_path in "${p10k_paths[@]}"; do
            if [[ -f "$p10k_path/gitstatus/install" ]]; then
                echo "Pre-caching gitstatus binary..."
                mkdir -p "$GITSTATUS_CACHE"
                # Run install script silently (downloads prebuilt binary)
                (cd "$p10k_path/gitstatus" && CC='' CXX='' ./install -f >/dev/null 2>&1) || true
                
                if [[ -f "$GITSTATUS_CACHE/gitstatusd-${gs_os}-$ARCH" ]]; then
                    echo "✓ Gitstatus binary cached"
                fi
                break
            fi
        done
    fi
fi

# Count available functions
func_count=$(find "$DOTFILES_DIR/zsh/functions" -name "*.zsh" -type f 2>/dev/null | wc -l | tr -d ' ')

if [[ "$DRY_RUN" == true ]]; then
    echo ""
    echo "📝 Dry run complete - No changes made"
    echo "Run without --dry-run to install"
else
    echo ""
    echo "✅ Dotfiles installed"
    echo "✓ Functions loaded: $func_count"
    echo ""
    echo "Run: dotfiles-doctor if anything fails"
    if [[ "$DOTFILES_OS" == macos ]]; then
        echo "Log out and back in so every macOS setting takes effect"
        echo "Run: macos-system-analysis to review services"
        echo ""
        echo "📌 TG Pro (paid license, not installed automatically): brew install --cask tg-pro && macos-app-settings apply, then open it, activate it and set the fan rules in docs/install.md"
    elif [[ "$DOTFILES_OS" == linux ]]; then
        echo "Run: pacup to update all packages"
        echo "Run: pacman-optimize to optimize pacman.conf"
        echo "Run: kde-defaults to apply KDE Plasma 6 preferences"
        echo "Run: kde-audit-effects to verify disabled effects"
    fi
fi

if [[ "${NTFY_FAILED:-false}" == true ]]; then
    echo ""
    echo "⚠️  ntfy was not installed; rerun: bash $DOTFILES_DIR/scripts/install-ntfy.sh" >&2
fi
