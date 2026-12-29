# Installation Guide

## Prerequisites

### macOS
- **macOS** - Tested on macOS Sonoma and later
- **zsh** - Default shell on macOS (pre-installed)
- **Homebrew** - Will be auto-installed by `./install.sh` if not present

### Linux (EndeavourOS / Arch)
- **EndeavourOS** with KDE Plasma (or Arch Linux)
- **systemd** user session (default on EndeavourOS)
- Run `sudo pacman -Syu` to update the system
- Install git: `sudo pacman -S git`

## Quick Start

```bash
# 1. Clone repository
git clone https://github.com/bartech-lab/dotfiles.git ~/dotfiles
cd ~/dotfiles

# 2. Run installer (handles everything)
./install.sh

# 3. Restart terminal or reload
source ~/.zshrc
```

The installer will:
- On macOS: Install Homebrew, install all dependencies via `brew bundle`
- On macOS: Write the Chrome recommended policies (the same file Linux installs) into the `com.google.Chrome` defaults. macOS Chrome blocks three of them outside MDM (search engine, startup pages, usage statistics); the script names them to set once by hand
- Write the browser settings from `config/brave/`, `config/chrome/` and `config/chromium/` into each browser's own files, only while that browser is closed (rerun `python3 ~/dotfiles/scripts/browser-prefs.py brave`, `chrome` or `chromium` after quitting it). Chromium gets the switch of `chrome://inspect/#remote-debugging`: a local tool may ask to see its tabs, and Chromium asks you each time. On macOS the browser also offers the tracked extensions at its next start. On macOS the hourly LaunchAgent `com.bartech.chrome-share-extensions` also offers every extension installed by hand in one Chrome profile to all other profiles, at the next Chrome start
- On macOS: Point the Docker CLI at the Homebrew compose plugin and the keychain credential helper (`~/.docker/config.json`, existing keys kept)
- On macOS: Write the tracked app settings from `config/macos-apps` (a sandboxed app, such as LocalSend, only after its first start)
  - TG Pro is installed by hand (paid license): `brew install --cask tg-pro && macos-app-settings apply`, then open it. Applying before the first start means TG Pro starts with the tracked settings. Its fan rules are not tracked: they point at sensors by number, and the numbers differ between Mac models. On a new Mac set them by hand in TG Pro Settings > Fan: tick "Use Auto Boost instead of Auto Max", add All Fans 40% above 60°C and 100% above 70°C on Highest CPU, plus 100% above 95°C on Any Sensor, click Copy all to Battery, then pick Auto Boost in the menu
- On macOS, by hand for every calendar account you add: Calendar > Settings > Accounts > Refresh Calendars > Every 1 minute. Google does not push changes to Calendar.app, and macOS has no default for new accounts. `scripts/validate-setup.sh` warns about any account left slower
- On macOS: Open text and code files in CotEditor (`config/utiluti/types.plist`). macOS asks once to confirm plain text and property lists
- On macOS: Run `macos-defaults` (asks for the sudo password), `macos-dock`, `macos-sidebar`, `macos-login-items` and `macos-debloat --yes`, which deletes GarageBand, iMovie, Keynote, Pages and Numbers
- On macOS: Run `macos-disable-notification-sounds`, which turns off the notification sound for every app in System Settings. and turns Tips notifications off. The terminal needs Accessibility access first; without it the installer prints the command to rerun. Then run `macos-disable-notification-center`, which keeps every app out of Notification Center
- On Linux: Install yay AUR helper, install packages via `pacman` and `yay`
- Enable daily Homebrew autoupdate for formulae (macOS) or systemd timers (Linux)
- Link dotfiles functions loader
- Link `~/.gitignore_global` to the tracked file in `~/dotfiles/config/git/gitignore_global`
- Auto-install any missing critical dependencies
- Check and report status

### Linux Installation

