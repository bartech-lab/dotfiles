#!/usr/bin/env bash
set -euo pipefail

TEST_ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TEST_ROOT"' EXIT

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
WRAPPER="$REPO_ROOT/scripts/bin/gh-account"

export HOME="$TEST_ROOT/home"
WORK_CFG="$HOME/.config/gh-work"
mkdir -p "$HOME/Projects/work/sub/dir" "$HOME/Projects/workshop" \
    "$HOME/Projects/work-old" "$HOME/elsewhere" "$WORK_CFG"

# Fake gh: first line is the config dir (or "personal"), then one line per argument.
FAKE_GH="$TEST_ROOT/fake-gh"
cat >"$FAKE_GH" <<'FAKE'
#!/usr/bin/env bash
echo "cfg=${GH_CONFIG_DIR:-personal}"
for a in "$@"; do echo "arg=$a"; done
exit "${FAKE_GH_EXIT:-0}"
FAKE
chmod +x "$FAKE_GH"
export GH_ACCOUNT_REAL_GH="$FAKE_GH"
unset GH_CONFIG_DIR

fail() {
    echo "FAIL: $1" >&2
    exit 1
}

# run_in DIR ARGS... -> stdout of the wrapper
run_in() {
    local dir=$1
    shift
    (cd "$dir" && "$WRAPPER" "$@")
}

expect_cfg() {
    local label=$1 expected=$2 dir=$3
    shift 3
    local got
    got=$(run_in "$dir" "$@")
    got=${got%%$'\n'*}
    [[ "$got" == "cfg=$expected" ]] || fail "$label: expected cfg=$expected, got $got"
}

