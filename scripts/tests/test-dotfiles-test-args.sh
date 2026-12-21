#!/usr/bin/env bash
# dotfiles-test must answer --help and reject unknown arguments without running any suite,
# and find the suites when a push hook of a linked worktree calls it.
set -uo pipefail
bin="$(dirname "$(readlink -f "$0")")/../bin/dotfiles-test"
fail() { echo "FAIL: $*" >&2; exit 1; }

for opt in --help -h; do
  out=$(timeout 5 bash "$bin" "$opt" 2>&1); rc=$?
  ((rc == 0)) || fail "$opt exited $rc"
  [[ $out == Usage:* ]] || fail "$opt printed: ${out:0:200}"
  [[ $out != *"suites passed"* ]] || fail "$opt ran the suites"
done

out=$(timeout 5 bash "$bin" --bogus 2>&1); rc=$?
((rc == 2)) || fail "--bogus exited $rc"
[[ $out == *"unknown argument: --bogus"* ]] || fail "--bogus printed: ${out:0:200}"

# git exports GIT_DIR to the hooks of a linked worktree; it must not move the root.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
git init -q "$tmp/main" && mkdir -p "$tmp/main/scripts/bin" "$tmp/main/tests"
cp "$bin" "$tmp/main/scripts/bin/"
printf 'exit 0\n' > "$tmp/main/tests/test-one.sh"
git -C "$tmp/main" add -A
git -C "$tmp/main" -c user.name=t -c user.email=t@example.com -c core.hooksPath=/dev/null commit -qm t
git -C "$tmp/main" worktree add -q "$tmp/linked" -b linked
out=$(GIT_DIR=$(git -C "$tmp/linked" rev-parse --absolute-git-dir) timeout 30 bash "$tmp/linked/scripts/bin/dotfiles-test" 2>&1); rc=$?
((rc == 0)) || fail "in a linked worktree's push hook it exited $rc: ${out:0:200}"
[[ $out == *"1 of 1 suites passed"* ]] || fail "in a linked worktree's push hook it printed: ${out:0:200}"

echo "PASS test-dotfiles-test-args"
