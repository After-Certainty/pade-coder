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
# POSIX sh only: Ubuntu CI uses dash for #!/bin/sh.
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
    if [ -z "$name" ]; then
      printf 'missing sync name\n' >&2
      exit 2
    fi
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
    sed \
      -e "s|\${rc_pade_version}|$version|g" \
      -e "s|\${rc_pade_sha256}|$sha|g" \
      "$root/scripts/rc-install.sh.tftpl"
  } > "$out"
  chmod +x "$out"
}

# Always point the installer at a local fixture so version/dir/url stay under test control.
pin_fixture_url() {
  local script="$1" url="$2"
  sed -i.bak "s|^RC_PADE_URL=.*|RC_PADE_URL=\"$url\"|" "$script"
}

# After install paths are fixed from v0.1.0, force a wrong expected version for the check only.
force_expected_version() {
  local script="$1" want="$2"
  # Insert immediately before the version capture so DIR/URL/BIN stay on the real pin.
  awk -v want="$want" '
    /^version_out=/ && !done {
      print "RC_PADE_VERSION=\"" want "\""
      done=1
    }
    { print }
  ' "$script" > "$script.forced"
  mv "$script.forced" "$script"
  chmod +x "$script"
}

assert_sync_sequence() {
  local log="$1"
  [[ "$(head -n1 "$log")" == "exp sync start after-certainty-rc-pade-install" ]] \
    || fail "expected sync start first, got: $(cat "$log")"
  [[ "$(tail -n1 "$log")" == "exp sync complete after-certainty-rc-pade-install" ]] \
    || fail "expected sync complete last, got: $(cat "$log")"
}

assert_no_sync_complete() {
  local log="$1"
  grep -q 'exp sync start after-certainty-rc-pade-install' "$log" \
    || fail "sync start missing, log=$(cat "$log")"
  if grep -q 'exp sync complete' "$log"; then
    fail "sync complete recorded unexpectedly, log=$(cat "$log")"
  fi
  [[ ! -f "$HOME/.coder-modules/after-certainty/rc-pade-install/logs/install.ok" ]] \
    || fail "install.ok present after failure"
}

rc_pade_version=v0.1.0
rc_pade_sha=ffe7d8ab8a7725855b13be656def5f013ff6c8ed93cc739ece98cfde9185598b
fixture_dir="$home_dir/fixture"
mkdir -p "$fixture_dir"
archive_path="$fixture_dir/rc-pade-$rc_pade_version-linux-amd64.tar.gz"

# Linux CI (or Linux + INSTALL_RELEASE_NETWORK) uses the real linux-amd64 archive.
# Other hosts keep a runnable stub so --version checks remain executable locally.
use_real_linux_artifact=0
if [[ "$(uname -s)" == Linux ]]; then
  use_real_linux_artifact=1
fi

if ((use_real_linux_artifact)) || [[ "${INSTALL_RELEASE_NETWORK:-0}" == 1 ]]; then
  curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location \
    --retry 2 --connect-timeout 10 --max-time 300 \
    -o "$archive_path" \
    "https://github.com/After-Certainty/rc-pade/releases/download/$rc_pade_version/rc-pade-$rc_pade_version-linux-amd64.tar.gz"
  got_sha="$(sha256sum "$archive_path" | awk '{print $1}')"
  [[ "$got_sha" == "$rc_pade_sha" ]] || fail "downloaded rc-pade digest mismatch"
  pass "published rc-pade v0.1.0 digest matches pin"
fi

if ((use_real_linux_artifact)); then
  :
else
  # Runnable stub for non-Linux hosts (cannot exec the linux-amd64 ELF).
  printf '#!/bin/sh\necho "rc-pade %s (test)"\n' "$rc_pade_version" > "$fixture_dir/rc-pade"
  chmod +x "$fixture_dir/rc-pade"
  tar -C "$fixture_dir" -czf "$archive_path" rc-pade
  rc_pade_sha="$(sha256sum "$archive_path" | awk '{print $1}')"
fi
artifact_url="file://$archive_path"

