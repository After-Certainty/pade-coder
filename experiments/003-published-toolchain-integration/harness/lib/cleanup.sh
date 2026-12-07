#!/usr/bin/env bash
# Delete only experiment-owned acceptance resources (by registered server ID).
# Returns nonzero when deletion or absence verification cannot be confirmed.
# Retains OWNED_REGISTRY on failure so a safe retry is possible.
set -euo pipefail

# shellcheck source=coder.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/coder.sh"

# Global set by cleanup_owned for evidence.
CLEANUP_RESULT="not_run"
CLEANUP_DETAIL=""

cleanup_owned() {
  local ws template ws_id tpl_id
  local rc=0
  local detail=()
  local list_out list_rc tlist_out tlist_rc live_id

  ws="$(owned_get ACCEPTANCE_WORKSPACE)"
  template="$(owned_get ACCEPTANCE_TEMPLATE_NAME)"
  ws_id="$(owned_get ACCEPTANCE_WORKSPACE_ID)"
  tpl_id="$(owned_get ACCEPTANCE_TEMPLATE_ID)"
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
    if [[ -z "$ws_id" ]]; then
      detail+=("workspace_id_missing")
      warn "cleanup: no workspace server ID recorded; refusing delete-by-name"
      rc=1
    else
      list_rc=0
      list_out="$(coder_cmd list 2>&1)" || list_rc=$?
      if [[ "$list_rc" -ne 0 ]]; then
        detail+=("workspace_list_failed:$list_rc")
        warn "cleanup: coder list failed; cannot verify/delete workspace safely"
        rc=1
      else
        live_id="$(workspace_id_by_name "$ws" 2>/dev/null || true)"
        if [[ -z "$live_id" ]]; then
          say "cleanup: owned workspace already absent: $ws ($ws_id)"
          detail+=("workspace_already_absent")
        elif [[ "$live_id" != "$ws_id" ]]; then
          detail+=("workspace_id_mismatch:$live_id")
          warn "cleanup: live ID $live_id != registered $ws_id; refusing delete"
          rc=1
        else
          # Confirm owner if recorded.
          if [[ -n "$(owned_get OWNER_USER_ID)" ]]; then
            local live_owner
            live_owner="$(workspace_owner_id_by_name "$ws" 2>/dev/null || true)"
            if [[ -n "$live_owner" && "$live_owner" != "$(owned_get OWNER_USER_ID)" ]]; then
              detail+=("workspace_owner_mismatch")
              warn "cleanup: owner mismatch; refusing delete"
              rc=1
            fi
          fi
          if [[ "$rc" -eq 0 ]]; then
            say "cleanup: deleting workspace $ws id=$ws_id"
            if ! coder_cmd delete "$ws" --yes; then
              detail+=("workspace_delete_failed")
              warn "cleanup: workspace delete failed for $ws"
              rc=1
            else
              live_id="$(workspace_id_by_name "$ws" 2>/dev/null || true)"
              if [[ -n "$live_id" ]]; then
                detail+=("workspace_still_listed")
                warn "cleanup: owned workspace still listed after delete: $ws"
                rc=1
              else
                say "cleanup: owned workspace gone"
                detail+=("workspace_deleted:$ws_id")
              fi
            fi
          fi
        fi
      fi
    fi
  fi

  if [[ -n "$template" ]]; then
    refuse_protected_template "$template"
    if [[ -z "$tpl_id" ]]; then
      detail+=("template_id_missing")
      warn "cleanup: no template server ID recorded; refusing delete-by-name"
      rc=1
    else
      tlist_rc=0
      tlist_out="$(coder_cmd templates list 2>&1)" || tlist_rc=$?
      if [[ "$tlist_rc" -ne 0 ]]; then
        detail+=("template_list_failed:$tlist_rc")
        warn "cleanup: coder templates list failed; cannot verify/delete template safely"
        rc=1
      else
        live_id="$(template_id_by_name "$template" 2>/dev/null || true)"
        if [[ -z "$live_id" ]]; then
          say "cleanup: owned template already absent: $template ($tpl_id)"
          detail+=("template_already_absent")
        elif [[ "$live_id" != "$tpl_id" ]]; then
          detail+=("template_id_mismatch:$live_id")
          warn "cleanup: live template ID $live_id != registered $tpl_id; refusing delete"
          rc=1
        else
          say "cleanup: deleting template $template id=$tpl_id"
          if ! coder_cmd templates delete "$template" --yes; then
            detail+=("template_delete_failed")
            warn "cleanup: template delete failed for $template"
            rc=1
          else
            live_id="$(template_id_by_name "$template" 2>/dev/null || true)"
            if [[ -n "$live_id" ]]; then
              detail+=("template_still_listed")
              warn "cleanup: owned template still listed after delete: $template"
              rc=1
            else
              say "cleanup: owned template gone"
              detail+=("template_deleted:$tpl_id")
            fi
          fi
        fi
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
    # Safe to clear staging/tmp only on verified success. Retain RUN_DIR/manifest
    # archive by moving registry aside only after success — delete registry file.
    rm -rf "$STAGE_ROOT" "$TMP_ROOT"
    rm -f "$OWNED_REGISTRY"
    say "cleanup: finished (verified)"
    return 0
  fi

  CLEANUP_RESULT="unverified_or_failed"
  # Retain OWNED_REGISTRY for safe retry (per-run path; not truncated by peers).
  warn "cleanup: unfinished; ownership manifest retained at $OWNED_REGISTRY"
  say "cleanup: finished with failures ($CLEANUP_DETAIL)"
  return 1
}
