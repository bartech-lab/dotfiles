#!/bin/bash
# install.sh --dry-run must not delete anything in HOME (Linux: the old Spectacle drop-in).
set -euo pipefail

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/test-install-dry-run.XXXXXX")
trap 'rm -rf "$ROOT"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

[[ "$(uname -s)" == Linux ]] || { echo "skip: Linux-only path"; exit 0; }

dropin="$ROOT/.config/systemd/user/app-org.kde.spectacle.service.d/amd-gpu.conf"
mkdir -p "$(dirname "$dropin")"
touch "$dropin"
HOME="$ROOT" timeout 120 bash "$DOTFILES/install.sh" --dry-run >/dev/null 2>&1 || fail "install.sh --dry-run exited non-zero"
[[ -e "$dropin" ]] || fail "--dry-run deleted $dropin"
echo "ok: install.sh --dry-run deletes nothing"
