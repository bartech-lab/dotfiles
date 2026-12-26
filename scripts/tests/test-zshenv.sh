#!/usr/bin/env bash
set -euo pipefail

# Every new zsh reads ~/.zshenv, which puts Homebrew and ~/.local/bin first on PATH. A program that an
# agent starts there must still find the git and gh wrappers: they are its lock for posts and releases.
command -v zsh >/dev/null || { echo "zshenv test skipped: no zsh"; exit 0; }

TEST_ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TEST_ROOT"' EXIT
REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
ZSH=$(command -v zsh)
SHIMS="$TEST_ROOT/the home/dotfiles/scripts/shims"

mkdir -p "$TEST_ROOT/the home/.local/bin"
ln -s "$REPO_ROOT" "$TEST_ROOT/the home/dotfiles"
echo 'source "$HOME/dotfiles/zsh/zshenv.zsh"' >"$TEST_ROOT/the home/.zshenv"
for name in git gh; do
    printf '#!/bin/sh\n' >"$TEST_ROOT/the home/.local/bin/$name"
    chmod +x "$TEST_ROOT/the home/.local/bin/$name"
done

# found [NAME=VALUE...] -> the git and the gh that a program finds when a new zsh starts it
found() {
    env -i HOME="$TEST_ROOT/the home" PATH=/usr/bin:/bin "$@" "$ZSH" -c '/bin/sh -c "command -v git; command -v gh"'
}

for session in CLAUDECODE=1 ANTIGRAVITY_AGENT=1; do
    got=$(found "$session")
    [[ "$got" == "$SHIMS/git"$'\n'"$SHIMS/gh" ]] || { echo "FAIL: with $session a program finds: $got" >&2; exit 1; }
done

# Anywhere else (ssh commands, jobs) the order stays: no switch of the branch after a push there.
for other in A=1 CLAUDECODE= ANTIGRAVITY_AGENT=; do
    got=$(found "$other")
    [[ -n "$got" && "$got" != *"$SHIMS"* ]] || { echo "FAIL: outside an agent's session ($other) a program finds: $got" >&2; exit 1; }
done

echo "zshenv test passed"
