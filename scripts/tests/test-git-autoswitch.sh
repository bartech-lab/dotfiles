#!/usr/bin/env bash
set -euo pipefail

# A pre-push hook starts this file inside a real push of a real session: nothing of the outer
# git or of the outer session may reach a case below.
# shellcheck disable=SC2046  # one variable name per word
unset $(git rev-parse --local-env-vars) GIT_EXEC_PATH GIT_AUTOSWITCH_OFF \
    CLAUDECODE CLAUDE_CONFIG_DIR ANTIGRAVITY_AGENT GH_POST GH_POST_OK

TEST_ROOT=$(mktemp -d)
trap 'rm -rf "$TEST_ROOT"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1
export GIT_AUTOSWITCH_LOG="$TEST_ROOT/git-autoswitch.log"

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
TEST_HOME="$TEST_ROOT/the home"
export HOME="$TEST_HOME"
REMOTE="$TEST_ROOT/remote.git"
WORKTREE="$TEST_ROOT/worktree"

mkdir -p "$TEST_HOME/.local/bin"
ln -s "$REPO_ROOT/scripts/bin/git-autoswitch" "$TEST_HOME/.local/bin/git"

/usr/bin/git init --bare -b develop "$REMOTE" >/dev/null
/usr/bin/git init -b develop "$WORKTREE" >/dev/null
/usr/bin/git -C "$WORKTREE" config user.name "Git Autoswitch Test"
/usr/bin/git -C "$WORKTREE" config user.email "git-autoswitch@example.invalid"
/usr/bin/git -C "$WORKTREE" commit --allow-empty -m "Initial commit" >/dev/null
/usr/bin/git -C "$WORKTREE" remote add origin "$REMOTE"
/usr/bin/git -C "$WORKTREE" push -u origin develop >/dev/null
/usr/bin/git -C "$WORKTREE" switch -c feature/test >/dev/null
/usr/bin/git -C "$WORKTREE" commit --allow-empty -m "Feature commit" >/dev/null

PATH="$TEST_HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin" \
    /bin/bash -c 'cd "$1" && git push -u origin feature/test' _ "$WORKTREE" >/dev/null

branch=$(/usr/bin/git -C "$WORKTREE" branch --show-current)
if [[ "$branch" != "develop" ]]; then
    echo "Expected develop after push, got: $branch" >&2
    exit 1
fi

/usr/bin/git -C "$WORKTREE" switch -c feature/via-c >/dev/null
/usr/bin/git -C "$WORKTREE" commit --allow-empty -m "Via C commit" >/dev/null

# Agents invoke pushes as `git -C <repo> push` from another directory.
cd "$TEST_ROOT"
PATH="$TEST_HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin" \
    /bin/bash -c 'git -C "$1" push origin feature/via-c' _ "$WORKTREE" >/dev/null

branch=$(/usr/bin/git -C "$WORKTREE" branch --show-current)
if [[ "$branch" != "develop" ]]; then
    echo "Expected develop after -C push, got: $branch" >&2
    exit 1
fi

/usr/bin/git -C "$WORKTREE" switch -c feature/dry-run >/dev/null
/usr/bin/git -C "$WORKTREE" commit --allow-empty -m "Dry run commit" >/dev/null

# A dry run pushes nothing, so it must not leave the branch.
for flag in --dry-run -n; do
    PATH="$TEST_HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin" \
        /bin/bash -c 'cd "$1" && git push "$2" origin feature/dry-run' _ "$WORKTREE" "$flag" >/dev/null 2>&1
    branch=$(/usr/bin/git -C "$WORKTREE" branch --show-current)
    if [[ "$branch" != "feature/dry-run" ]]; then
        echo "Expected feature/dry-run after push $flag, got: $branch" >&2
        exit 1
    fi
done