```bash
# 1. Clone repository
git clone https://github.com/bartech-lab/dotfiles.git ~/dotfiles
cd ~/dotfiles

# 2. Run installer (handles everything)
./install.sh

# 3. Log out and back in (to start zsh as default shell)
# Or manually: source ~/.zshrc
```

The Linux installer will:
- Install `yay` (AUR helper)
- Install all packages from `linux/pkglist/pacman.txt` via `pacman`
- Install AUR packages from `linux/pkglist/aur.txt` via `yay`
- Install fnm (Node.js version manager)
- Set zsh as your default shell
- Set up systemd user timers for git auto-pull and heartbeat

After install, apply KDE preferences and the panel layout:
```bash
kde-defaults
kde-settings
kde-panel
```

Update all packages:
```bash
pacup
```

## Global Git Config

`~/.gitconfig` is a real file, not a symlink. `./install.sh` writes it with a single
include:

```ini
[include]
    path = ~/dotfiles/config/git/gitconfig
```

The tracked settings live in `config/git/gitconfig` and load through that include.

Any `git config --global` write then lands in `~/.gitconfig`, which is untracked, instead
of the tracked file. Project hooks, IDEs and containers add `safe.directory` entries that
way, and `--add` never deduplicates, so a symlink would collect a new line on every
checkout, merge and rebase.

Personal overrides still belong in `~/.gitconfig.local`, which `config/git/gitconfig`
includes.

Re-running `./install.sh` keeps an existing `~/.gitconfig` and its entries. It only adds
the include line when missing.

## npm

`./install.sh` adds `min-release-age=7` to `~/.npmrc`: npm and npx skip versions younger
than 7 days, because most hijacked releases are noticed in that time.
Versions that are already in a lockfile install as before.

- For an urgent fix, add `--min-release-age=0` to the command. Look at that release first.
- `~/.npmrc` is a real file, not a symlink: `npm login` writes its token there, and this
  repository is public.

## Yarn

`./install.sh` puts a small `yarn` program into `~/.yarn/switch/bin` and links it from
`~/.local/bin`. It downloads and runs the Yarn version that a project names under
`packageManager` in its `package.json`.

- Yarn's own installer is not used, because it also adds a line to `~/.zshrc` and `~/.bashrc`.
- The version and the checksums are in `yarn_switch` in `install.sh`. A project can use a newer
  Yarn without a change there.

## Global Git Ignore

The repo tracks a global Git ignore file at `config/git/gitignore_global`.

During install, `./install.sh`:
- Backs up an existing non-symlink `~/.gitignore_global`
- Symlinks `~/.gitignore_global` to `~/dotfiles/config/git/gitignore_global`
- Runs `git config --global core.excludesfile ~/.gitignore_global` if not already set

This keeps your personal global ignore rules versioned in dotfiles while preserving the standard Git location.

Current defaults include:
- OS files: `.DS_Store`, `._*`, `Thumbs.db`
- Editor temp files: `*~`, `*.swp`, `*.swo`
- Python bytecode: `__pycache__/`, `*.pyc`
- Local AI/tool directories: `.agent-browser/`, `.llm/`, `.opencode/`, `.playwright-mcp/`, plus `.skill-lock.json`
- Local-only files: `*.local.md`, `*.local.json`, `.env.local`, and the `.gitconfig-*` identity files

`.claude/`, `.mcp.json`, `AGENTS.md`, and `CLAUDE.md` are deliberately not ignored globally, because repositories track them.

This is handled automatically by `./install.sh`. To set it manually:

```bash
git config --global core.excludesfile ~/.gitignore_global
```

## What Gets Installed

### Shell Replacements

`./install.sh` installs these tools. Only `ls`, `ll`, `lt`, `top`, `du`, and `df` are aliased; call the others by name:

| Command | What You Get | Why It's Better |
|---------|--------------|-----------------|
| `ls`, `ll`, `lt` | `eza` | Icons, git status, tree view |
| `rg` | ripgrep | Fast grep replacement (use `rg`, not aliased to `grep`)
| `find` | `fd` | Simpler syntax, very fast file discovery |
| `sed` (simple replace) | `sd` | Cleaner find/replace workflow |
| JSON parsing | `jq` | Machine-readable JSON transformations |
| YAML parsing | `yq` | Structured YAML queries and updates |
| `top` | `btm` (bottom) | Graphs, process tree, mouse support |
| `du` | `dust` | Visual disk usage, sorted by size |
| `df` | `duf` | Colorful, sortable disk free |

### Automation Toolchain Verification

After install, verify the preferred CLI automation stack is available:

```bash
which rg fd sd jq yq git gh
```

All commands should resolve to valid paths.

### Media Processing

Ready-to-use video/image processing:
- `optimize-images` - Batch optimize JPEG/PNG
- `dng-to-jpg` - Convert DNG raw files to JPEG
- `video-to-gif` - Convert videos to animated GIFs
- `video-remux` - Lossless container conversion
- `video-encode-cpu/gpu` - H.265 encoding

### Development Tools

- `extract` - Universal archive extractor
- `archive` - Create reproducible archives
- `git-cleanup`, `git-open` - Git helpers
- `brewup` - Homebrew maintenance
- `git-auto-pull` - Automatic background repo syncing

See [functions.md](functions.md) for full command reference.

## Git Auto-Pull

`./install.sh` sets up automatic git repository syncing on both platforms. On macOS, `bash ~/dotfiles/git-auto-pull/setup.sh` reinstalls the agent alone.

This sets up a background service that:
- Fast-forwards configured branches in repos every hour
- Logs updates to `pull.log` and failures to `error.log`
- Supports different main branches per repo
- Is machine-specific (configure once per machine)

See [dev.md](dev.md#git-auto-pull) for configuration details.

## Optional: LaunchAgent Heartbeat Setup

If you want a quick way to confirm user LaunchAgents are alive on this machine:

```bash
cd ~/dotfiles/launchd-heartbeat
bash setup.sh
```

This sets up a background service that:
- Runs every hour
- Checks selected LaunchAgent labels
- Writes status snapshots to `~/.config/launchd-heartbeat/heartbeat.log`

See [LaunchAgent Heartbeat README](../launchd-heartbeat/README.md) for details.

## AI Agent Keep-Awake (ai-caffeine)

Installed automatically by `./install.sh` on both platforms. While `claude`,
`codex`, or `omp` processes run, it prevents system sleep (and screen lock on
Linux/KDE); when the last agent exits, normal sleep behavior returns.

Manual install or reinstall after pulling changes:

```bash
cd ~/dotfiles/ai-caffeine
bash setup.sh
```

See [ai-caffeine README](../ai-caffeine/README.md) for mechanisms and tuning.

## Mic and camera defaults for every app (macOS)

Installed automatically by `./install.sh` on macOS. A LaunchAgent gives every
app Voice Isolation and Portrait, with Center Stage and gesture reactions off.
It keeps settings you change later in the menu-bar video menu, and puts back
what macOS resets. Check with `~/dotfiles/mic-camera-defaults/mic-camera-defaults --status`.

See [mic-camera-defaults README](../mic-camera-defaults/README.md) for limits.

## Apple diagnostics uploads (macOS)

macOS uploads its resource reports (`*.diag`) and shutdown-stall reports to
Apple once a day, even with "Share Mac Analytics" off. Two layers stop this:

- `./install.sh` installs the LaunchAgent `com.bartech.diag-report-cleanup`. Every
  5 minutes it deletes every report in `/Library/Logs/DiagnosticReports` except
  crash reports (`*.ips`), which the analytics switch does hold back.
- `macos-defaults` blocks `radarsubmissions.apple.com` in `/etc/hosts`. This also
  blocks Feedback Assistant uploads.

The LaunchAgent `com.bartech.ad-identifier-off` turns the advertising identifier
off again every 5 minutes, because the daily Apple account sync turns it back on.

The LaunchAgent `com.bartech.siri-suggestions-off` runs hourly. It adds every
installed app to the Siri Suggestions & Privacy lists, so an app installed after
`macos-defaults` also stops "Learn from this App" and "Show Siri Suggestions in App".
On Linux, `privmac-telemetry-check.timer` checks privmac daily at 15:30 and
notifies only when an upload went through or the identifier is still on after 6 minutes.

## Spotify settings

`install.sh` writes `config/spotify/user-prefs` (very high quality, no normalization, no automix) into each
signed-in Spotify user's prefs, only while Spotify is closed. On a new machine sign in once, quit Spotify, then run
`python3 ~/dotfiles/scripts/spotify-prefs.py`.

## WebCatalog settings

On macOS `install.sh` writes `config/webcatalog/global.json` into WebCatalog's own settings and
`config/webcatalog/<slug>.json` into that web app's settings (Proton Mail: tab bar only with several tabs, no
toolbar). An app is skipped until it was installed and signed in once; then run
`python3 ~/dotfiles/scripts/webcatalog-settings.py`.

