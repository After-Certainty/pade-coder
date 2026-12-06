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

content_length_bytes() {
  local url="$1"
  curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location \
    --retry 2 --connect-timeout 10 --max-time 60 --head "$url" \
    | awk 'BEGIN { IGNORECASE = 1 } /^content-length:/ { print $2 }' \
    | tr -d '\r' \
    | tail -1
}

assert_under_download_limit() {
  local label="$1" url="$2" limit_mib="$3"
  local bytes limit_bytes
  bytes="$(content_length_bytes "$url")"
  [[ "$bytes" =~ ^[0-9]+$ ]] || fail "$label: missing Content-Length for $url"
  limit_bytes=$((limit_mib * 1024 * 1024))
  if ((bytes >= limit_bytes)); then
    fail "$label: Content-Length ${bytes} exceeds ${limit_mib}MiB bound for $url"
  fi
  printf 'PASS: %s Content-Length %s < %sMiB\n' "$label" "$bytes" "$limit_mib"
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

printf '== mise uses compressed linux-x64 tar.gz ==\n'
if rg -n 'mise-.*-linux-x64\.tar\.gz' "$root/scripts/development.sh" > /dev/null \
  && ! rg -n 'mise-.*-linux-x64"' "$root/scripts/development.sh" > /dev/null; then
  pass "development.sh pins mise-*-linux-x64.tar.gz"
else
  fail "development.sh must install the compressed mise linux-x64 tar.gz (not the bare binary)"
fi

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

# Linux CI always exercises the real pinned Mise artifact (credential-free HTTPS).
# Elsewhere keep opt-in via INSTALL_RELEASE_NETWORK=1.
run_network=0
if [[ "${INSTALL_RELEASE_NETWORK:-0}" == 1 ]] || [[ "$(uname -s)" == Linux ]]; then
  run_network=1
fi

printf '== pinned release sizes vs download limits ==\n'
if ((run_network)); then
  mise_version=v2026.11.15
  codex_version=0.174.0
  cursor_version=2026.12.04-3564be9
  go_version="$(rg -o --no-filename 'rc_go_version\s*=\s*"([^"]+)"' -r '$1' "$root/pade.tf")"

  assert_under_download_limit mise \
    "https://github.com/jdx/mise/releases/download/$mise_version/mise-$mise_version-linux-x64.tar.gz" \
    100
  assert_under_download_limit codex \
    "https://github.com/openai/codex/releases/download/rust-v$codex_version/codex-package-x86_64-unknown-linux-musl.tar.gz" \
    220
  assert_under_download_limit cursor \
    "https://downloads.cursor.com/lab/$cursor_version/linux/x64/agent-cli-package.tar.gz" \
    220
  assert_under_download_limit go \
    "https://go.dev/dl/go${go_version}.linux-amd64.tar.gz" \
    100
else
  printf 'NOTE: set INSTALL_RELEASE_NETWORK=1 (or run on Linux) to check pinned artifact sizes\n'
fi

printf '== pinned mise artifact ==\n'
if ((run_network)); then
  mise_version=v2026.11.15
  mise_sha=5f70c8b281b4b1d1a4e69c4e80ae9f41c3fe80c5adaf7078ea11411a43e2dd5d
  mise_dest="$tmpdir/mise-$mise_version"
  install_release "$mise_dest" bin/mise \
    "https://github.com/jdx/mise/releases/download/$mise_version/mise-$mise_version-linux-x64.tar.gz" \
    "$mise_sha" 1 100
  [[ -x "$mise_dest/bin/mise" ]] || fail "mise binary missing after tar.gz install"
  [[ "$(cat "$mise_dest/.artifact-sha256")" == "$mise_sha" ]] || fail "mise artifact digest marker mismatch"
  # The pinned artifact is linux-x64; execute it on Linux CI, otherwise only verify layout.
  if [[ "$(uname -s)" == Linux ]]; then
    "$mise_dest/bin/mise" --version > /dev/null
    pass "pinned mise tar.gz installs and runs"
  else
    file "$mise_dest/bin/mise" | rg -q 'ELF 64-bit' || fail "expected linux-x64 ELF mise binary"
    pass "pinned mise tar.gz installs with expected linux-x64 layout"
  fi
else
  printf 'NOTE: set INSTALL_RELEASE_NETWORK=1 (or run on Linux) to exercise the pinned mise download\n'
fi

printf '\ninstall_release smoke tests passed.\n'