/usr/bin/git -C "$WORKTREE" switch develop >/dev/null
/usr/bin/git -C "$WORKTREE" switch -c feature/subdir >/dev/null
mkdir -p "$WORKTREE/sub/dir"
/usr/bin/git -C "$WORKTREE" commit --allow-empty -m "Subdir commit" >/dev/null

# A push from a subdirectory of the main worktree still switches back.
PATH="$TEST_HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin" \
    /bin/bash -c 'cd "$1/sub/dir" && git push origin feature/subdir' _ "$WORKTREE" >/dev/null 2>&1

branch=$(/usr/bin/git -C "$WORKTREE" branch --show-current)
if [[ "$branch" != "develop" ]]; then
    echo "Expected develop after push from a subdirectory, got: $branch" >&2
    exit 1
fi

LINKED="$TEST_ROOT/linked"
/usr/bin/git -C "$WORKTREE" worktree add -b feature/linked "$LINKED" >/dev/null 2>&1
/usr/bin/git -C "$LINKED" commit --allow-empty -m "Linked worktree commit" >/dev/null

# develop is checked out in the main worktree, so a linked worktree must stay
# on its branch and the push must still exit 0.
if ! PATH="$TEST_HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin" \
    /bin/bash -c 'cd "$1" && git push origin feature/linked' _ "$LINKED" >/dev/null 2>&1; then
    echo "Expected exit 0 after push from a linked worktree" >&2
    exit 1
fi

branch=$(/usr/bin/git -C "$LINKED" branch --show-current)
if [[ "$branch" != "feature/linked" ]]; then
    echo "Expected feature/linked after push from a linked worktree, got: $branch" >&2
    exit 1
fi

# Lock inside a Claude Code session: git asks the publish gate before each push. Stand-in gate: it
# writes down its arguments and its stdin and ends with the code in FAKE_GATE_EXIT.
GATE="$HOME/.agents/hooks/publish-gate.py"
GATE_ARGS="$TEST_ROOT/gate.args"
GATE_STDIN="$TEST_ROOT/gate.stdin"
mkdir -p "${GATE%/*}"
cat >"$GATE" <<GATE_PY
import os, sys
open("$GATE_ARGS", "a").write(repr(sys.argv[1:]) + "\\n")
open("$GATE_STDIN", "a").write(sys.stdin.read())
code = int(os.environ.get("FAKE_GATE_EXIT", "0"))
if code:
    print("stand-in gate: no", file=sys.stderr)
sys.exit(code)
GATE_PY

SHIM_PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin"
ZERO=0000000000000000000000000000000000000000
OUT="$TEST_ROOT/out"
ERR="$TEST_ROOT/err"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

# new_case NAME -> WT on feature/x with one commit that REMOTE does not have
new_case() {
    REMOTE="$TEST_ROOT/$1.git"
    WT="$TEST_ROOT/$1"
    /usr/bin/git init --bare -b develop "$REMOTE" >/dev/null
    /usr/bin/git init -b develop "$WT" >/dev/null
    /usr/bin/git -C "$WT" config user.name "Git Autoswitch Test"
    /usr/bin/git -C "$WT" config user.email "git-autoswitch@example.invalid"
    /usr/bin/git -C "$WT" commit --allow-empty -m "Initial commit" >/dev/null
    /usr/bin/git -C "$WT" remote add origin "$REMOTE"
    /usr/bin/git -C "$WT" push -q origin develop 2>/dev/null
    /usr/bin/git -C "$WT" switch -q -c feature/x
    /usr/bin/git -C "$WT" commit --allow-empty -m "Feature commit" >/dev/null
}

# run DIR [NAME=VALUE...] git ARGS... -> rc, $OUT, $ERR, and what the gate saw in this call
run() {
    local dir=$1
    shift
    rm -f "$GATE_ARGS" "$GATE_STDIN"
    rc=0
    (cd "$dir" && env PATH="$SHIM_PATH" "$@") >"$OUT" 2>"$ERR" || rc=$?
}