## Optional: Spicetify (Spotify theme and extensions)

`install.sh` links the extensions from `config/spicetify/Extensions/` but changes nothing in Spotify. After installing
Spicetify's Marketplace (it provides the `marketplace` theme), run `bash ~/dotfiles/scripts/spicetify-setup.sh` once:
it sets the archpc settings (Marketplace theme, Deep colours, `noHomeRedirect.js`) and applies them.

## Optional: Game Mode (gaming-mode, Linux only)

Not installed by `./install.sh`. `gaming` (or Meta+Shift+G) stops Docker, heavy
timers and monitor apps before a game; running it again restores what it stopped.

```bash
bash ~/dotfiles/gaming-mode/setup.sh
```

The same script links the Path of Exile 2 session recorder (`gamelog`, `poe2-session`). To use it,
point the game's desktop icon at `~/.local/bin/poe2-session` and run `gamelog install-env` once.

See [gaming-mode README](../gaming-mode/README.md).

## Fresh macOS Setup

On a completely fresh macOS machine:

1. **Install Command Line Tools** (if needed):
   ```bash
   xcode-select --install
   ```

2. **Clone and install**:
   ```bash
   git clone https://github.com/bartech-lab/dotfiles.git ~/dotfiles
   cd ~/dotfiles
   ./install.sh
   ```

3. **Log out and back in** - macOS applies some settings (animations, Dock, menu bar) only at login.

4. **Validate setup** (optional but recommended):
   ```bash
   ~/dotfiles/scripts/validate-setup.sh
   ```
   
   This verifies all components are installed correctly and checks for instant prompt compatibility.

The installer handles:
- Installing Homebrew
- Installing all Brewfile dependencies
- Installing `~/.config/brew-autoupdate/brew-autoupdate` and its LaunchAgent `com.user.brewautoupdate`, run once per day
- Linking all function files
- Verifying critical dependencies
- Setting up shell integration

## Migrating to a New Mac

Two scripts handle machine-to-machine migration:

### On Old Machine

```bash
SSH_ARCHIVE_PASSWORD='<password>' ~/dotfiles/scripts/migrate-backup.sh
```

`SSH_ARCHIVE_PASSWORD` encrypts the SSH key archive (AES-256 with PBKDF2, through
`/usr/bin/openssl`, which reads it from the environment, not the command line).
Both scripts stop when it is unset and there are SSH keys to back up or restore.
Restore never overwrites an existing `~/.ssh` file that differs from the backup;
it names each one it kept. It still reads older `ssh-keys.zip` backups.

