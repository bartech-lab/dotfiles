#!/usr/bin/env zsh
set -euo pipefail

# Platform detection
case "$(uname -s)" in
  Darwin) OS=macos ;;
  Linux)  OS=linux ;;
  *)      echo "Unsupported OS"; exit 1 ;;
esac

# Platform-specific paths
if [[ "$OS" == macos ]]; then
  DISCORD_APP="${DISCORD_APP_PATH:-/Applications/Discord.app}"
  DISCORD_ASAR="$DISCORD_APP/Contents/Resources/app.asar"
  BUILD_INFO="$DISCORD_APP/Contents/Resources/build_info.json"
  SETTINGS_JSON="$HOME/Library/Application Support/discord/settings.json"
  PERSIST_DIR="$HOME/Library/OpenAsarPersist"
  BACKUP_DIR="$PERSIST_DIR/backups"
  LOG_DIR="$HOME/Library/Logs/OpenAsarPersist"
  DISCORD_BIN="$DISCORD_APP/Contents/MacOS/Discord"
  STAT_SIZE="stat -f%z"
  STAT_MTIME="stat -f %m"
  DATE_PARSE="date -u -jf %Y-%m-%dT%H:%M:%SZ"
  readable_date() { date -r "$1" "+%Y-%m-%d %H:%M:%S"; }
  PGREP_PATTERN="Discord.app/Contents/MacOS/Discord"