# The line that git gives a pre-push hook for a branch that REMOTE does not have.
new_ref() {
    echo "refs/heads/$1 $(/usr/bin/git -C "$WT" rev-parse "refs/heads/$1") refs/heads/$1 $ZERO"
}

remote_refs() {
    /usr/bin/git -C "$REMOTE" for-each-ref --format='%(refname)'
}

expect_gate_once() {
    local label=$1 refs_sent=$2 got=""
    [[ -f "$GATE_ARGS" ]] && got=$(cat "$GATE_ARGS")
    [[ "$got" == "['--push', 'origin', '$REMOTE']" ]] || fail "$label: the gate was called with '$got'"
    got=$(sort "$GATE_STDIN" 2>/dev/null) || got=""
    [[ "$got" == "$(sort <<<"$refs_sent")" ]] || fail "$label: the gate read '$got', expected '$refs_sent'"
}

expect_no_gate() {
    [[ ! -f "$GATE_ARGS" ]] || fail "$1: the gate was called with $(cat "$GATE_ARGS")"
}

expect_nothing_sent() {
    [[ "$rc" -ne 0 ]] || fail "$1: the push ended with 0"
    [[ "$(remote_refs)" == refs/heads/develop ]] || fail "$1: the remote has $(remote_refs)"
    [[ "$(/usr/bin/git -C "$WT" branch --show-current)" == feature/x ]] || fail "$1: the branch was switched"
}

# expect_sent LABEL BRANCH_AFTERWARDS
expect_sent() {
    local got
    [[ "$rc" -eq 0 ]] || fail "$1: exit code $rc: $(cat "$ERR")"
    grep -qx refs/heads/feature/x <<<"$(remote_refs)" || fail "$1: the branch did not arrive"
    got=$(/usr/bin/git -C "$WT" branch --show-current)
    [[ "$got" == "$2" ]] || fail "$1: expected branch $2 afterwards, got $got"
}

new_case refused
line=$(new_ref feature/x)
run "$WT" CLAUDECODE=1 FAKE_GATE_EXIT=3 git push origin feature/x
expect_nothing_sent "refused push"
expect_gate_once "refused push" "$line"
grep -q "stand-in gate: no" "$ERR" || fail "refused push: the reason of the gate is missing"
run "$TEST_ROOT" CLAUDECODE=1 FAKE_GATE_EXIT=1 git -C "$WT" push origin feature/x
expect_nothing_sent "refused git -C push"
expect_gate_once "refused git -C push" "$line"
run "$WT" CLAUDECODE=1 FAKE_GATE_EXIT=3 GIT_AUTOSWITCH_OFF=1 git push origin feature/x
expect_nothing_sent "refused push with the switch off"
expect_gate_once "refused push with the switch off" "$line"

# The default account, however its config folder is written.
for config in "" "$HOME/.claude" "$HOME/.claude/"; do
    run "$WT" CLAUDECODE=1 CLAUDE_CONFIG_DIR="$config" FAKE_GATE_EXIT=3 git push origin feature/x
    expect_nothing_sent "default account as '$config'"
    expect_gate_once "default account as '$config'" "$line"
done

# Antigravity, whatever Claude's own variables say.
for config in "" "$HOME/.claude-other"; do
    run "$WT" ANTIGRAVITY_AGENT=1 CLAUDE_CONFIG_DIR="$config" FAKE_GATE_EXIT=3 git push origin feature/x
    expect_nothing_sent "Antigravity, folder '$config'"
    expect_gate_once "Antigravity, folder '$config'" "$line"
done

# A command that is no push gets no extra options.
run "$WT" CLAUDECODE=1 git config --list --show-scope
[[ "$rc" -eq 0 ]] || fail "git config in a session: exit code $rc"
if grep -q '^command' "$OUT"; then
    fail "git config in a session got options: $(grep '^command' "$OUT")"
fi
expect_no_gate "git config in a session"

