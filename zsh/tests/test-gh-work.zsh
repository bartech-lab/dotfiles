#!/usr/bin/env zsh
# The gh wrapper in zshenv.zsh picks the work login only inside ~/Projects/work/.
emulate -R zsh
setopt err_return no_unset pipe_fail

TEST_ROOT=$(mktemp -d)
trap 'rm -rf "$TEST_ROOT"' EXIT
REPO_ROOT=${0:A:h:h:h}
fail() { print -u2 -- "FAIL: $*"; exit 1 }

BIN="$TEST_ROOT/bin"
mkdir -p "$BIN"
print -rl -- '#!/bin/sh' 'echo "dir=${GH_CONFIG_DIR:-personal} args=$*"' > "$BIN/gh"
chmod +x "$BIN/gh"

export HOME="$TEST_ROOT/home"
mkdir -p "$HOME/Projects/work/repo/sub" "$HOME/Projects/workshop" "$HOME/elsewhere"
unset GH_CONFIG_DIR
source "$REPO_ROOT/zsh/zshenv.zsh"
path=("$BIN" $path)

in() { cd "$1" && gh pr list }
work="dir=$HOME/.config/gh-work args=pr list"
personal="dir=personal args=pr list"

[[ $(in "$HOME/Projects/work") == "$work" ]] || fail "work folder itself"
[[ $(in "$HOME/Projects/work/repo/sub") == "$work" ]] || fail "subfolder of a work repo"
[[ $(in "$HOME/Projects/workshop") == "$personal" ]] || fail "sibling folder sharing the prefix"
[[ $(in "$HOME/elsewhere") == "$personal" ]] || fail "outside Projects"
[[ $(cd "$HOME/Projects/work/repo" && GH_CONFIG_DIR=/explicit gh x) == "dir=/explicit args=x" ]] || fail "explicit GH_CONFIG_DIR"
print -- "ok"