printf '== fresh missing binary installs before sync complete ==\n'
: > "$CODER_SYNC_LOG"
rm -rf "$HOME/.local" "$HOME/.coder-modules"
script="$home_dir/run-fresh.sh"
render_script "$rc_pade_version" "$rc_pade_sha" "$script"
pin_fixture_url "$script" "$artifact_url"
bash -euo pipefail "$script"
[[ -x "$HOME/.local/bin/rc-pade" ]] || fail "rc-pade not installed"
assert_sync_sequence "$CODER_SYNC_LOG"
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

printf '== version mismatch never completes sync ==\n'
: > "$CODER_SYNC_LOG"
rm -f "$HOME/.coder-modules/after-certainty/rc-pade-install/logs/install.ok"
bad_script="$home_dir/run-bad-version.sh"
# Keep real v0.1.0 install destination/url/digest; only the asserted version is wrong.
render_script "$rc_pade_version" "$rc_pade_sha" "$bad_script"
pin_fixture_url "$bad_script" "$artifact_url"
force_expected_version "$bad_script" "v9.9.9"
fail_log="$home_dir/bad-version.log"
if bash -euo pipefail "$bad_script" > "$fail_log" 2>&1; then
  fail "expected version mismatch to fail"
fi
grep -q 'STOP: rc-pade version mismatch want=v9.9.9' "$fail_log" \
  || fail "missing version-mismatch diagnostic, log=$(cat "$fail_log")"
assert_no_sync_complete "$CODER_SYNC_LOG"
pass "version mismatch diagnostic without sync complete"

printf '== nonzero --version exit never completes sync ==\n'
: > "$CODER_SYNC_LOG"
rm -rf "$HOME/.local/share/coder-development/releases/rc-pade-$rc_pade_version"
rm -f "$HOME/.local/bin/rc-pade" "$HOME/.coder-modules/after-certainty/rc-pade-install/logs/install.ok"
fail_bin_dir="$fixture_dir/fail-version"
mkdir -p "$fail_bin_dir"
printf '#!/bin/sh\nprintf "version probe failed\\n" >&2\nexit 3\n' > "$fail_bin_dir/rc-pade"
chmod +x "$fail_bin_dir/rc-pade"
fail_archive="$fixture_dir/rc-pade-fail-version.tar.gz"
tar -C "$fail_bin_dir" -czf "$fail_archive" rc-pade
fail_sha="$(sha256sum "$fail_archive" | awk '{print $1}')"
fail_script="$home_dir/run-fail-version.sh"
render_script "$rc_pade_version" "$fail_sha" "$fail_script"
pin_fixture_url "$fail_script" "file://$fail_archive"
fail_log="$home_dir/fail-version.log"
if bash -euo pipefail "$fail_script" > "$fail_log" 2>&1; then
  fail "expected nonzero --version to fail"
fi
grep -q 'exp sync start after-certainty-rc-pade-install' "$CODER_SYNC_LOG" \
  || fail "sync start missing on --version failure"
assert_no_sync_complete "$CODER_SYNC_LOG"
pass "nonzero --version exit never completes sync"

printf '== checksum failure never completes sync ==\n'
: > "$CODER_SYNC_LOG"
rm -rf "$HOME/.local/share/coder-development/releases/rc-pade-$rc_pade_version"
rm -f "$HOME/.local/bin/rc-pade" "$HOME/.coder-modules/after-certainty/rc-pade-install/logs/install.ok"
bad_sha_script="$home_dir/run-bad-sha.sh"
bad_sha='0000000000000000000000000000000000000000000000000000000000000000'
render_script "$rc_pade_version" "$bad_sha" "$bad_sha_script"
pin_fixture_url "$bad_sha_script" "$artifact_url"
if bash -euo pipefail "$bad_sha_script"; then
  fail "expected checksum mismatch to fail"
fi
assert_no_sync_complete "$CODER_SYNC_LOG"
pass "checksum mismatch never completes sync"

printf '\nrc_pade_install regressions passed.\n'