new_case allowed
line=$(new_ref feature/x)
run "$WT" CLAUDECODE=1 git push origin feature/x
expect_sent "allowed push" develop
expect_gate_once "allowed push" "$line"

new_case allowed-c
line=$(new_ref feature/x)
run "$TEST_ROOT" CLAUDECODE=1 git -C "$WT" push origin feature/x
expect_sent "allowed git -C push" develop
expect_gate_once "allowed git -C push" "$line"

new_case allowed-off
line=$(new_ref feature/x)
run "$WT" CLAUDECODE=1 GIT_AUTOSWITCH_OFF=1 git push origin feature/x
expect_sent "allowed push with the switch off" feature/x
expect_gate_once "allowed push with the switch off" "$line"

# A tag that goes along only because of the configuration.
new_case follow
/usr/bin/git -C "$WT" config push.followTags true
/usr/bin/git -C "$WT" tag -a v1.0.0 -m v1.0.0
refs_sent="$(new_ref feature/x)
refs/tags/v1.0.0 $(/usr/bin/git -C "$WT" rev-parse refs/tags/v1.0.0) refs/tags/v1.0.0 $ZERO"
run "$WT" CLAUDECODE=1 FAKE_GATE_EXIT=3 git push origin feature/x
expect_nothing_sent "push that takes a tag along"
expect_gate_once "push that takes a tag along" "$refs_sent"

# The repository's own pre-push hook, from .git/hooks and from core.hooksPath.
for place in dot-git hooks-path; do
    new_case "own-$place"
    hooks="$WT/.git/hooks"
    if [[ "$place" == hooks-path ]]; then
        hooks="$TEST_ROOT/$place hooks"
        /usr/bin/git -C "$WT" config core.hooksPath "$hooks"
    fi
    mkdir -p "$hooks"
    cat >"$hooks/pre-push" <<'HOOK'
#!/bin/sh
cat >"$OWN_HOOK_LOG"
exit "${OWN_HOOK_EXIT:-0}"
HOOK
    chmod +x "$hooks/pre-push"
    /usr/bin/git -C "$WT" branch feature/y
    refs_sent="$(new_ref feature/x)
$(new_ref feature/y)"
    log="$TEST_ROOT/own-$place.log"

    run "$WT" CLAUDECODE=1 OWN_HOOK_LOG="$log" OWN_HOOK_EXIT=1 git push origin feature/x feature/y
    expect_nothing_sent "own hook in $place says no"

    run "$WT" CLAUDECODE=1 OWN_HOOK_LOG="$log" FAKE_GATE_EXIT=3 git push origin feature/x feature/y
    expect_nothing_sent "gate says no, own hook in $place says yes"

    rm -f "$log"
    run "$WT" CLAUDECODE=1 OWN_HOOK_LOG="$log" git push origin feature/x feature/y
    expect_sent "own hook in $place" develop
    expect_gate_once "own hook in $place" "$refs_sent"
    got=$(sort "$log" 2>/dev/null) || got=""
    [[ "$got" == "$(sort <<<"$refs_sent")" ]] || fail "own hook in $place read '$got', expected '$refs_sent'"
done

# Everywhere else a push works as if there were no gate, also one that would refuse.
# free_push NAME [NAME=VALUE...]
free_push() {
    local name=$1
    shift
    new_case "free-$name"
    run "$WT" "$@" FAKE_GATE_EXIT=3 git push origin feature/x
    expect_sent "$name" develop
    expect_no_gate "$name"
}

free_push outside-a-session
free_push empty-CLAUDECODE CLAUDECODE=
free_push another-account CLAUDECODE=1 CLAUDE_CONFIG_DIR="$HOME/.claude-other"
rm "$GATE"
free_push no-gate-file CLAUDECODE=1
free_push no-gate-file-antigravity ANTIGRAVITY_AGENT=1

echo "git-autoswitch test passed"
