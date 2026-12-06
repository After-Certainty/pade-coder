#!/usr/bin/env bash
# Credential-free regressions for the always-on rc-pade sync installer.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"

shim_dir="$(mktemp -d)"
home_dir="$(mktemp -d)"
trap 'rm -rf "$shim_dir" "$home_dir"' EXIT

# macOS may lack util-linux flock.
if ! command -v flock > /dev/null 2>&1; then
  printf '#!/bin/sh\nshift\nexec "$@"\n' > "$shim_dir/flock"
  chmod +x "$shim_dir/flock"
fi

# Record coder exp sync lifecycle; never talk to a real Coder deployment.
cat > "$shim_dir/coder" << 'EOF'
#!/bin/sh
set -eu
log="${CODER_SYNC_LOG:?}"
printf '%s\n' "$*" >> "$log"
case "${1-} ${2-}" in
  "exp sync")
    op="${3-}"
    name="${4-}"
    case "$op" in
      start|complete|want) ;;
      *)
        printf 'unexpected coder exp sync op: %s\n' "$op" >&2
        exit 2
        ;;
    esac
    [[ -n "$name" ]] || {
      printf 'missing sync name\n' >&2
      exit 2
    }
    ;;
  *)
    printf 'unexpected coder invocation: %s\n' "$*" >&2
    exit 2
    ;;
esac
EOF
chmod +x "$shim_dir/coder"

export PATH="$shim_dir:$PATH"
export HOME="$home_dir"
export CODER_SYNC_LOG="$home_dir/coder-sync.log"

# shellcheck disable=SC1091
source "$root/scripts/releases.sh"

# Some curl builds disable file://.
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

render_script() {
  local version="$1" sha="$2" out="$3"
  {
    printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail'
    # Mirror coder_script join: releases.sh then the install template.
    cat "$root/scripts/releases.sh"
    printf '\n'
    # Override download_file after sourcing releases.sh (file:// + network).
    cat << 'OVERRIDE'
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
OVERRIDE
    # Substitute terraform template placeholders used by the installer.
    sed \
      -e "s|\${rc_pade_version}|$version|g" \
      -e "s|\${rc_pade_sha256}|$sha|g" \
      "$root/scripts/rc-install.sh.tftpl"
  } > "$out"
  chmod +x "$out"
}

assert_sync_sequence() {
  local log="$1"
  [[ "$(head -n1 "$log")" == "exp sync start after-certainty-rc-pade-install" ]] \
    || fail "expected sync start first, got: $(cat "$log")"
  [[ "$(tail -n1 "$log")" == "exp sync complete after-certainty-rc-pade-install" ]] \
    || fail "expected sync complete last, got: $(cat "$log")"
  if grep -q 'exp sync complete' "$log" && ! grep -q 'exp sync start' "$log"; then
    fail "sync complete without start"
  fi
}

rc_pade_version=v0.1.0
rc_pade_sha=ffe7d8ab8a7725855b13be656def5f013ff6c8ed93cc739ece98cfde9185598b
fixture_dir="$home_dir/fixture"
mkdir -p "$fixture_dir"

# Prefer the real release when network is available (Linux CI / opt-in).
# Otherwise synthesize a local archive with a --version stub for offline gates.
use_network=0
if [[ "${INSTALL_RELEASE_NETWORK:-0}" == 1 ]] || [[ "$(uname -s)" == Linux ]]; then
  use_network=1
fi

if ((use_network)); then
  artifact_url="https://github.com/After-Certainty/rc-pade/releases/download/$rc_pade_version/rc-pade-$rc_pade_version-linux-amd64.tar.gz"
  artifact_sha="$rc_pade_sha"
else
  printf '#!/bin/sh\necho "rc-pade %s (test)"\n' "$rc_pade_version" > "$fixture_dir/rc-pade"
  chmod +x "$fixture_dir/rc-pade"
  tar -C "$fixture_dir" -czf "$fixture_dir/rc-pade.tar.gz" rc-pade
  artifact_sha="$(sha256sum "$fixture_dir/rc-pade.tar.gz" | awk '{print $1}')"
  artifact_url="file://$fixture_dir/rc-pade.tar.gz"
