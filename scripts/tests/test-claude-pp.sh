#!/usr/bin/env bash
set -euo pipefail

TEST_ROOT=$(cd "$(mktemp -d)" && pwd -P)  # physical path: macOS /var is a symlink to /private/var
trap 'rm -rf "$TEST_ROOT"' EXIT

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
TOOL="$REPO_ROOT/scripts/bin/claude-pp"

fail() { echo "FAIL: $*" >&2; exit 1; }

export HOME="$TEST_ROOT/home"
ROOTS="$TEST_ROOT/roots"
printf '%s\n' "$TEST_ROOT" /a /b > "$ROOTS"
export CLAUDE_PP_ROOTS="$ROOTS"
cd "$TEST_ROOT"
BIN="$TEST_ROOT/bin"
mkdir -p "$HOME/.claude/skills" "$HOME/.claude/hooks" "$HOME/.claude/projects/-x/memory" "$HOME/.claude/plans" "$BIN"
echo h > "$HOME/.claude/history.jsonl"
echo i > "$HOME/.claude/CLAUDE.md"
cat > "$BIN/claude" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "${CLAUDE_CONFIG_DIR:-unset}" "$@" > "$HOME/claude-call"
printf '%s\n' "${CLAUDE_CODE_OAUTH_TOKEN:-none}" > "$HOME/claude-token"
printf '%s\n' "${CLAUDE_CODE_DISABLE_FILE_MENTIONS:-unset}" > "$HOME/claude-no-mentions"
SH
chmod +x "$BIN/claude"
export PATH="$BIN:$PATH"
export CLAUDE_CONFIG_DIR=/elsewhere

B="$HOME/.claude"
P="$HOME/.claude-pp"
echo '{}' > "$B/settings.json"
echo '{"main":"token"}' > "$B/.credentials.json"
echo '{}' > "$B/policy-limits.json"
echo '{}' > "$B/remote-settings.json"
echo 'x' > "$B/.last-cleanup"
echo 'x' > "$B/.last-update-result.json"
cat > "$HOME/.claude.json" <<'JSON'
{
  "oauthAccount": {"emailAddress": "main@example.invalid"},
  "userID": "main-user",
  "mcpServers": {"exa": {"type": "http"}},
  "autoUpdates": false,
  "projects": {
    "/a": {"hasTrustDialogAccepted": true, "mcpServers": {"x": {}}, "lastCost": 9},
    "/b": {"allowedTools": ["Bash"]}
  }
}
JSON

# A team-only file that existed before must survive.
mkdir -p "$P"
cat > "$P/.claude.json" <<'JSON'
{
  "oauthAccount": {"emailAddress": "me@example.invalid", "organizationUuid": "team-org"},
  "userID": "team-user",
  "mcpServers": {"stale": {}},
  "projects": {"/b": {"lastCost": 1, "disabledMcpServers": ["old"]}}
}
JSON
echo '{"team":"token"}' > "$P/.credentials.json"
mkdir -p "$HOME/.config/claude-pp"
echo team-org > "$HOME/.config/claude-pp/org-uuid"
ln -s "$B/gone" "$P/gone"
ln -s "$B/.last-cleanup" "$P/.last-cleanup"

PLAIN="$TEST_ROOT/plain.dir"
mkdir -p "$PLAIN"
snapshot() { (cd "$HOME" && find .claude .claude.json -print0 | sort -z | xargs -0 ls -ld | awk '{$6=$7=$8=""; print}'; find .claude .claude.json -type f -print0 | sort -z | xargs -0 cksum); }
before=$(snapshot)

(cd "$PLAIN" && "$TOOL" -c --model x)

call=(); while IFS= read -r l; do call+=("$l"); done < "$HOME/claude-call"
[[ ${call[0]} == "$P" ]] || fail "CLAUDE_CONFIG_DIR is ${call[0]}, want $P"
[[ "${call[*]:1}" == "-c --model x" ]] || fail "args not passed through: ${call[*]:1}"
[[ $(snapshot) == "$before" ]] || fail "a launch changed ~/.claude or ~/.claude.json"
[[ $(<"$HOME/claude-no-mentions") == 1 ]] || fail "a message with @path would attach any file, past the folder hooks"

for e in settings.json hooks; do
    [[ -L $P/$e && $(readlink "$P/$e") == "$B/$e" ]] || fail "$e is not linked to $B/$e"
done
# Claude Code prompts before writes through these if they are links (issue 98044).
# The private setup must not reach the monitored team org.
for e in projects plans history.jsonl CLAUDE.md skills; do
    [[ ! -e $P/$e && ! -L $P/$e ]] || fail "$e must stay per account"
done
for e in policy-limits.json remote-settings.json .last-cleanup .last-update-result.json; do
    [[ ! -e $P/$e ]] || fail "$e must not be shared"
done
[[ ! -L $P/.credentials.json ]] || fail ".credentials.json is a link"
grep -q team "$P/.credentials.json" || fail "team login was overwritten"
[[ ! -L $P/gone ]] || fail "broken link was kept"

