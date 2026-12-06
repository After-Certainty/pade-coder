#!/usr/bin/env bash
# Credential-free install_release smoke tests (no PADE/broker tokens).
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"

shim_dir=""
# macOS CI/dev hosts often lack util-linux flock; Debian workspaces have it.
# Provide a no-op shim only for these local smoke tests.
if ! command -v flock > /dev/null 2>&1; then
  shim_dir="$(mktemp -d)"
  printf '#!/bin/sh\nshift\nexec "$@"\n' > "$shim_dir/flock"
  chmod +x "$shim_dir/flock"
  export PATH="$shim_dir:$PATH"
fi

# shellcheck disable=SC1091
source "$root/scripts/releases.sh"

tmpdir="$(mktemp -d)"
trap 'rm -rf "$shim_dir" "$tmpdir"' EXIT

# Some curl builds disable file://. Keep installer tests credential-free and offline.
download_file() (
  set -euo pipefail
  local url="$1" destination="$2" _limit_mib="$3"
  case "$url" in
    file://*)
      cp "${url#file://}" "$destination"
      ;;
    *)
      curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location \
        --retry 2 --connect-timeout 10 --max-time 300 --max-filesize "$((_limit_mib * 1024 * 1024))" \
        -o "$destination" "$url"
      ;;
  esac
)

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

pass() {
  printf 'PASS: %s\n' "$*"
}

printf '== sha256 pin shape ==\n'
pin_count=0
while IFS= read -r pin; do
  [[ -n "$pin" ]] || continue
  [[ "$pin" =~ ^[a-f0-9]{64}$ ]] || fail "digest is not 64 hex: $pin"
  pin_count=$((pin_count + 1))
done < <(
  {
    rg -o --no-filename '[a-f0-9]{40,}' "$root/scripts/development.sh" || true
    rg -o --no-filename 'rc_go_sha256\s*=\s*"([a-f0-9]+)"' -r '$1' "$root/pade.tf" || true
  } | sort -u
)
((pin_count >= 4)) || fail "expected mise/codex/cursor/go digests, found $pin_count"
pass "literal release digests are 64 lowercase hex ($pin_count unique)"

printf '== install_release rejects malformed digests ==\n'
if install_release "$tmpdir/bad-sha" tool "file:///dev/null" 'deadbeef' binary 1 2> /dev/null; then
  fail "install_release accepted a non-64-hex digest"
fi
pass "non-64-hex digest rejected"

printf '== checksum rejection ==\n'
payload="$tmpdir/payload.bin"
printf 'hello-release\n' > "$payload"
good_sha="$(sha256sum "$payload" | awk '{print $1}')"
bad_sha='0000000000000000000000000000000000000000000000000000000000000000'
if install_release "$tmpdir/reject" tool "file://$payload" "$bad_sha" binary 1 2> /tmp/install_release.reject.log; then
  fail "install_release accepted a mismatched checksum"
fi
pass "checksum mismatch fails closed"

printf '== binary install + repeat ==\n'
dest="$tmpdir/ok-binary"
install_release "$dest" tool "file://$payload" "$good_sha" binary 1
[[ -x "$dest/tool" ]] || fail "executable missing after binary install"
[[ "$(cat "$dest/.artifact-sha256")" == "$good_sha" ]] || fail "artifact digest marker mismatch"
marker="$dest/.installed-once"
printf 'once\n' > "$marker"
install_release "$dest" tool "file://$payload" "$good_sha" binary 1
[[ -f "$marker" ]] || fail "repeat install rebuilt destination unexpectedly"
pass "binary install and repeat skip"

printf '== archive layout (strip-components) ==\n'
archive_dir="$tmpdir/archive-src"
mkdir -p "$archive_dir/nested/bin"
printf '#!/bin/sh\necho archive-ok\n' > "$archive_dir/nested/bin/tool"
chmod +x "$archive_dir/nested/bin/tool"
tar -C "$archive_dir" -czf "$tmpdir/tool.tgz" nested
arch_sha="$(sha256sum "$tmpdir/tool.tgz" | awk '{print $1}')"
arch_dest="$tmpdir/ok-archive"
install_release "$arch_dest" bin/tool "file://$tmpdir/tool.tgz" "$arch_sha" 1 1
[[ -x "$arch_dest/bin/tool" ]] || fail "archive executable missing after strip-components=1"
pass "archive strip-components layout"

printf '== pinned mise artifact (optional network) ==\n'
if [[ "${INSTALL_RELEASE_NETWORK:-0}" == 1 ]]; then
  mise_version=v2026.11.15
  mise_sha=e73c31d180fce11e0852f354f112b1b0d7412f666d725fe3fbb39d1dfb147676
  mise_dest="$tmpdir/mise"
  install_release "$mise_dest" mise \
    "https://github.com/jdx/mise/releases/download/$mise_version/mise-$mise_version-linux-x64" \
    "$mise_sha" binary 100
  [[ -x "$mise_dest/mise" ]] || fail "mise binary missing"
  "$mise_dest/mise" --version > /dev/null
  pass "pinned mise release installs and runs"
else
  printf 'NOTE: set INSTALL_RELEASE_NETWORK=1 to exercise the pinned mise download\n'
fi

printf '\ninstall_release smoke tests passed.\n'