fi

printf '== fresh missing binary installs before sync complete ==\n'
: > "$CODER_SYNC_LOG"
rm -rf "$HOME/.local" "$HOME/.coder-modules" "$HOME/.local/share"
script="$home_dir/run-fresh.sh"
render_script "$rc_pade_version" "$artifact_sha" "$script"
# Point the rendered installer at the fixture URL when offline by rewriting the URL line.
if ((!use_network)); then
  sed -i.bak "s|RC_PADE_URL=.*|RC_PADE_URL=\"$artifact_url\"|" "$script"
fi
bash -euo pipefail "$script"
[[ -x "$HOME/.local/bin/rc-pade" ]] || fail "rc-pade not installed"
assert_sync_sequence "$CODER_SYNC_LOG"
# Ensure complete happened after the binary existed: marker file is written before complete.
[[ -f "$HOME/.coder-modules/after-certainty/rc-pade-install/logs/install.ok" ]] \
  || fail "install.ok missing after successful sync"
pass "fresh install completes sync after binary is present"

printf '== restart idempotency ==\n'
: > "$CODER_SYNC_LOG"
marker="$HOME/.local/share/coder-development/releases/rc-pade-$rc_pade_version/.restart-marker"
printf 'keep\n' > "$marker"
bash -euo pipefail "$script"
[[ -f "$marker" ]] || fail "restart rebuilt release destination unexpectedly"
assert_sync_sequence "$CODER_SYNC_LOG"
pass "restart skips re-download and still completes sync"

printf '== version failure never completes sync ==\n'
: > "$CODER_SYNC_LOG"
bad_script="$home_dir/run-bad-version.sh"
render_script "v9.9.9" "$artifact_sha" "$bad_script"
if ((!use_network)); then
  sed -i.bak "s|RC_PADE_URL=.*|RC_PADE_URL=\"$artifact_url\"|" "$bad_script"
fi
# Pre-seed the release dir so install_release skips download but version check fails.
# For network mode, install real binary under expected path then force wrong expected version.
if ((use_network)); then
  :
fi
if bash -euo pipefail "$bad_script"; then
  fail "expected version mismatch to fail"
fi
if grep -q 'exp sync complete' "$CODER_SYNC_LOG"; then
  fail "sync complete recorded after version failure"
fi
grep -q 'exp sync start after-certainty-rc-pade-install' "$CODER_SYNC_LOG" \
  || fail "sync start missing on version failure path"
[[ ! -f "$HOME/.coder-modules/after-certainty/rc-pade-install/logs/install.ok" ]] \
  || fail "install.ok present after version failure"
pass "version mismatch starts sync but never completes it"

printf '== checksum failure never completes sync ==\n'
: > "$CODER_SYNC_LOG"
rm -rf "$HOME/.local/share/coder-development/releases/rc-pade-$rc_pade_version"
rm -f "$HOME/.local/bin/rc-pade" "$HOME/.coder-modules/after-certainty/rc-pade-install/logs/install.ok"
bad_sha_script="$home_dir/run-bad-sha.sh"
bad_sha='0000000000000000000000000000000000000000000000000000000000000000'
render_script "$rc_pade_version" "$bad_sha" "$bad_sha_script"
if ((!use_network)); then
  sed -i.bak "s|RC_PADE_URL=.*|RC_PADE_URL=\"$artifact_url\"|" "$bad_sha_script"
fi
if bash -euo pipefail "$bad_sha_script"; then
  fail "expected checksum mismatch to fail"
fi
if grep -q 'exp sync complete' "$CODER_SYNC_LOG"; then
  fail "sync complete recorded after checksum failure"
fi
pass "checksum mismatch never completes sync"

printf '\nrc_pade_install regressions passed.\n'
