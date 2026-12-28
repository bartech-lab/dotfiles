#!/bin/bash
# recover-discord.sh replaces Discord's files only once Discord has quit. pgrep, pkill and uname are
# PATH stubs and the app is a temp folder: the test never touches a real Discord.
set -euo pipefail

command -v zsh >/dev/null || { echo "skip: needs zsh"; exit 0; }
SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/recover-discord.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

ASAR="$T/Discord.app/Contents/Resources/app.asar"
mkdir -p "$T/bin" "${ASAR%/*}" "$T/home/Library/OpenAsarPersist/backups"
head -c 20000 /dev/zero | tr '\0' s > "$T/home/Library/OpenAsarPersist/backups/stock.asar.backup"

printf '#!/bin/sh\necho Darwin\n' > "$T/bin/uname"
printf '#!/bin/sh\necho x >> "%s"\n' "$T/kills" > "$T/bin/pkill"
printf '#!/bin/sh\n' > "$T/bin/sleep"
# Discord is there for the first $RUNNING_LOOKS looks.
cat > "$T/bin/pgrep" <<STUB
#!/bin/sh
echo x >> "$T/looks"
[ "\$(wc -l < "$T/looks")" -le "\$RUNNING_LOOKS" ]
STUB
chmod +x "$T"/bin/*

recover() {
    echo patched > "$ASAR"
    rm -f "$T/looks" "$T/kills"
    rc=0
    out=$(RUNNING_LOOKS=$1 HOME="$T/home" DISCORD_APP_PATH="$T/Discord.app" PATH="$T/bin:$PATH" zsh -f "$SCRIPT" 2>&1) || rc=$?
}

recover 5
[[ $rc == 0 ]] || fail "Discord quit after a while, but the recovery failed: $out"
[[ -s "$T/kills" ]] || fail "Discord was not asked to quit"
[[ "$(wc -c < "$ASAR")" -eq 20000 ]] || fail "the stock file was not restored"
[[ "$(wc -l < "$T/looks")" -gt 5 ]] || fail "did not wait until Discord was gone"

recover 100000
[[ $rc == 1 && "$out" == *"still running"* ]] || fail "Discord never quit, but the recovery went on (exit $rc): $out"
[[ "$(cat "$ASAR")" == patched ]] || fail "the app file was replaced under a running Discord"

echo "PASS: recover-discord"
