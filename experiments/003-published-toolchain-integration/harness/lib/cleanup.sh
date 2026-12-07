#!/usr/bin/env bash
# Delete only experiment-owned acceptance resources.
# Returns nonzero when deletion or absence verification cannot be confirmed.
# Retains OWNED_REGISTRY on failure so a safe retry is possible.
set -euo pipefail

# shellcheck source=coder.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/coder.sh"

# Global set by cleanup_owned for evidence.
CLEANUP_RESULT="not_run"
CLEANUP_DETAIL=""

cleanup_owned() {
  local ws template
  local rc=0
  local detail=()
  local list_out list_rc tlist_out tlist_rc

  ws="$(owned_get ACCEPTANCE_WORKSPACE)"
  template="$(owned_get ACCEPTANCE_TEMPLATE_NAME)"
  # Never fall back to a configured default name — only delete registered IDs.

  say "cleanup: starting owned-resource teardown"
  CLEANUP_RESULT="running"

  if [[ -z "$ws" && -z "$template" ]]; then
    say "cleanup: no owned workspace or template registered"
    CLEANUP_RESULT="ok_noop"
    CLEANUP_DETAIL="no owned resources registered"
    rm -rf "$STAGE_ROOT" "$TMP_ROOT"
    return 0
  fi

  if [[ -n "$ws" ]]; then
    refuse_protected_workspace "$ws"
    require_owned_workspace "$ws"
    list_rc=0
    list_out="$(coder_cmd list 2>&1)" || list_rc=$?
    if [[ "$list_rc" -ne 0 ]]; then
      detail+=("workspace_list_failed:$list_rc")
      warn "cleanup: coder list failed; cannot verify/delete workspace safely"
      rc=1
    else
      if printf '%s\n' "$list_out" | awk 'NR>1 {print $1}' | grep -Eq "(^|/)${ws##*/}$"; then
        say "cleanup: deleting workspace $ws"
        if ! coder_cmd delete "$ws" --yes; then
          detail+=("workspace_delete_failed")
          warn "cleanup: workspace delete failed for $ws"
          rc=1
        else
          list_rc=0
          list_out="$(coder_cmd list 2>&1)" || list_rc=$?
          if [[ "$list_rc" -ne 0 ]]; then
            detail+=("workspace_relist_failed")
            rc=1
          elif printf '%s\n' "$list_out" | awk 'NR>1 {print $1}' | grep -Eq "(^|/)${ws##*/}$"; then
            detail+=("workspace_still_listed")
            warn "cleanup: owned workspace still listed after delete: $ws"
            rc=1
          else
            say "cleanup: owned workspace gone"
            detail+=("workspace_deleted")
          fi
        fi
      else
        say "cleanup: owned workspace already absent: $ws"
        detail+=("workspace_already_absent")
      fi
    fi
  fi

  if [[ -n "$template" ]]; then
    refuse_protected_template "$template"
    require_owned_template "$template"
    tlist_rc=0
    tlist_out="$(coder_cmd templates list 2>&1)" || tlist_rc=$?
    if [[ "$tlist_rc" -ne 0 ]]; then
      detail+=("template_list_failed:$tlist_rc")
      warn "cleanup: coder templates list failed; cannot verify/delete template safely"
      rc=1
    else
      if printf '%s\n' "$tlist_out" | awk 'NR>1 {print $1}' | grep -qx "$template"; then
        say "cleanup: deleting template $template"
        if ! coder_cmd templates delete "$template" --yes; then
          detail+=("template_delete_failed")
          warn "cleanup: template delete failed for $template"
          rc=1
        else
          tlist_rc=0
          tlist_out="$(coder_cmd templates list 2>&1)" || tlist_rc=$?
          if [[ "$tlist_rc" -ne 0 ]]; then
            detail+=("template_relist_failed")
            rc=1
          elif printf '%s\n' "$tlist_out" | awk 'NR>1 {print $1}' | grep -qx "$template"; then
            detail+=("template_still_listed")
            warn "cleanup: owned template still listed after delete: $template"
            rc=1
          else
            say "cleanup: owned template gone"
            detail+=("template_deleted")
          fi
        fi
      else
        say "cleanup: owned template already absent: $template"
        detail+=("template_already_absent")
      fi
    fi
  fi

  # Verify protected resources still present (best-effort; failure is warning + rc).
  list_rc=0
  list_out="$(coder_cmd list 2>&1)" || list_rc=$?
  if [[ "$list_rc" -ne 0 ]] || ! printf '%s\n' "$list_out" | grep -q 'gcp-dev'; then
    warn "gcp-dev not visible after cleanup — investigate (harness must not delete it)"
    detail+=("gcp-dev_missing")
    rc=1
  else
    say "cleanup: gcp-dev still present"
  fi
  tlist_rc=0
  tlist_out="$(coder_cmd templates list 2>&1)" || tlist_rc=$?
  if [[ "$tlist_rc" -ne 0 ]] || ! printf '%s\n' "$tlist_out" | awk 'NR>1 {print $1}' | grep -qx "$PROTECTED_TEMPLATE_NAME"; then
    warn "gcp-development template missing after cleanup — investigate"
    detail+=("gcp-development_missing")
    rc=1
  else
    say "cleanup: gcp-development still present"
  fi

  CLEANUP_DETAIL="$(IFS=,; echo "${detail[*]}")"
  if [[ "$rc" -eq 0 ]]; then
    CLEANUP_RESULT="ok"
    # Safe to clear staging dirs and ownership registry only on verified success.
    rm -rf "$STAGE_ROOT" "$TMP_ROOT"
    rm -f "$OWNED_REGISTRY"
    say "cleanup: finished (verified)"
    return 0
  fi

  CLEANUP_RESULT="unverified_or_failed"
  # Retain OWNED_REGISTRY for safe retry.
  warn "cleanup: unfinished; ownership manifest retained at $OWNED_REGISTRY"
  say "cleanup: finished with failures ($CLEANUP_DETAIL)"
  return 1
}