Creates `~/migration-backup.tar.gz` containing:
- **npm global packages** - List of globally installed npm packages
- **SSH keys (encrypted)** - `ssh-keys.tar.enc`, encrypted with `SSH_ARCHIVE_PASSWORD`
- **Ghostty terminal config** - Terminal emulator settings
- **Comprehensive macOS defaults script** - Complete backup of 30+ system preferences including:
  - Dock behavior (auto-hide, animation speed, recent apps)
  - Finder settings (path bar, status bar, extensions, .DS_Store behavior)
  - Screenshot preferences (location, format, shadows)
  - Keyboard settings (key repeat, press-and-hold, full access)
  - Typing preferences (auto-correct, smart quotes, auto-capitalization)
  - UI settings (window resize, scrollbars, save panels)
  - Trackpad settings (tap to click)
- **Installed apps list** - For reference when redownloading App Store apps

### On New Machine

```bash
# Clone dotfiles first (use HTTPS if SSH not set up yet)
git clone https://github.com/bartech-lab/dotfiles.git ~/dotfiles

# Run restore with the archive
SSH_ARCHIVE_PASSWORD='<password>' ~/dotfiles/scripts/migrate-restore.sh ~/migration-backup.tar.gz
```

The restore script:
1. Installs Rosetta (Apple Silicon)
2. Installs Xcode CLI tools
3. Installs Homebrew
4. Restores SSH keys
5. Runs dotfiles installer
6. Restores Ghostty config
7. **Applies comprehensive macOS defaults** - Restores all your system preferences from the backup (or applies dotfiles defaults if no backup found)

The macOS defaults restoration includes all your custom settings for Dock, Finder, Screenshots, Keyboard, Trackpad, and UI behavior.

### Manual Steps (not automated)

- **Chrome bookmarks**: Export manually at `chrome://bookmarks`
- **App Store apps**: Review list and redownload with new Apple ID

## Updating

To update packages:
```bash
brew bundle --file=~/dotfiles/Brewfile
```

To enable the same automatic daily updates manually:

```bash
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.user.brewautoupdate.plist
```

The agent upgrades formulae only. Upgrade casks from a terminal with `brewup`.
A launchd job has no responsible app bundle, so macOS attributes an unattended
`brew upgrade --cask` to Homebrew's Ruby interpreter and adds a row named `ruby`
to System Settings > Privacy & Security > App Management, one per portable-ruby
release. Running `brewup` in a terminal attributes it to the terminal instead.

To get latest dotfiles changes:
```bash
cd ~/dotfiles && git pull
```

## Troubleshooting

### Missing dependencies after install

Run the install script again - it will auto-install any missing critical dependencies:
```bash
./install.sh
```

### Functions not loading

Check that the loader is sourced in `~/.zshrc`:
```bash
grep "zsh-dotfiles-loader" ~/.zshrc
```

Should show: `source ~/.config/zsh-dotfiles-loader.zsh`

### Homebrew not found

On Apple Silicon Macs, ensure Homebrew is in PATH:
```bash
echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >> ~/.zprofile
```

Then restart your terminal.

### PATH ordering issues

For media functions to work correctly, mozjpeg must be found before the system's cjpeg:

```bash
# Verify path order
which -a cjpeg
# Should show mozjpeg version FIRST:
# /opt/homebrew/opt/mozjpeg/bin/cjpeg
# /opt/homebrew/bin/cjpeg
```

See [troubleshooting](../README.md#troubleshooting) for more.

## Uninstallation

To remove dotfiles:

```bash
# Remove the source line from ~/.zshrc
# The loader symlink can stay (harmless)
# Remove the dotfiles directory
rm -rf ~/dotfiles

# Optional: remove Brewfile packages manually
# (Homebrew doesn't have a reverse-bundle command)
```

## Next Steps

- Check out [functions.md](functions.md) for all available commands
- Read [architecture.md](architecture.md) to understand how it works
- Set up your fonts for powerlevel10k (see troubleshooting)
- Explore optional tools: `fzf`, `zoxide` (add to `~/.zshrc` to enable)
