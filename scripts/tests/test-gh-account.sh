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

echo "gh-account test passed"
