#!/bin/bash
# install.sh installs yarn only from a download with the right checksum, and changes no shell file.
set -euo pipefail

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/test-install-yarn.XXXXXX")
trap 'rm -rf "$ROOT"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

code=$(sed -n '/^yarn_switch() {/,/^}/p' "$DOTFILES/install.sh")
[[ -n "$code" ]] || fail "yarn_switch is not in install.sh"
version=$(sed -n 's/.*local version="\([^"]*\)".*/\1/p' <<< "$code")

# A download of our own: "yarn" is a script that knows its version.
mkdir -p "$ROOT/zip" "$ROOT/bin" "$ROOT/home"
printf '#!/bin/sh\necho "%s"\n' "$version" > "$ROOT/zip/yarn"
chmod +x "$ROOT/zip/yarn"
bsdtar -cf "$ROOT/yarn.zip" --format zip -C "$ROOT/zip" yarn
cat > "$ROOT/bin/curl" <<SH
#!/bin/bash
echo "\$*" >> "$ROOT/downloads"
while [[ "\$1" != -o ]]; do shift; done
cp "$ROOT/yarn.zip" "\$2"
SH
chmod +x "$ROOT/bin/curl"
sum=$(sha256sum "$ROOT/yarn.zip" | cut -d' ' -f1)
own=$(sed -E "s/sum=[0-9a-f]{64}/sum=$sum/" <<< "$code")
run() { HOME="$ROOT/home" PATH="$ROOT/bin:$PATH" DRY_RUN="$2" bash -c "set -euo pipefail"$'\n'"$1"$'\nyarn_switch'; }
downloads() { [[ -e "$ROOT/downloads" ]] && wc -l < "$ROOT/downloads" || echo 0; }

run "$own" true > /dev/null
[[ -z "$(ls -A "$ROOT/home")" && "$(downloads)" -eq 0 ]] || fail "--dry-run downloaded or wrote something"

[[ "$(run "$code" false 2> /dev/null)" == *"was not installed"* ]] || fail "a wrong checksum was not reported"
[[ -z "$(ls -A "$ROOT/home")" ]] || fail "a download with a wrong checksum was installed"

run "$own" false > /dev/null
[[ "$("$ROOT/home/.local/bin/yarn")" == "$version" ]] || fail "the link in .local/bin does not start"
[[ "$(ls -A "$ROOT/home" | tr '\n' ' ')" == ".local .yarn " ]] || fail "more was written than yarn: $(ls -A "$ROOT/home")"

before=$(downloads)
rm "$ROOT/home/.local/bin/yarn"
run "$own" false > /dev/null
[[ "$(downloads)" -eq "$before" ]] || fail "the same version was downloaded again"
[[ -x "$ROOT/home/.local/bin/yarn" ]] || fail "a missing link was not set again"

printf '#!/bin/sh\necho 0.0.1\n' > "$ROOT/home/.yarn/switch/bin/yarn"
run "$own" false > /dev/null
[[ "$("$ROOT/home/.local/bin/yarn")" == "$version" ]] || fail "an older version was not replaced"
echo "ok: install.sh installs yarn from a checked download and leaves the shell files alone"
