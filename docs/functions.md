# Functions Reference

Complete reference for all shell functions and aliases.

## Shell startup

The prompt appears after shell initialization finishes. Powerlevel10k instant prompt is disabled.
Wait for the prompt before entering commands. Ctrl+C during startup can leave functions and plugins unloaded.
If startup was interrupted, run `exec zsh -l` from the idle prompt to start a fresh shell.
Disabling instant prompt does not remove delays in startup commands.
Completion initialization removes duplicate search paths before checking its cache. Security checks remain enabled.
The completion dump is reused for 24 hours and recompiled to `.zcompdump.zwc`. A full rescan runs when the dump is older.
Run `rm ~/.zcompdump*` after installing a tool whose completions must appear before the next daily rescan.
Measured on macOS: interactive zsh startup fell from about 750 ms to about 130 ms, and a new WezTerm tab reaches the prompt in about 300 ms.

## Modern CLI Replacements

These replace default macOS commands with modern alternatives:

### File Listing (eza)

| Command | Description |
|---------|-------------|
| `ls` | List files with icons, directories first |
| `ll` | Detailed list with icons, human-readable sizes |
| `lt` | Tree view (2 levels deep) with icons |

**Examples:**
```bash
ls                    # Basic listing
ls -la               # All files including hidden
ll                   # Detailed view
lt                   # Tree view
lt -L 3              # Tree with 3 levels
```

### Text Search (ripgrep)

**Note:** Not aliased to `grep` to avoid breaking scripts. Use `rg` directly.

| Command | Description |
|---------|-------------|
| `rg` | Fast search with smart defaults |

**Examples:**
```bash
rg "pattern"           # Search in current directory
rg -i "pattern"        # Case-insensitive
rg -t md "TODO"        # Only markdown files
rg -l "pattern"        # Just filenames
rg -C 3 "pattern"      # 3 lines of context
```

### System Monitoring (bottom)

| Command | Description |
|---------|-------------|
| `top` | Modern system monitor with graphs |

**Features:**
- Process tree view
- CPU/Memory/Disk graphs
- Mouse support
- Temperature monitoring

### Disk Usage (dust)

| Command | Description |
|---------|-------------|
| `du` | Visual disk usage, sorted by size |

**Examples:**
```bash
du                   # Current directory
du -d 3             # Max depth 3
du ~/Downloads      # Specific directory
```

### Disk Free (duf)

| Command | Description |
|---------|-------------|
| `df` | Modern disk free viewer |

**Features:**
- Colorful output
- Sortable columns
- Mount point filtering

## WezTerm

The installer links `config/wezterm/wezterm.lua` to `~/.wezterm.lua` on both
macOS and Linux. WezTerm starts in its local unix multiplexer domain, so tabs
remain available when the GUI disconnects.

Run `wezterm` to open the persistent local terminal. Use the normal `claude`
or `codex` command inside a tab. Use `wezterm connect mac` (from archpc) or
`wezterm connect archpc` (from the Mac) to attach to the other machine through the
existing SSH configuration.

On Linux, use `Ctrl+Shift+T` for a new tab and `Ctrl+Shift+W` to close it.
On macOS, use `Cmd+T` and `Cmd+W`. Use `Ctrl+PageUp` / `Ctrl+PageDown`
to change tabs on Linux. Use `Cmd+Shift+[` / `Cmd+Shift+]` on macOS.
Close the window normally to keep terminals running on the unix or SSHMUX server.
Closing a tab terminates its panes. Run the same connection command to reconnect after closing the window.

See [WezTerm setup and usage](wezterm.md) for persistence and remote prerequisites.

## Git Functions

### git-cleanup

Clean up git repository by removing merged branches and old stashes.

```bash
git-cleanup           # Clean merged branches and stashes
```

**What it does:**
- Removes branches already merged to main/master
- Clears old stashes
- Runs `git gc` for optimization

### git-open

Open current repository in browser.

```bash
git-open              # Open in GitHub/GitLab/Bitbucket
```

**Supports:** GitHub, GitLab, Bitbucket, Azure DevOps

**Handles:** SSH remotes automatically

### git push auto-switch

`git` is wrapped by `scripts/bin/git-autoswitch` so that after a successful
push from a feature branch you land back on the default branch automatically.