python3 - "$P/.claude.json" <<'PY' || fail "team .claude.json merge is wrong"
import json, sys
d = json.load(open(sys.argv[1]))
assert d["oauthAccount"] == {"emailAddress": "me@example.invalid", "organizationUuid": "team-org"}, d["oauthAccount"]
assert d["userID"] == "team-user"
assert d["mcpServers"] == {"exa": {"type": "http"}}, d["mcpServers"]
assert d["autoUpdates"] is False
assert d["projects"]["/a"] == {"hasTrustDialogAccepted": True, "mcpServers": {"x": {}}}, d["projects"]["/a"]
assert d["projects"]["/b"] == {"lastCost": 1, "allowedTools": ["Bash"]}, d["projects"]["/b"]
PY
[[ $(stat -c %a "$P/.claude.json" 2>/dev/null || stat -f %Lp "$P/.claude.json") == 600 ]] \
    || fail ".claude.json is not mode 600"

# A state file Claude Code replaced by rename stays local without a warning.
echo 'y' > "$P/.last-update-result.json"
"$TOOL" 2>"$TEST_ROOT/err"
! grep -q "last-update-result" "$TEST_ROOT/err" || fail "warned about a per-account state file"
grep -q y "$P/.last-update-result.json" || fail "per-account state file was touched"

# A real file where a link belongs is left alone.
rm "$P/settings.json"
echo '{"local":1}' > "$P/settings.json"
"$TOOL" 2>"$TEST_ROOT/err"
grep -q local "$P/settings.json" || fail "local copy was overwritten"
grep -q "local copy" "$TEST_ROOT/err" || fail "no warning for local copy"

# Before the first /login, the main login must not be shared.
rm "$P/.credentials.json"
"$TOOL" 2>/dev/null
[[ ! -e $P/.credentials.json && ! -L $P/.credentials.json ]] || fail "main login is shared"

# A new entry in ~/.claude is picked up on the next launch.
mkdir "$B/plugins"
"$TOOL" 2>/dev/null
[[ -L $P/plugins ]] || fail "new entry plugins was not linked"

# mcp subcommands write the default config.
"$TOOL" mcp add foo
call=(); while IFS= read -r l; do call+=("$l"); done < "$HOME/claude-call"
[[ ${call[0]} == unset ]] || fail "mcp ran with CLAUDE_CONFIG_DIR=${call[0]}"

# Only folders inside a root keep their project entries (MCP servers, trust); others are
# removed from the team profile, also entries it had before.
python3 - "$HOME/.claude.json" "$P/.claude.json" <<'PY'
import json, sys
src = json.load(open(sys.argv[1]))
src["projects"]["/outside"] = {"mcpServers": {"private-books": {}}}
json.dump(src, open(sys.argv[1], "w"))
dst = json.load(open(sys.argv[2]))
dst["projects"]["/old-outside"] = {"mcpServers": {"private-chat": {}}}
json.dump(dst, open(sys.argv[2], "w"))
PY
"$TOOL" -p x
python3 - "$P/.claude.json" <<'PY' || fail "a project outside the roots reached the team profile"
import json, sys
p = json.load(open(sys.argv[1]))["projects"]
assert "/outside" not in p and "/old-outside" not in p, sorted(p)
assert "/a" in p, sorted(p)
PY

# An interactive session starts only inside a root; a headless run starts anywhere.
OUT="$(mktemp -d)"
if (cd "$OUT" && "$TOOL" 2>/dev/null); then fail "interactive start outside the roots was allowed"; fi
(cd "$OUT" && "$TOOL" -p x) || fail "headless run outside the roots was refused"
rm -rf "$OUT"

# --help is a claude flag, not the wrapper's.
"$TOOL" --help
call=(); while IFS= read -r l; do call+=("$l"); done < "$HOME/claude-call"
[[ ${call[0]} == "$P" && ${call[1]} == --help ]] || fail "--help did not reach claude: ${call[*]}"

# An interactive session starts at xhigh; a level or model of your own, and a headless run, stay as given.
args_of() { "$TOOL" "$@" 2>/dev/null; tail -n +2 "$HOME/claude-call" | paste -sd ' ' -; }
[[ $(args_of) == "--effort xhigh" ]] || fail "no default effort: $(args_of)"
[[ $(args_of -c) == "--effort xhigh -c" ]] || fail "no default effort with -c: $(args_of -c)"
[[ $(args_of -- --effort) == "--effort xhigh -- --effort" ]] || fail "a prompt was read as a flag"
for own in "--effort max" "--effort=max" "--model sonnet" "--model=sonnet" "-p x" "--version"; do
    read -ra words <<< "$own"
    [[ $(args_of "${words[@]}") == "$own" ]] || fail "$own was changed: $(args_of "${words[@]}")"
done

# An SSH shell on macOS carries the main account's token, which outranks the team login.
CLAUDE_CODE_OAUTH_TOKEN=main-token "$TOOL" -p x
[[ $(<"$HOME/claude-token") == none ]] || fail "the main account's token reached the team session"

# The session starts only while the team profile is logged in to the expected organisation.
rm -f "$HOME/claude-call"
echo other-org > "$HOME/.config/claude-pp/org-uuid"
if "$TOOL" -p x 2>/dev/null; then fail "started with a login to another organisation"; fi
[[ ! -e $HOME/claude-call ]] || fail "claude ran despite the wrong organisation"
rm "$HOME/.config/claude-pp/org-uuid"
if "$TOOL" -p x 2>/dev/null; then fail "started without an expected organisation ID"; fi
[[ ! -e $HOME/claude-call ]] || fail "claude ran without an expected organisation ID"

echo "ok"