else
  for d in "/opt/discord" "/usr/lib/discord" "$HOME/.local/share/discord"; do
    [[ -d "$d" ]] && { DISCORD_APP="$d"; break; }
  done
  if [[ -z "${DISCORD_APP:-}" ]]; then
    app_dirs=("${XDG_CONFIG_HOME:-$HOME/.config}"/discord/app-*(N/nOn))
    (( ${#app_dirs} )) && DISCORD_APP="${app_dirs[1]}"
  fi
  DISCORD_ASAR="$DISCORD_APP/resources/app.asar"
  BUILD_INFO="$DISCORD_APP/resources/build_info.json"
  SETTINGS_JSON="${XDG_CONFIG_HOME:-$HOME/.config}/discord/settings.json"
  PERSIST_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/OpenAsarPersist"
  BACKUP_DIR="$PERSIST_DIR/backups"
  LOG_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/OpenAsarPersist"
  DISCORD_BIN="$(command -v discord 2>/dev/null || echo "/usr/bin/discord")"
  STAT_SIZE="stat -c%s"
  STAT_MTIME="stat -c %Y"
  DATE_PARSE="date -d"
  readable_date() { date -d "@$1" "+%Y-%m-%d %H:%M:%S"; }
  PGREP_PATTERN="/Discord( |$)"
fi

DOTFILES_DIR="${DOTFILES_DIR:-$HOME/dotfiles}"

OPENASAR_URL="https://github.com/GooseMod/OpenAsar/releases/download/nightly/app.asar"
GITHUB_API="https://api.github.com/repos/GooseMod/OpenAsar/releases/tags/nightly"

OPENASAR_FILE="$PERSIST_DIR/openasar.app.asar"
THEME_CSS="$DOTFILES_DIR/discord/openasar/aggressive-minimal.css"
EXTERNAL_THEME_URL="https://d3sox.me/complementary-discord-theme/complementary.theme.css"

SMOKE_TIMEOUT=6
FORCE=false
SKIP_SMOKE=false
YES=false
while (( $# > 0 )); do
  case "$1" in
    --force) FORCE=true; shift ;;
    --skip-smoke) SKIP_SMOKE=true; shift ;;
    --yes|-y) YES=true; shift ;;
    --help|-h)
      cat <<'HELP'
Usage: apply-openasar.sh [options]

Options:
  --yes, -y       Skip confirmation prompts
  --force         Apply even if Discord appears newer than OpenAsar nightly
  --skip-smoke    Skip the post-apply smoke test (not recommended)
  --help, -h      Show this help

After applying, Discord is launched for a 6-second smoke test.
If it crashes, the previous state is automatically restored.
HELP
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

log()  { echo "  $*"; }
err()  { echo "  ERROR: $*" >&2; }
fatal(){ echo "FATAL: $*" >&2; exit 1; }

if ! command -v jq &>/dev/null; then
  fatal "jq is required. Install it with your package manager."
fi

if [ ! -d "$DISCORD_APP" ]; then
  fatal "Discord not found at $DISCORD_APP"
fi

# Discord's macOS launcher (Discord.app holds launcher.conf and no app.asar) runs
# the real app from ~/Library/Application Support/discord/app-*. OpenAsar nightly
# exits at startup there, and the patched bundle trips a Privacy & Security prompt.
if [[ "$OS" == macos && -f "$DISCORD_APP/Contents/Resources/launcher.conf" ]]; then
  fatal "This Discord uses the new macOS launcher, which OpenAsar does not support. Nothing was changed."
fi

if [ ! -f "$THEME_CSS" ]; then
  fatal "Theme CSS not found at $THEME_CSS"
fi

if pgrep -f "$PGREP_PATTERN" &>/dev/null; then
  fatal "Discord is running. Quit Discord first and try again."
fi

DISCORD_VERSION="$(jq -r '.version // "unknown"' "$BUILD_INFO" 2>/dev/null)" || true
: "${DISCORD_VERSION:=unknown}"

echo "===== OpenAsar Apply ====="
echo ""
echo "  Discord:   $DISCORD_VERSION ($DISCORD_APP)"
echo "  Theme:     $THEME_CSS"
echo "  Backups:   $BACKUP_DIR"
echo ""

echo "Checking OpenAsar nightly release date..."
NIGHTLY_DATE="$(curl -sf "$GITHUB_API" | jq -r '.assets[0].updated_at // .published_at // empty' 2>/dev/null)" || true

if [ -n "$NIGHTLY_DATE" ]; then
  NIGHTLY_EPOCH="$(${=DATE_PARSE} "$NIGHTLY_DATE" "+%s" 2>/dev/null)" || true
  DISCORD_MTIME="$(${=STAT_MTIME} "$DISCORD_APP" 2>/dev/null)" || true

  if [ -n "$NIGHTLY_EPOCH" ] && [ -n "$DISCORD_MTIME" ] && [ "$DISCORD_MTIME" -gt "$NIGHTLY_EPOCH" ]; then
    echo ""
    echo "  WARNING: Discord appears newer than the OpenAsar nightly build."
    echo "  Discord bundle modified: $(readable_date "$DISCORD_MTIME")"
    echo "  OpenAsar nightly:       $(readable_date "$NIGHTLY_EPOCH")"
    echo ""
    if [ "$FORCE" = false ]; then
      if [ "$YES" = false ]; then
        echo -n "  Apply anyway? This may break Discord. [Y/n] "
        read -r REPLY
        [[ "$REPLY" = "" || "$REPLY" =~ ^[Yy]$ ]] || fatal "Aborted."
      fi
    else
      echo "  --force: applying despite version mismatch."
    fi
  else
    echo "  OpenAsar nightly: $(readable_date "$NIGHTLY_EPOCH" 2>/dev/null || echo "$NIGHTLY_DATE")"
  fi
else
  echo "  Could not determine nightly release date (GitHub API issue?)."
  if [ "$FORCE" = false ] && [ "$YES" = false ]; then
    echo -n "  Apply anyway? [Y/n] "
    read -r REPLY
    [[ "$REPLY" = "" || "$REPLY" =~ ^[Yy]$ ]] || fatal "Aborted."
  fi
fi

mkdir -p "$PERSIST_DIR" "$BACKUP_DIR" "$LOG_DIR"

echo ""
echo "Downloading OpenAsar nightly..."
curl -fL "$OPENASAR_URL" -o "$OPENASAR_FILE" || fatal "Failed to download OpenAsar nightly."

DOWNLOADSIZE=$(${=STAT_SIZE} "$OPENASAR_FILE" 2>/dev/null || echo 0)
if [ "$DOWNLOADSIZE" -lt 10000 ]; then
  fatal "Downloaded file is too small ($DOWNLOADSIZE bytes). Corrupt download?"
fi
echo "  Downloaded: $(du -h "$OPENASAR_FILE" | cut -f1)"

echo ""
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_FILE="$BACKUP_DIR/discord-stock-${DISCORD_VERSION}-${TIMESTAMP}.asar.backup"

if LC_ALL=C grep -aq "OpenAsar" "$DISCORD_ASAR"; then
  echo "Current app.asar is already OpenAsar; not backing it up as stock."
  BACKUP_FILE=""
  for f in "$BACKUP_DIR"/discord-stock-*.asar.backup(N.om); do
    LC_ALL=C grep -aq "OpenAsar" "$f" || { BACKUP_FILE="$f"; break; }
  done
  [ -n "$BACKUP_FILE" ] && echo "  Crash recovery will use: $BACKUP_FILE"
else
  echo "Backing up current app.asar..."
  cp "$DISCORD_ASAR" "$BACKUP_FILE"
  echo "  Saved: $BACKUP_FILE"
fi

echo ""
echo "Applying OpenAsar..."
cp "$OPENASAR_FILE" "$DISCORD_ASAR"
echo "  Done."

echo ""
echo "Updating settings.json..."
mkdir -p "$(dirname "$SETTINGS_JSON")"
THEME_CONTENT="$(<"$THEME_CSS")"
python3 - "$SETTINGS_JSON" "$EXTERNAL_THEME_URL" "$THEME_CONTENT" <<'PY'
import json, sys
from pathlib import Path

settings_path = Path(sys.argv[1])
external_theme_url = sys.argv[2]
theme_css = sys.argv[3]

if external_theme_url:
    combined_css = f'@import url({external_theme_url});\n\n{theme_css}'
else:
    combined_css = theme_css

settings = {}
if settings_path.exists():
    settings = json.loads(settings_path.read_text())

settings['openasar'] = {
    'setup': True,
    'autoupdate': False,
    # Quickstart opens Discord before a required update ends: it crashes and the update never installs.
    'quickstart': False,
    'noTyping': True,
    'channelStatus': False,
    'multiInstance': False,
    'css': combined_css.strip()
}
settings['DANGEROUS_ENABLE_DEVTOOLS_ONLY_ENABLE_IF_YOU_KNOW_WHAT_YOURE_DOING'] = True
# Mac Discord ships the new updater, but OpenAsar uses it on macOS only when asked.
if sys.platform == 'darwin':
    settings['USE_NEW_UPDATER'] = True

settings_path.write_text(json.dumps(settings, indent=2) + '\n')
print('  Done.')
PY

if [ "$SKIP_SMOKE" = true ]; then
  echo ""
  echo "Smoke test skipped (--skip-smoke)."
  echo "Launch Discord manually to verify it works."
  exit 0
fi

echo ""
echo "Smoke test: launching Discord for ${SMOKE_TIMEOUT} seconds..."
STDERR_LOG="$LOG_DIR/smoke-test-${TIMESTAMP}.log"
"$DISCORD_BIN" 2>"$STDERR_LOG" &
SMOKE_PID=$!
sleep "$SMOKE_TIMEOUT"

CRASHED=false
if ! kill -0 "$SMOKE_PID" 2>/dev/null; then
  CRASHED=true
else
  kill "$SMOKE_PID" 2>/dev/null || true
  wait "$SMOKE_PID" 2>/dev/null || true
fi

if [ "$CRASHED" = true ]; then
  echo ""
  echo "  DETECTED CRASH during smoke test!"
  echo ""
  echo "  Auto-recovering previous state..."

  if [ -z "$BACKUP_FILE" ]; then
    fatal "No stock backup to restore. Reinstall Discord or let it update to get a stock app.asar."
  fi
  cp "$BACKUP_FILE" "$DISCORD_ASAR"
  echo "  Restored: $BACKUP_FILE"

  MODULES_DIR="$(dirname "$SETTINGS_JSON")/${DISCORD_VERSION}/modules"
  if [ -d "$MODULES_DIR" ]; then
    rm -rf "$MODULES_DIR"
    echo "  Nuked modules: $MODULES_DIR"
  fi

  python3 - "$SETTINGS_JSON" <<'PY'
import json, sys
from pathlib import Path
settings_path = Path(sys.argv[1])
if settings_path.exists():
    settings = json.loads(settings_path.read_text())
    settings.pop('openasar', None)
    settings_path.write_text(json.dumps(settings, indent=2) + '\n')
PY

  echo ""
  echo "  Launching stock Discord to re-download modules..."
  "$DISCORD_BIN" 2>/dev/null &
  disown

  echo ""
  echo "  OpenAsar removed. Discord launched stock."
  echo "  Check stderr log: $STDERR_LOG"
  exit 1
fi

echo "  Smoke test passed."

echo ""
echo "===== Done ====="
echo "  Discord:     $DISCORD_VERSION"
echo "  Backup:      $BACKUP_FILE"
echo "  Recover:     discord-openasar-recover"