```bash
git push                        # pushes, then switches back to the default branch
GIT_AUTOSWITCH_OFF=1 git push   # push without switching
```

**Switches only when all of these hold:**
- The push succeeds (failed pushes keep you where you are)
- You are not already on the default branch (`origin/HEAD`, else develop → master → main)
- There are no uncommitted tracked changes (untracked files don't block)

**It is also a lock inside an agent's session** (Antigravity, and Claude Code with its default
account). A pushed tag can start a release, and
`push.followTags` sends an annotated tag along with any push. So git shows the exact refs to
`~/.agents/hooks/publish-gate.py` first (a `pre-push` hook for this one push, beside the
repository's own), and a tag that starts a workflow waits for a yes. Without that file nothing
changes.

The wrapper uses three entry points, because one mechanism cannot cover every caller:

- `~/.zshenv` defines a `git()` function, which covers every zsh shell. In an
  agent's session it also puts `scripts/shims` first on `PATH`, for the programs
  that call git.
- `scripts/shims/git` symlinks to the wrapper, and `zsh/zshrc.zsh` puts
  `scripts/shims` first on the interactive shell's `PATH`.
- `install.sh` links `~/.local/bin/git` to the wrapper. Agent environments
  commonly keep `~/.local/bin` before Homebrew when they rebuild `PATH`.

The shims cover non-zsh callers. Agents such as omp, Codex and Claude Code can
run commands under bash, which never reads `~/.zshenv`.

Pushes from VS Code's Source Control UI button still bypass the wrapper, and so
does anything that resolves Git by absolute path. Scripts that must not switch
can call `/opt/homebrew/bin/git push` or set `GIT_AUTOSWITCH_OFF=1`.

### git local-patch

`scripts/bin/git-local-patch` (on `PATH`, and linked to `~/.local/bin` for
shells that lack `scripts/bin`) keeps
local-only edits on tracked files: local agent instructions, tool settings, a
debug flag. The edits never reach a commit, and `git pull --ff-only`, merges and
branch switches keep working. `skip-worktree` does not do this: it makes a pull
fail whenever upstream changes the file.

```bash
git local-patch add .claude/settings.json    # record the current edits (run again after changing them)
git local-patch list                         # managed files, and whether each patch still applies
git local-patch remove .claude/settings.json # stop managing; the edits stay and show as modified
```

A clean/smudge filter does the work. On checkout, git applies the stored patch
to the upstream content. On `git status` and `git add`, git reverses it, so git
only ever sees upstream content and cannot stage the edit.

When upstream rewrites the patched lines, the file checks out as plain upstream
and `.git/info/local-patches.log` records it. The pull still succeeds. Run
`git local-patch list` to find stale patches, then edit the file and `add` again.

Everything lives in the repository's git dir and nothing is tracked:
`info/local-patches/<path>.patch`, `info/attributes`, and the
`filter.localpatch` entries in `.git/config`.

Limits: regular text files only, because symlinks cannot carry a filter. A
tracked path behind a symlinked directory is refused too, because git cannot
track it at all; keep `skip-worktree` for those.
`git diff` does not show managed edits; read the patch instead.

## macOS Functions

### macos-defaults

Apply comprehensive macOS system preferences optimized for development.

```bash
macos-defaults              # Apply all system defaults
macos-defaults-export       # Export current settings to a script
~/dotfiles/scripts/mac-settings-diff start   # Before changing a setting by hand: save every preference
~/dotfiles/scripts/mac-settings-diff show    # After: print the changed keys as `defaults write` lines
~/dotfiles/scripts/mac-settings-diff recent 48 battery  # Keys named like the word in domains changed in 48 hours
~/dotfiles/scripts/mac-settings-diff since-last [--accept]  # Changes since the saved baseline, minus config/mac-settings-diff/ignore
macos-dock                  # Replace the Dock with MACOS_DOCK_APPS (60-macos.zsh), needs dockutil
macos-sidebar               # Replace the Finder sidebar with MACOS_SIDEBAR (builds scripts/macos/finder-sidebar.c)
macos-login-items           # Add MACOS_LOGIN_ITEMS as login items (Filen, Standard Notes, Chrome, menu bar apps)
macos-app-settings apply    # Write config/macos-apps/<domain>.plist into each app's defaults (--dry-run to preview)
macos-app-settings export eu.exelban.Stats  # Save an app's current settings; read the kept keys before committing
macos-debloat [--yes]       # Delete optional Apple apps, turn off Siri, Tips, Game Center (sudo)
macos-disable-notification-sounds [--dry-run] [--verbose] [--exclude "App Name"]
macos-disable-notification-center [--check]
```

**Changes:**

#### Dock
- Auto-hide with immediate appearance (no delay)
- Tile size: 66 pixels
- Show indicator lights for open applications
- Fast animation (0.15s)
- Translucent icons for hidden applications
- No recent applications section
- Fast Mission Control animations (0.1s)
- Don't auto-rearrange Spaces
- Scale minimize effect (faster than genie)
- Minimize to application icon
- No launch animation

- No Launchpad/Apps or Spaces-switch animation
#### Finder
- Show path bar and status bar
- Show all filename extensions
- Keep folders on top when sorting
- Search current folder by default
- Disable extension change warnings
- Disable all animations
- Show full POSIX path in title bar
- Allow quitting with ⌘Q
- New window opens to ~/timac/
- Show Library folder (~/Library)
- No .DS_Store files on network or USB volumes

#### Screenshots & Screen Recording
- **⌘⇧3 / ⌘⇧4**: Whole screen / selected area goes to the clipboard (⌘V to paste); with ⌃ added it saves to ~/Downloads
- **⌘⇧5**: Screen recordings and screenshots save to ~/Downloads
- PNG format (better quality)
- No window shadow
- No floating thumbnail (captures immediately)

#### Keyboard & Typing
- Hide the input-source menu in the menu bar
- Disable press-and-hold (enables key repeat)
- Fast key repeat rate (2 = fast, between default and blazing)
- Short delay before repeat (10 = shortest)
- Full keyboard access (Tab in dialogs)
- Disable auto-capitalization
- Disable smart dashes
- Disable auto-period (double-space)
- Disable smart quotes
- Disable auto-correct
- The fn (globe) key does nothing (no emoji picker)

#### Spotlight
- Results from apps and System Settings only

#### UI/UX
- Fast window resizing (0.001s)
- No full-screen toolbar or Mail send/reply animation
- No desktop widgets
- Expanded save and print panels
- Always show scrollbars
- Disable focus ring animation
- Disable "Are you sure?" dialog for downloaded apps

#### Trackpad
- No tap to click: a click needs a real press
- No gestures (swipes, pinch, rotate, smart zoom, Force Click); two-finger scroll and secondary click stay
- Magic Mouse: no gestures (smart zoom, Mission Control, swipe between pages); scrolling stays

#### System
- Disable boot sound
- Show IP/hostname/OS version in login window (click clock)
- Never sleep when idle, on battery or charger (sudo); the screen still turns off and locks. Closing the lid still sleeps

#### Network
- Wi-Fi DNS: Google first (8.8.8.8), Cloudflare second (1.1.1.1), and their IPv6 addresses, for every Wi-Fi network

#### Privacy
- No Mac analytics to Apple, no crash and usage data to app developers (sudo)
- Improve Siri & Dictation, Help Apple Improve Search and Improve Assistive Voice Features off
- No personalised ads, no advertising identifier
- No Look Up suggestions from Apple
- No "Fill code" pop-up for Mail and Messages codes in ordinary text fields
- Siri Suggestions & Privacy: every installed app stops "Learn from this App" and "Show Siri Suggestions in App"

#### Hot Corners
- All corners disabled (no accidental triggers)

#### Photos
- Don't auto-open when devices are plugged in

#### Chrome
- Disable backswipe on trackpad (prevents accidental navigation)
- Use system-native print dialog

#### VS Code
- Disable press-and-hold for key repeat
- Disable native full screen (use macOS full screen)

#### Spotify
- Disable auto-start on login

#### Containers (Colima replaced Docker Desktop 2026-07)
- Colima is on-demand: `colima start` / `colima stop`; no login items or defaults to manage

#### Slack
- Disable spell checking
- Disable smart quotes and dashes

**Exporting settings:**
```bash
# Export current settings to a backup script
macos-defaults-export > ~/macos-backup.sh

# Later, restore on another machine
zsh ~/macos-backup.sh
```

### macos-disable-notification-sounds

Disable `Play sound for notification` for every app listed in `System Settings > Notifications`.

```bash
macos-disable-notification-sounds
macos-disable-notification-sounds --dry-run --verbose
macos-disable-notification-sounds --exclude "Microsoft Defender"
macos-disable-notification-sounds --list
```

Options:
- `--dry-run` - report what would change without toggling anything
- `--verbose` - print per-app progress, including already-off entries
- `--exclude "App Name"` - skip an exact app name as shown in Notifications; repeat as needed
- `--list` - print discovered notification entries and exit
- `--target allow` - turn the app's notifications off instead of the sound
- `--only "App Name"` - change only this exact app name; repeat as needed. The installer runs `--target allow --only Tips`

Behavior:
- Opens the Notifications pane automatically and walks each app entry
- Turns off notification sounds where macOS allows it
- Skips apps that are locked, disabled, or managed by MDM instead of failing the whole run
- Requires Accessibility access for your terminal app because it automates System Settings

### macos-disable-notification-center

Turn off `Show in Notification Center` for every app, so no notification stays there. Banners still appear. This covers background services that System Settings does not list (Software Update, Wi-Fi, Bluetooth and others). It writes the setting directly (`scripts/bin/notification-center-off`) and restarts the notification service when something changed. Apps installed later need another run.

```bash
macos-disable-notification-center
macos-disable-notification-center --check   # exit 1 if any app still shows there
```

### cpwd

Copy current directory path to clipboard.

```bash
cpwd                  # Copy $PWD to clipboard
```

Handy for:
- Sharing paths in documentation
- Pasting into file dialogs
- Copying for remote commands

## Homebrew Functions

### brewup

Update Homebrew packages in one command.

```bash
brewup                          # Update formulae and casks
brewupgrade node python         # Upgrade named formulae only
brewcaskupgrade firefox         # Upgrade named casks only
brew upgrade --dry-run node     # Preview a specific formula upgrade
brew cleanup --dry-run          # Preview cleanup separately
```

**What it does:**
1. Updates Homebrew metadata
2. Upgrades all unpinned formulae
3. Upgrades all unpinned casks, including apps that update themselves
   (`--greedy-auto-updates`), so `brew bundle check` does not flag them
4. Stops if any step fails

Pinned formulae and casks are skipped by Homebrew. Use `brew pin node` (or
another package that must remain stable) when appropriate, and `brew unpin` to
allow it to update again. Cleanup remains separate so old versions are not
removed automatically. It does NOT run `brew bundle`; run that separately when
you want to sync packages with Brewfile.

## Pacman/Yay Helpers (21-pacman.zsh, Linux only)

| Command | Description |
|---------|-------------|
| `pacup` | Update all packages (pacman -Syu + yay -Sua) |
| `pacclean` | Clean package cache (keep 2 versions) |
| `pacorphans` | List orphaned packages (dependencies no longer needed) |

**Examples:**
```bash
pacup                # Full system update
pacclean             # Free up cache space
pacorphans           # Find packages to remove
```

## Development Utilities

### tfg

Run `tfg [cycles]` to run Tokens for Good research cycles in Claude, or `tfg --codex [cycles]` for Codex. Each cycle is a fresh headless session; without a count it stops after the cycle that reaches 90% of the 5h or 95% of the weekly usage, and at once on extra (paid) usage.
Add `--ignore-weekly` or `--ignore-5h` to skip that window's early stop for one run; it then runs until that limit is reached. Paid usage still stops it at once.
The first run prompts privately for your Tokens for Good key and saves it in `~/.zshenv` with mode `600`.
Each run works in `~/volunteer/tokens-for-good/` and does not schedule recurring work.
Run `tfg --help` for usage.

### gaming

Linux only. Run `gaming` (or press Meta+Shift+G) before a game: it stops Docker, heavy timers and monitor apps. Run it again afterwards to restart exactly what it stopped.
`gaming status` shows what is stopped; `gaming run -- %command%` as a Steam launch option does both around one game.
Installed by `gaming-mode/setup.sh`; see [gaming-mode README](../gaming-mode/README.md).

### gamelog

Linux only. Records every Path of Exile 2 session started from the desktop icon (`poe2-session`): each frame's length, system load once per second, and the game's own log events. After the game exits it writes `report.html` and sends a notification.
`gamelog list` shows sessions, `gamelog report` rebuilds the latest report, `gamelog compare` judges a settings change once both sides have 30 minutes of play in 5 area visits, and `gamelog next` names what is worth testing next. It changes no setting.
See [gaming-mode README](../gaming-mode/README.md#path-of-exile-2-session-recorder).

### extract

Universal archive extractor.

```bash
extract <archive-file>
```

**Supported formats:** tar.bz2, tar.gz, tar.zst, tar.xz, bz2, rar, gz, tar, zip, Z, 7z, xz

**Features:**
- Auto-detects format from extension
- Creates directory named after archive
- Handles name collisions (archive-2/, archive-3/, etc.)
- Uses `unar` for zip, rar, 7z

**Examples:**
```bash
extract archive.tar.zst    # Extract to archive/
extract file.zip           # Extract to file/
extract "My File.tar.gz"   # Handles spaces
```

### archive

Create reproducible archives.

```bash
archive [name] [--dry-run] [-gzip]
```

**Options:**
- `name` - Archive name (defaults to current directory name)
- `--dry-run` or `-n` - Preview what would be archived
- `-gzip` - Use gzip -6 instead of zstd (creates .tar.gz)

**Default compression:** zstd -12 (creates .tar.zst)

**Exclusions:**
- Development artifacts (.git, .vscode, node_modules)
- Task runners (.sisyphus)
- Build output (dist, build, target)
- Caches and temp files
- Other archives

**Examples:**
```bash
archive                          # Create name-YYYYMMDD-HHMM.tar.zst
archive myproject                # Create myproject-*.tar.zst
archive --dry-run                # Preview what would be archived
archive -gzip                    # Create .tar.gz with gzip -6
archive myproject -gzip          # Create myproject-*.tar.gz
```

### repo-check

Pre-archive sanity checker (see [dev.md](dev.md)).

```bash
repo-check              # Check for issues before archiving
```

### claude-pp

`scripts/bin/claude-pp` runs Claude Code on a second, monitored team account
that belongs to a client. Plain `claude` stays on the main account in
`~/.claude`. Both can run at the same time in different terminals, on macOS and
Linux.

```bash
claude-pp               # inside an allowed folder; first run: type /login
claude-pp -c            # any claude flags pass through
claude-pp mcp add ...   # MCP changes go to the main ~/.claude.json
```

Allowed folders are listed one per line in `~/.config/claude-pp/roots`, a
local file that never goes into this repository (`CLAUDE_PP_ROOTS` overrides
the path). An interactive session starts only inside one of them; a headless
run (`-p`) starts anywhere, for helpers that work in a staged folder.

An interactive session starts at `xhigh` effort. The settings file is shared
with the main account, so it cannot hold a second default. Your own `--effort`
or `--model` turns this off, and `/effort` still works inside the session.
Headless runs (`-p`) keep what their caller sets.

The team account uses `CLAUDE_CONFIG_DIR=~/.claude-pp`, so its login is
separate: macOS keeps it in a Keychain item keyed by the directory path, Linux
in `~/.claude-pp/.credentials.json`.

The profile is work-only. Only the local setup listed in `SHARED` in the script
is linked to `~/.claude`, on every launch: settings, keybindings, the status
line script, hooks and plugins. `CLAUDE.md` (and with it `AGENTS.md`), skills,
commands, agents and rules are not shared. Everything else stays per account:
login, history, sessions, plans, and `projects` (transcripts and memory).
Claude Code asks before every write through a symlinked folder it writes to
(claude-code issue 98044), so `projects` and `plans` are never links. If Claude
replaces a shared file's link with a real file, the next launch warns and
leaves the copy alone. Delete it to share again.

`~/.claude.json` is not shared, because it holds the account identity. On each
launch the script copies user MCP servers, update settings and a few UI choices
from it. Project entries (MCP servers, trust, allowed tools) are copied only for
folders inside the allowed roots; any other project entry is removed from the
team profile, so project-scoped MCP servers of private folders never load there.
It never writes `~/.claude.json`. MCP OAuth sign-ins and claude.ai connectors
follow the account.

A plain `claude` started inside a `claude-pp` session inherits
`CLAUDE_CONFIG_DIR` and runs on the team account. Claude Desktop and IDE
extensions ignore `CLAUDE_CONFIG_DIR`, so they run the main account.

## Download Utilities

### ytdl

yt-dlp with 16 concurrent fragment downloads.

```bash
ytdl <url> [extra yt-dlp args...]
```

Defaults: `-N 16`, `--fragment-retries infinite`, `--http-chunk-size 10M`, `-4`. Best for HLS/DASH streams (Twitch, livestreams).

## Discord Utilities

### discord-openasar-apply

Manual, opt-in: downloads the latest OpenAsar nightly, backs up the stock `app.asar`, applies OpenAsar and the theme CSS, then launches Discord for a 6-second smoke test.

```bash
discord-openasar-apply [--yes] [--force] [--skip-smoke]
```

**Options:**
- `--yes`, `-y` - Skip confirmation prompts
- `--force` - Apply even if Discord appears newer than the OpenAsar nightly
- `--skip-smoke` - Skip the post-apply smoke test (not recommended)

### discord-openasar-recover

Restores Discord's stock `app.asar` from the latest backup, or from the backup file given.

```bash
discord-openasar-recover [--launch] [backup-file]
```

### discord-openasar-status

Show the current OpenAsar state.

```bash
discord-openasar-status
```

For the full workflow and file paths, see [discord-openasar.md](discord-openasar.md).

## Filen Utilities

### filen-fix-sync-retry

Patches Filen's `app.asar` so a sync pair with failed tasks retries 60 s after the first halted cycle, and clears the stale UI sync errors once a subsequent cycle succeeds. Unpatched, one failed file stops the whole pair until "Resume" is clicked in the GUI, and the red Issues badge and error banner stay stuck even after the worker recovers.

```bash
filen-fix-sync-retry [--check]
```

- Targets `/usr/lib/filen-desktop/app.asar` on Linux (uses sudo) and `/Applications/Filen.app/Contents/Resources/app.asar` on macOS; override with `FILEN_ASAR`.
- `--check` exits 0 when patched, 1 when unpatched, 2 when the code layout is unknown.
- Restart Filen after patching. Every Filen update overwrites `app.asar`.
- To reapply automatically, run `~/dotfiles/filen-patches/setup.sh` once per machine (opt-in). Linux: a pacman hook reruns `filen-fix-window` and `filen-fix-sync-retry` after each `filen-desktop-bin` install or upgrade. macOS: a LaunchAgent (`com.bartech.filen-fix-sync-retry`) reruns the patch when `app.asar` changes and at login; Both also rerun the patches when the tools themselves change (after a `git pull`): macOS through the same LaunchAgent watching `scripts/bin`, Linux through the `filen-patches.path` user unit (needs passwordless sudo). Filen runs the old code until its next restart. Log: `~/Library/Logs/filen-fix-sync-retry.log` on macOS, `journalctl --user -u filen-patches` on Linux.

## KDE Plasma Defaults (62-kde.zsh, Linux only)

| Command | Description |
|---------|-------------|
| `kde-defaults` | Apply KDE Plasma system preferences |
| `kde-settings` | Apply the captured Plasma settings in `linux/plasma/settings.tsv` (keyboard layout, shortcuts, power, session, Dolphin, Spectacle) |
| `kde-settings --check` | List settings that differ from the table; exit 1 on drift |
| `kde-panel` | Replace all panels with the archpc bottom panel from `linux/plasma/panel-layout.js` |
| `kde-panel --test` | Build the same panel at the top and keep the existing ones |

Applies performance-focused defaults: disables animations, enables fast key repeat, configures Dolphin with full paths and hidden files, sets tap-to-click, and disables launch feedback. Run once after installing dotfiles on a fresh Linux machine, then `kde-settings` and `kde-panel`. After changing a setting in System Settings, add its key to `settings.tsv` so a reinstall keeps it.

## Logbook helpers (scripts/bin, linked into ~/.local/bin on both platforms)

| Command | Description |
|---------|-------------|
| `apps [args]` | Print the job applications tracker from `~/logbook` (runs `~/logbook/_tools/apps.py`) |
| `chatgpt-import <export.zip>` | Import an official ChatGPT export into the logbook archive (runs `~/logbook/_tools/chatgpt-import.sh`) |
| `gemini-import [takeout.zip]` | Import Gemini chats from the monthly Google Takeout zip into the logbook archive (runs `~/logbook/_tools/gemini-import.sh`) |

## Linux scripts (linux/bin, linked into ~/.local/bin)

| Command | Description |
|---------|-------------|
| `ark-extract-delete <archive>...` | Extract each archive into its own folder with Ark, then delete the archive |
| `check-browser-logout-hook` | One-shot login check that the last logout quit Brave and Chromium cleanly |
| `chrome-launch` | Start Google Chrome with the open-file limit raised to the hard limit, for WebGPU games |
| `comfyui [args]` | Start ComfyUI from `~/Projects/faceswap/ComfyUI` in its own memory scope (default 32G, `COMFYUI_MEM` overrides), with pinned memory off and 1 GB of extra video memory kept free for the desktop; keeps game mode on until it exits (see `gaming run`) |
| `cpu-uv-check` | After a Curve Optimizer change: report CPU hardware errors and unclean shutdowns |
| `cpu-uv-test` | Per-core stability test for Ryzen Curve Optimizer undervolts |
| `hw-log [file]` | Log CPU, GPU, temperatures, fans and power to CSV every 10 s |
| `photo-dupes [--out DIR] [--window S] [--threshold T] DIR...` | Report exact and near-duplicate photos (shots within a minute that look alike) with a sharpness score, a suggested keeper and contact sheets; changes nothing |
| `photo-shrink [--apply] DIR...` | Shrink phone photos to JPG keeping HDR: copy the iPhone ProRAW embedded HDR JPEG out byte for byte, rename JPEGs saved as `.DNG`, re-save quality-100 JPGs, PNG and HEIC at quality 90; skips any file with an HDR gain map; dry run unless `--apply`, originals go to the trash |
| `sgsearch` | Code search across public repositories through Sourcegraph's public API |
| `upstream-reports-watch` | Notify through `ops` when a watched upstream issue, pull request or release changes; run every 3 days by `upstream-reports-watch.timer` |
| `video-shrink [--apply] DIR\|FILE...` | Shrink videos to HEVC 10-bit mp4 (x265 slow CRF 22) keeping HDR, Dolby Vision 8.4, sound, every frame timestamp, dates and Apple camera metadata (date, model, lens); skips original iPhone 4K clips and untested colour formats; checks decode, frames, sync, audio bytes, metadata, size (saves 10%+), a quality floor and playback in Apple's AVFoundation on a Mac over SSH (`VS_MAC`, default `mac`); a file that fails any check keeps its original; dry run unless `--apply`, originals go to the trash |
| `ydotool-autoclick-toggle` | Start or stop the left-button autoclicker (`autoclicker.service`); bound to Ctrl+Alt+. |

`demo-wake-ping.timer` keeps the free Render e2e-casebook demo awake.

## Optional Tools

These tools are installed but **not activated** for interactive use:

### fzf

Fuzzy finder for interactive file/command selection.

**To enable:**
```bash
echo 'eval "$(fzf --zsh)"' >> ~/.zshrc
```

**Usage:**
```bash
Ctrl+R    # Search command history
Ctrl+T    # Find files
Alt+C     # Change directory
```

### zoxide

Smart directory jumper.

**To enable:**
```bash
echo 'eval "$(zoxide init zsh)"' >> ~/.zshrc
```

**Usage:**
```bash
z foo      # Jump to most frequent directory matching "foo"
zi         # Interactive selection
z foo bar  # Jump to directory matching "foo" and "bar"
```

## Environment Diagnostics

### dotfiles-doctor

Comprehensive health check for your dotfiles environment.

```bash
dotfiles-doctor        # Run full diagnostics
```

Checks:
- Homebrew installation
- Critical tool availability
- Loader symlink validity
- PATH ordering
- Shell plugins
- Fonts for powerlevel10k

See [dev.md](dev.md) for full documentation.

## Function Categories

| Category | File | Description |
|----------|------|-------------|
| Core | `00-core.zsh` | Zsh plugins and theme |
| Shell | `10-shell.zsh` | Modern CLI aliases |
| Brew | `20-brew.zsh` | Homebrew functions |
| Pacman | `21-pacman.zsh` | Pacman/yay helpers (Linux only) |
| Git | `30-git.zsh` | Git helpers |
| Dev | `40-dev.zsh` | Development utilities |
| omp | `41-omp.zsh` | omp wrapper with a trimmed tool list |
| Tokens for Good | `42-tfg.zsh` | Tokens for Good research cycles in Claude or Codex |
| Media | `50-media.zsh` | Image/video processing |
| Download | `51-download.zsh` | yt-dlp video downloading |
| macOS | `60-macos.zsh` | System functions (macOS only) |
| Discord | `61-discord.zsh` | OpenAsar setup/status helpers |
| KDE | `62-kde.zsh` | KDE Plasma defaults (Linux only) |
| **Scripts** | | |
| Browser | `scripts/bin/cookies` | Browser cookie extraction (Node.js) |
| GitLab stats | `scripts/bin/gitlab-stats` | GitLab merge request statistics |
| Claude team account | `scripts/bin/claude-pp` | Claude Code on a second, client team account |

## Browser Utilities

### cookies

Extract cookies from Chromium-based browser cookie stores (Chrome, Brave).
Outputs Netscape format (curl -b compatible) by default.

**Location:** `scripts/bin/cookies` (Node.js, zero npm dependencies)

```bash
cookies [options]

Options:
  -b, --browser BROWSER   chrome (default), brave
  -d, --domain DOMAIN     Filter by host_key (e.g., .example.com)
  -f, --format FORMAT     netscape (default), json, header
  -o, --output PATH       Output file (- for stdout)
  -e, --expired           Include expired cookies (excluded by default)
  -L, --list-domains      List unique host_keys (one per line, to stdout)
  -l, --list              List supported browsers with detected DB paths
  -v, --verbose           Show per-cookie decryption errors on stderr
  -h, --help              Show this help message
```

Cookie name filters can be given as positional args.

**Output formats:**
- `netscape` (default) — tab-separated, compatible with `curl -b`, `wget --load-cookies`
- `json` — structured JSON with all fields (host, path, secure, httponly, expires, etc.)
- `header` — semicolon-delimited `name=value` pairs (for HTTP `Cookie:` header)

**Platform support:**

| | macOS | Linux |
|---|---|---|
| Key source | Keychain (`security` CLI) | KWallet (`kwallet-query`) or GNOME Keyring (`secret-tool`) or peanuts fallback |
| Key derivation | PBKDF2(password, saltysalt, **1003**, 16) | PBKDF2(password, saltysalt, **1**, 16) |
| Cookie cipher | AES-128-CBC, IV=16 spaces, PKCS#7 | same |
| Hash prefix stripped | when meta ≥ 24 | same |

**Examples:**
```bash
cookies                              # All non-expired cookies as Netscape format
cookies -b brave                     # Brave browser
cookies -d .airbnb.com               # Filter by domain
cookies sessionid                    # Filter by cookie name
cookies -o ~/cookies.txt             # Write to file (Netscape)
cookies -f json -o -                 # JSON to stdout
cookies -f header -o -               # Cookie: header to stdout
cookies -b brave -e                  # Brave, include expired
cookies -L                           # List all domains found
```

**How it works:**
1. Finds the browser's SQLite cookie database
2. Queries the `cookies` table with an optional WHERE clause
3. Reads the encryption key from the system keychain/keyring (or uses peanuts fallback)
4. Derives an AES-128 key via PBKDF2-SHA1
5. Decrypts each cookie's `encrypted_value` using AES-128-CBC
6. Strips PKCS#7 padding and SHA-256 hash prefix (when present)
7. Filters expired cookies (unless `--expired`)
8. Outputs in requested format (Netscape by default)

## Adding Custom Functions

1. Create a file in `zsh/functions/`:
   ```bash
   touch zsh/functions/80-custom.zsh
   ```

2. Add your function:
   ```zsh
   my-function() {
       echo "Hello from my function!"
   }
   ```

3. Reload:
   ```bash
   source ~/.zshrc
   ```

## Help

For more details on specific function categories:

- [Media functions](media.md) - Video/image processing
- [Development utilities](dev.md) - Archive, extract, diagnostics

## Scheduled job diagnostics

- `~/.config/git-auto-pull/git-auto-pull --help` — Show automatic pull usage after installation.
- `~/.config/launchd-heartbeat/launchd-heartbeat --help` — Show heartbeat usage after installation.
- `systemctl --user start git-auto-pull.service` — Run automatic pull immediately on Linux.
- `systemctl --user start launchd-heartbeat.service` — Check monitored services immediately on Linux.

See [Git Auto-Pull](../git-auto-pull/README.md) and [Service Heartbeat](../launchd-heartbeat/README.md) for logs and configuration.
