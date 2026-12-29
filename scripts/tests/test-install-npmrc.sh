#!/bin/bash
# install.sh adds the npm waiting time to ~/.npmrc and keeps everything that is already there.
set -euo pipefail

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/test-install-npmrc.XXXXXX")
trap 'rm -rf "$ROOT"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

code=$(sed -n '/^npm_release_wait() {/,/^}/p' "$DOTFILES/install.sh")
[[ -n "$code" ]] || fail "npm_release_wait is not in install.sh"
run() { HOME="$ROOT" DRY_RUN="$1" bash -c "$code"$'\nnpm_release_wait' >/dev/null; }

run true
[[ ! -e "$ROOT/.npmrc" ]] || fail "--dry-run wrote ~/.npmrc"

run false
[[ "$(cat "$ROOT/.npmrc")" == "min-release-age=7" ]] || fail "a new ~/.npmrc holds: $(cat "$ROOT/.npmrc")"
[[ "$(ls -l "$ROOT/.npmrc" | cut -c1-10)" == "-rw-------" ]] || fail "a new ~/.npmrc can be read by others"

run false
[[ "$(wc -l < "$ROOT/.npmrc")" -eq 1 ]] || fail "a second run added the line again"

printf 'save-exact=true\nmin-release-age=3\n' > "$ROOT/.npmrc"
run false
[[ "$(cat "$ROOT/.npmrc")" == $'save-exact=true\nmin-release-age=3' ]] || fail "an own waiting time was changed"

echo 'save-exact=true' > "$ROOT/.npmrc"
run false
[[ "$(cat "$ROOT/.npmrc")" == $'save-exact=true\nmin-release-age=7' ]] || fail "an existing setting was lost"
echo "ok: install.sh adds the npm waiting time and keeps the rest of ~/.npmrc"
