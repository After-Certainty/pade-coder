#!/usr/bin/env bash
# Assertion helpers used by probes and run.sh.
set -euo pipefail

# shellcheck source=coder.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/coder.sh"

assert_eq() {
  local label="$1" want="$2" got="$3"
  [[ "$got" == "$want" ]] || die "$label: want='$want' got='$got'"
}

assert_contains() {
  local label="$1" haystack="$2" needle="$3"
  [[ "$haystack" == *"$needle"* ]] || die "$label: missing '$needle' in: $haystack"
}

assert_file_absent_remote() {
  local ws="$1"
  local rel="${2:-.config/pade/rc-downstream/development-session.yaml}"
  require_owned_workspace "$ws"
  # Do not trust coder_cmd ssh exit status when a startup script failed (bind
  # fail-closed leaves the workspace "incomplete" and ssh may exit non-zero).
  # Assert via an explicit stdout marker instead.
  local out
  out="$(timeout 60 coder_cmd ssh --wait no "$ws" -- bash -login -c \
    "if [ -e \"\$HOME/${rel}\" ]; then echo FILE_PRESENT; else echo FILE_ABSENT; fi" 2>/dev/null || true)"
  printf '%s\n' "$out" | grep -q FILE_ABSENT \
    || die "expected absent on $ws: \$HOME/${rel} (out=$(printf '%s' "$out" | tr '\n' ' ' | cut -c1-200))"
}

assert_empty_bindings_remote() {
  local ws="$1"
  local out
  # Validate the actual empty capability map (capabilities: {}), not merely
  # absence of two hard-coded capability names.
  out="$(ssh_remote "$ws" '
    bindings="${PADE_BINDINGS:-$HOME/.config/pade/coder-bindings.yaml}"
    if [ ! -f "$bindings" ]; then echo MISSING_BINDINGS; exit 0; fi
    if grep -Eq "capabilities:[[:space:]]*\{\}" "$bindings"; then
      echo EMPTY_OK
      exit 0
    fi
    # Multi-line empty map: capabilities:\n{}
    if awk "
      /^capabilities:[[:space:]]*$/ { getline n; if (n ~ /^[[:space:]]*\{\}[[:space:]]*$/) exit 0; exit 1 }
      END { exit 1 }
    " "$bindings"; then
      echo EMPTY_OK
      exit 0
    fi
    echo NON_EMPTY
  ' 2>/dev/null || true)"
  printf '%s\n' "$out" | grep -q EMPTY_OK || die "bindings not empty on $ws (out=$(printf '%s' "$out" | tr '\n' ' ' | cut -c1-200))"
}

assert_bound_read_write_remote() {
  local ws="$1"
  ssh_remote "$ws" '
    bindings="${PADE_BINDINGS:-$HOME/.config/pade/coder-bindings.yaml}"
    test -f "$bindings"
    grep -q "github.repo.read" "$bindings"
    grep -q "github.repo.write" "$bindings"
    echo BOUND_OK
  ' | grep -q BOUND_OK || die "expected read+write bindings on $ws"
}

capture_bind_script_log() {
  local ws="$1"
  ssh_remote "$ws" '
    for f in /tmp/coder-script-*.log; do
      [ -f "$f" ] || continue
      if grep -q "after-certainty-rc-pade-bindings" "$f"; then
        # Prefer the newest matching log that mentions rc-pade errors or Success.
        echo "=== $f ==="
        cat "$f"
        echo
      fi
    done
  '
}

assert_bind_stderr_class() {
  local ws="$1"
  local class="$2" # allowlist | unsupported
  local logs
  logs="$(capture_bind_script_log "$ws")"
  case "$class" in
    allowlist)
      printf '%s\n' "$logs" | grep -Eq 'rc-pade: projected capability .* is not approved by the operator allowlist' \
        || die "allowlist rejection stderr not found in bind script logs"
      printf '%s\n' "$logs" | grep -Eq 'unsupported Runtime Conditions demand' \
        && die "unexpected unsupported-demand message during allowlist gate"
      ;;
    unsupported)
      printf '%s\n' "$logs" | grep -Eq 'rc-pade: unsupported Runtime Conditions demand' \
        || die "unsupported-demand stderr not found in bind script logs"
      printf '%s\n' "$logs" | grep -Eq 'is not approved by the operator allowlist' \
        && die "unexpected allowlist message during unsupported-demand gate"
      ;;
    *)
      die "unknown bind failure class: $class"
      ;;
  esac
  say "bind failure class matched: $class"
}
