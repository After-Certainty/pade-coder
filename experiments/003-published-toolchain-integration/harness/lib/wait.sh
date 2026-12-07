#!/usr/bin/env bash
# Wait helpers for agent readiness and sync outcomes.
set -euo pipefail

# shellcheck source=coder.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/coder.sh"

wait_agent_reachable() {
  local ws="$1"
  local timeout_s="${2:-1800}"
  local start now attempt=0 err=""
  start="$(date +%s)"
  require_owned_workspace "$ws"
  say "waiting for agent SSH on $ws (timeout ${timeout_s}s)"
  while true; do
    attempt=$((attempt + 1))
    # Bound each attempt: coder ssh can block a long time while the agent connects.
    # --wait no: do not wait for startup scripts (start_blocks_login=false).
    if err="$(timeout 45 coder_cmd ssh --wait no "$ws" -- printf 'AGENT_OK\n' 2>&1)"; then
      if printf '%s\n' "$err" | grep -q AGENT_OK; then
        say "agent reachable (attempt $attempt)"
        return 0
      fi
    fi
    now="$(date +%s)"
    if (( now - start >= timeout_s )); then
      warn "last ssh error: $(printf '%s' "$err" | tr '\n' ' ' | cut -c1-300)"
      coder_cmd list 2>/dev/null || true
      die "agent SSH not reachable within ${timeout_s}s for $ws"
    fi
    if (( attempt % 6 == 0 )); then
      say "still waiting for agent SSH (attempt=$attempt elapsed=$((now - start))s)"
      warn "recent ssh error: $(printf '%s' "$err" | tr '\n' ' ' | cut -c1-200)"
      coder_cmd list 2>/dev/null || true
    fi
    sleep 10
  done
}

wait_dev_tools() {
  local ws="$1"
  local timeout_s="${2:-1800}"
  local start now
  start="$(date +%s)"
  require_owned_workspace "$ws"
  say "waiting for pinned tooling (pade/rc/rc-pade/node) on $ws"
  while true; do
    # Development install (rc-cli) and Mise can lag verify+bind; wait for the
    # full Gate 1 pin set before probes.
    if timeout 60 coder_cmd ssh --wait no "$ws" -- bash -login -c '
      export PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:$PATH"
      command -v pade >/dev/null || exit 1
      command -v rc >/dev/null || exit 1
      command -v rc-pade >/dev/null || exit 1
      command -v go >/dev/null || exit 1
      command -v node >/dev/null || exit 1
      command -v python >/dev/null || exit 1
      pade --version 2>/dev/null | grep -q "v0.4.2" || exit 1
      rc --version 2>/dev/null | grep -q "v0.6.3" || exit 1
      rc-pade --version 2>/dev/null | grep -q "v0.1.0" || exit 1
      echo DEV_TOOLS_OK
    ' 2>/dev/null | grep -q DEV_TOOLS_OK; then
      say "dev tools ready"
      return 0
    fi
    now="$(date +%s)"
    if (( now - start >= timeout_s )); then
      die "pinned tooling not ready within ${timeout_s}s for $ws"
    fi
    sleep 15
  done
}

wait_verify_bind_success() {
  local ws="$1"
  local timeout_s="${2:-1800}"
  local start now
  start="$(date +%s)"
  require_owned_workspace "$ws"
  say "waiting for verify+bind success on $ws"
  while true; do
    if ssh_remote "$ws" '
      set -e
      test -f "$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs/verify.ok"
      test -f "$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs/handoff.ok"
      test -f "$HOME/.config/pade/rc-downstream/verified-profile.yaml"
      test -f "$HOME/.config/pade/rc-downstream/development-session.yaml"
      bindings="${PADE_BINDINGS:-$HOME/.config/pade/coder-bindings.yaml}"
      test -f "$bindings"
      grep -q "github.repo.read" "$bindings"
      echo READY
    ' 2>/dev/null | grep -q READY; then
      say "verify+bind ready"
      return 0
    fi
    now="$(date +%s)"
    if (( now - start >= timeout_s )); then
      die "verify+bind success not observed within ${timeout_s}s for $ws"
    fi
    sleep 15
  done
}

wait_verify_failure() {
  local ws="$1"
  local timeout_s="${2:-1800}"
  local start now
  start="$(date +%s)"
  require_owned_workspace "$ws"
  say "waiting for verify failure markers on $ws"
  while true; do
    if ssh_remote "$ws" '
      set -e
      log="$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs/run.log"
      test -f "$log"
      grep -Eq "untrusted_handoff|sync_complete_skipped_after_failure|verification_failed" "$log"
      test ! -e "$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs/verify.ok"
      test ! -e "$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs/handoff.ok"
      echo FAIL_READY
    ' 2>/dev/null | grep -q FAIL_READY; then
      say "verify failure markers present"
      return 0
    fi
    now="$(date +%s)"
    if (( now - start >= timeout_s )); then
      die "verify failure markers not observed within ${timeout_s}s for $ws"
    fi
    sleep 15
  done
}

wait_bind_failure_after_verify() {
  local ws="$1"
  local timeout_s="${2:-1800}"
  local start now
  start="$(date +%s)"
  require_owned_workspace "$ws"
  say "waiting for verify-ok + bind-fail on $ws"
  while true; do
    if ssh_remote "$ws" '
      set -e
      test -f "$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs/verify.ok"
      test -f "$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs/handoff.ok"
      test -f "$HOME/.config/pade/rc-downstream/verified-profile.yaml"
      # Bind must have started (script log exists) and left empty bindings.
      bindings="${PADE_BINDINGS:-$HOME/.config/pade/coder-bindings.yaml}"
      test -f "$bindings"
      grep -q "capabilities: {}" "$bindings" || ! grep -q "github.repo" "$bindings"
      # Session should be absent when allowlist/projection fails before write.
      test ! -e "$HOME/.config/pade/rc-downstream/development-session.yaml"
      # Script log for bind unit should exist and not end in Success alone without error.
      found=0
      for f in /tmp/coder-script-*.log; do
        [ -f "$f" ] || continue
        if grep -q "after-certainty-rc-pade-bindings" "$f" \
          && grep -Eq "rc-pade: (unsupported Runtime Conditions demand|projected capability .* is not approved by the operator allowlist)" "$f"; then
          found=1
          break
        fi
      done
      test "$found" -eq 1
      echo BIND_FAIL_READY
    ' 2>/dev/null | grep -q BIND_FAIL_READY; then
      say "bind failure after verify ready"
      return 0
    fi
    now="$(date +%s)"
    if (( now - start >= timeout_s )); then
      die "bind failure after verify not observed within ${timeout_s}s for $ws"
    fi
    sleep 15
  done
}
