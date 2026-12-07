#!/usr/bin/env bash
# Delete only experiment-owned acceptance resources.
set -euo pipefail

# shellcheck source=coder.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/coder.sh"

cleanup_owned() {
  local ws template
  ws="$(owned_get ACCEPTANCE_WORKSPACE)"
  template="$(owned_get ACCEPTANCE_TEMPLATE_NAME)"
  template="${template:-$ACCEPTANCE_TEMPLATE_NAME}"

  say "cleanup: starting owned-resource teardown"

  if [[ -n "$ws" ]]; then
    refuse_protected_workspace "$ws"
    if coder list 2>/dev/null | awk '{print $1}' | grep -qx "$ws" \
      || coder list 2>/dev/null | awk '{print $1}' | grep -qx "ksteffe/$ws" \
      || coder list --output json 2>/dev/null | grep -q "\"name\":\"${ws##*/}\""; then
      say "cleanup: deleting workspace $ws"
      coder delete "$ws" --yes || warn "workspace delete failed for $ws"
    else
      # Fallback: try delete anyway if list parsing misses.
      say "cleanup: attempting delete of $ws (list parse inconclusive)"
      coder delete "$ws" --yes 2>/dev/null || true
    fi
  else
    say "cleanup: no owned workspace registered"
  fi

  if [[ -n "$template" ]]; then
    refuse_protected_template "$template"
    if coder templates list 2>/dev/null | awk '{print $1}' | grep -qx "$template"; then
      say "cleanup: deleting template $template"
      coder templates delete "$template" --yes || warn "template delete failed for $template"
    else
      say "cleanup: template $template not listed (already gone?)"
    fi
  fi

  # Verify gcp-dev / gcp-development still present and untouched by us.
  if ! coder list 2>/dev/null | grep -q 'gcp-dev'; then
    warn "gcp-dev not visible after cleanup — investigate (harness must not delete it)"
  else
    say "cleanup: gcp-dev still present"
  fi
  if ! coder templates list 2>/dev/null | awk '{print $1}' | grep -qx "$PROTECTED_TEMPLATE_NAME"; then
    warn "gcp-development template missing after cleanup — investigate"
  else
    say "cleanup: gcp-development still present"
  fi

  # Confirm owned resources gone.
  if [[ -n "$ws" ]]; then
    if coder list 2>/dev/null | grep -E "(^|/)(${ws##*/})[[:space:]]" >/dev/null; then
      warn "owned workspace still listed after delete: $ws"
    else
      say "cleanup: owned workspace gone"
    fi
  fi
  if [[ -n "$template" ]]; then
    if coder templates list 2>/dev/null | awk '{print $1}' | grep -qx "$template"; then
      warn "owned template still listed after delete: $template"
    else
      say "cleanup: owned template gone"
    fi
  fi

  rm -rf "$STAGE_ROOT" "$TMP_ROOT"
  say "cleanup: finished"
}