WORK="cfg=$WORK_CFG"
WORK=${WORK#cfg=}
OUT="$HOME/elsewhere"

printf 'acme\nGlobex\n' >"$WORK_CFG/owners"

# Rule (a): current directory.
expect_cfg "work folder itself" "$WORK" "$HOME/Projects/work" pr list
expect_cfg "work subfolder" "$WORK" "$HOME/Projects/work/sub/dir" pr list
expect_cfg "sibling sharing prefix (workshop)" personal "$HOME/Projects/workshop" pr list
expect_cfg "sibling sharing prefix (work-old)" personal "$HOME/Projects/work-old" pr list
expect_cfg "outside" personal "$OUT" pr list

# Rule (b): repository owner.
expect_cfg "-R OWNER/REPO" "$WORK" "$OUT" pr list -R acme/app
expect_cfg "-R HOST/OWNER/REPO" "$WORK" "$OUT" pr list -R github.com/acme/app
expect_cfg "-R URL" "$WORK" "$OUT" pr list -R https://github.com/acme/app
expect_cfg "--repo VALUE" "$WORK" "$OUT" pr list --repo acme/app
expect_cfg "--repo=VALUE" "$WORK" "$OUT" pr list --repo=acme/app
expect_cfg "-RVALUE" "$WORK" "$OUT" pr list -Racme/app
expect_cfg "--repo=URL" "$WORK" "$OUT" pr list --repo=https://github.com/acme/app
expect_cfg "case-insensitive owner (arg upper)" "$WORK" "$OUT" pr list -R ACME/app
expect_cfg "case-insensitive owner (file mixed)" "$WORK" "$OUT" pr list -R globex/app
expect_cfg "second owner line" "$WORK" "$OUT" pr list -R Globex/app
expect_cfg "unlisted owner" personal "$OUT" pr list -R other/app
expect_cfg "owner longer than listed (acme-labs)" personal "$OUT" pr list -R acme-labs/app
expect_cfg "owner shorter than listed (acm)" personal "$OUT" pr list -R acm/app
expect_cfg "repo name equals listed owner" personal "$OUT" pr list -R other/acme
expect_cfg "owner only in later non-repo arg" personal "$OUT" pr list --title acme/app
expect_cfg "no repo flag at all" personal "$OUT" pr list

# Missing owners file: only rule (a) applies.
rm "$WORK_CFG/owners"
expect_cfg "missing owners file, listed-style owner" personal "$OUT" pr list -R acme/app
expect_cfg "missing owners file, work folder" "$WORK" "$HOME/Projects/work" pr list -R acme/app
printf 'acme\n' >"$WORK_CFG/owners"

# An explicit GH_CONFIG_DIR is never changed.
got=$(cd "$HOME/Projects/work" && GH_CONFIG_DIR="$TEST_ROOT/custom" "$WRAPPER" pr list)
got=${got%%$'\n'*}
[[ "$got" == "cfg=$TEST_ROOT/custom" ]] || fail "explicit GH_CONFIG_DIR in work folder: got $got"
got=$(cd "$OUT" && GH_CONFIG_DIR="$TEST_ROOT/custom" "$WRAPPER" pr list -R acme/app)
got=${got%%$'\n'*}
[[ "$got" == "cfg=$TEST_ROOT/custom" ]] || fail "explicit GH_CONFIG_DIR with work owner: got $got"

# An empty GH_CONFIG_DIR counts as unset.
got=$(cd "$HOME/Projects/work" && GH_CONFIG_DIR='' "$WRAPPER" pr list)
got=${got%%$'\n'*}
[[ "$got" == "cfg=$WORK" ]] || fail "empty GH_CONFIG_DIR in work folder: got $got"

# Arguments pass through unchanged, including spaces, empty strings and globs.
expected=$'cfg=personal\narg=issue\narg=create\narg=--title\narg=hello  big world\narg=\narg=*\narg=-R\narg=other/app'
got=$(run_in "$OUT" issue create --title "hello  big world" "" '*' -R other/app)
[[ "$got" == "$expected" ]] || fail "arguments changed: got $(printf '%q' "$got")"

# Work account also passes arguments through unchanged.
expected=$'cfg='"$WORK"$'\narg=pr\narg=view\narg=--repo=acme/my app'
got=$(run_in "$HOME/Projects/work" pr view "--repo=acme/my app")
[[ "$got" == "$expected" ]] || fail "work arguments changed: got $(printf '%q' "$got")"

# Exit code of the real gh passes through.
rc=0
(cd "$OUT" && FAKE_GH_EXIT=7 "$WRAPPER" pr list >/dev/null) || rc=$?
[[ "$rc" -eq 7 ]] || fail "exit code: expected 7, got $rc"
rc=0
(cd "$OUT" && FAKE_GH_EXIT=0 "$WRAPPER" pr list >/dev/null) || rc=$?
[[ "$rc" -eq 0 ]] || fail "exit code: expected 0, got $rc"

# Lock inside an agent's session: the publish gate judges each call. Fake gate: it writes
# down its arguments, reads stdin, prints a line, and refuses every call with the word "create".
GATE="$HOME/.agents/hooks/publish-gate.py"
GATE_LOG="$TEST_ROOT/gate.log"
mkdir -p "${GATE%/*}"
cat >"$GATE" <<GATE_PY
import sys
open("$GATE_LOG", "a").write(repr(sys.argv[1:]) + "\\n")
sys.stdin.read()
print("gate was here")
if "crash" in sys.argv: raise RuntimeError("broken gate")
if "create" in sys.argv: sys.exit("no yes for this post")
GATE_PY

# agent ARGS... -> stdout of the wrapper inside a session of the default account
agent() { (cd "$OUT" && CLAUDECODE=1 "$WRAPPER" "$@" 2>"$TEST_ROOT/err"); }

expect_gate() {
    local label=$1 expected=$2 got=""
    [[ -f "$GATE_LOG" ]] && got=$(cat "$GATE_LOG")
    rm -f "$GATE_LOG"
    [[ "$got" == "$expected" ]] || fail "$label: the gate saw '$got', expected '$expected'"
}

unset CLAUDECODE CLAUDE_CONFIG_DIR ANTIGRAVITY_AGENT
expect_cfg "outside a session" personal "$OUT" issue create
expect_gate "outside a session" ""

got=$(agent pr view "two  words" "")
[[ "$got" == $'cfg=personal\narg=pr\narg=view\narg=two  words\narg=' ]] || fail "allowed call in a session: got $(printf '%q' "$got")"
expect_gate "allowed call in a session" "['--gh', '--', 'pr', 'view', 'two  words', '']"

rc=0
got=$(agent issue create --title x) || rc=$?
[[ "$rc" -eq 3 && -z "$got" ]] || fail "refused post: exit code $rc, output '$got'"
grep -q "no yes for this post" "$TEST_ROOT/err" || fail "refused post: the reason is missing"
rm -f "$GATE_LOG"

rc=0
got=$(agent pr crash) || rc=$?
[[ "$rc" -eq 3 && -z "$got" ]] || fail "broken gate: exit code $rc, output '$got'"
rm -f "$GATE_LOG"

# The work account is locked too, and the text on stdin still reaches gh.
rc=0
got=$(cd "$HOME/Projects/work" && CLAUDECODE=1 "$WRAPPER" pr create 2>/dev/null) || rc=$?
[[ "$rc" -eq 3 && -z "$got" ]] || fail "refused post in the work folder: exit code $rc, output '$got'"
printf '#!/usr/bin/env bash\ncat\n' >"$TEST_ROOT/cat-gh" && chmod +x "$TEST_ROOT/cat-gh"
got=$(printf 'body text' | GH_ACCOUNT_REAL_GH="$TEST_ROOT/cat-gh" agent api graphql --input -)
[[ "$got" == "body text" ]] || fail "stdin did not reach gh: got '$got'"
rm -f "$GATE_LOG"

for own in "$HOME/.claude" "$HOME/.claude/"; do
    CLAUDE_CONFIG_DIR=$own agent pr view >/dev/null
    expect_gate "default account as $own" "['--gh', '--', 'pr', 'view']"
done
CLAUDE_CONFIG_DIR="$HOME/.claude-other" agent issue create >/dev/null || fail "another account: the call was refused"
expect_gate "another account" ""

# Antigravity has the lock too, whatever Claude's own variables say.
antigravity() { (cd "$OUT" && ANTIGRAVITY_AGENT=1 "$WRAPPER" "$@" 2>/dev/null); }
for other in "" "$HOME/.claude-other"; do
    rc=0
    got=$(CLAUDE_CONFIG_DIR=$other antigravity issue create) || rc=$?
    [[ "$rc" -eq 3 && -z "$got" ]] || fail "refused post in Antigravity, folder '$other': exit code $rc, output '$got'"
    expect_gate "Antigravity, folder '$other'" "['--gh', '--', 'issue', 'create']"
done

rm "$GATE"
agent issue create >/dev/null || fail "machine without the gate: the call was refused"
antigravity issue create >/dev/null || fail "Antigravity without the gate: the call was refused"

echo "gh-account test passed"
