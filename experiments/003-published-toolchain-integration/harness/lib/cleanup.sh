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

  # Only operate when this process acquired its own run isolation.
  if [[ "${OWNED_ACQUIRED:-0}" != "1" ]]; then
    say "cleanup: skipped (run isolation not acquired by this process)"
    CLEANUP_RESULT="ok_noop"
    CLEANUP_DETAIL="owned_not_acquired"
    return 0
  fi

  ws="$(owned_get ACCEPTANCE_WORKSPACE)"
  template="$(owned_get ACCEPTANCE_TEMPLATE_NAME)"
  ws_id="$(owned_get ACCEPTANCE_WORKSPACE_ID)"
  tpl_id="$(owned_get ACCEPTANCE_TEMPLATE_ID)"
  # Never fall back to a configured default name — only delete registered IDs.

  say "cleanup: starting owned-resource teardown"
  CLEANUP_RESULT="running"

  # Ambiguous create/push evidence means operator reconciliation is required —
  # even when deletable names were cleared to avoid adopting foreign IDs.
  if [[ "$(owned_get WORKSPACE_CREATE_AMBIGUOUS)" == "1" ]]; then
    detail+=("workspace_create_ambiguous")
    warn "cleanup: WORKSPACE_CREATE_AMBIGUOUS set; refusing delete — operator reconciliation required"
    rc=1
  fi
  if [[ "$(owned_get TEMPLATE_PUSH_AMBIGUOUS)" == "1" ]]; then
    detail+=("template_push_ambiguous")
    warn "cleanup: TEMPLATE_PUSH_AMBIGUOUS set; refusing delete — operator reconciliation required"
    rc=1
  fi
  if [[ "$rc" -ne 0 ]]; then
    CLEANUP_DETAIL="$(IFS=,; echo "${detail[*]}")"
    CLEANUP_RESULT="unverified_or_failed"
    warn "cleanup: unfinished; ownership manifest retained at $OWNED_REGISTRY"
    say "cleanup: finished with failures ($CLEANUP_DETAIL)"
    return 1
  fi

  if [[ -z "$ws" && -z "$template" ]]; then
    say "cleanup: no owned workspace or template registered"
    CLEANUP_RESULT="ok_noop"
    CLEANUP_DETAIL="no owned resources registered"
    rm -rf "$STAGE_ROOT" "$TMP_ROOT"
    return 0
  fi

  # Refuse cleanup against a different deployment than the one that recorded ownership.
  if ! verify_recorded_deployment; then
    detail+=("deployment_mismatch")
    rc=1
    CLEANUP_DETAIL="$(IFS=,; echo "${detail[*]}")"
    CLEANUP_RESULT="unverified_or_failed"
    warn "cleanup: unfinished; ownership manifest retained at $OWNED_REGISTRY"
    return 1
  fi

  if [[ -n "$ws" && "$rc" -eq 0 ]]; then
    refuse_protected_workspace "$ws"
    if [[ -z "$ws_id" ]]; then
      detail+=("workspace_id_missing")
      warn "cleanup: no workspace server ID recorded; refusing delete-by-name"
      rc=1
    else
      lookup_workspace_by_name "$ws"
      case "$LOOKUP_STATUS" in
        error)
          detail+=("workspace_lookup_error:${LOOKUP_ERROR}")
          warn "cleanup: workspace JSON lookup failed ($LOOKUP_ERROR); retaining manifest (no further deletes)"
          rc=1
          # Fail closed: do not attempt template delete while workspace state is unknown.
          CLEANUP_DETAIL="$(IFS=,; echo "${detail[*]}")"
          CLEANUP_RESULT="unverified_or_failed"
          warn "cleanup: unfinished; ownership manifest retained at $OWNED_REGISTRY"
          say "cleanup: finished with failures ($CLEANUP_DETAIL)"
          return 1
          ;;
        absent)
          say "cleanup: owned workspace already absent: $ws ($ws_id)"
          detail+=("workspace_already_absent")
          ;;
        found)
          if [[ "$LOOKUP_ID" != "$ws_id" ]]; then
            detail+=("workspace_id_mismatch:$LOOKUP_ID")
            warn "cleanup: live ID $LOOKUP_ID != registered $ws_id; refusing delete"
            rc=1
          elif [[ -n "$(owned_get OWNER_USER_ID)" && -n "$LOOKUP_OWNER_ID" \
              && "$LOOKUP_OWNER_ID" != "$(owned_get OWNER_USER_ID)" ]]; then
            detail+=("workspace_owner_mismatch")
            warn "cleanup: owner mismatch; refusing delete"
            rc=1
          else
            say "cleanup: deleting workspace $ws id=$ws_id"
            if ! coder_cmd delete "$ws" --yes; then
              detail+=("workspace_delete_failed")
              warn "cleanup: workspace delete failed for $ws"
              rc=1
            else
              lookup_workspace_by_name "$ws"
              case "$LOOKUP_STATUS" in
                error)
                  detail+=("workspace_postdelete_lookup_error:${LOOKUP_ERROR}")
                  warn "cleanup: post-delete lookup failed; cannot confirm absence"
                  rc=1
                  ;;
                found)
                  detail+=("workspace_still_listed")
                  warn "cleanup: owned workspace still listed after delete: $ws"
                  rc=1
                  ;;
                absent)
                  say "cleanup: owned workspace gone"
                  detail+=("workspace_deleted:$ws_id")
                  ;;
                *)
                  detail+=("workspace_postdelete_unknown")
                  rc=1
                  ;;
              esac
            fi
          fi
          ;;
        *)
          detail+=("workspace_lookup_unknown")
          rc=1
          ;;
      esac
    fi
  fi

  if [[ -n "$template" ]]; then
    refuse_protected_template "$template"
    if [[ -z "$tpl_id" ]]; then
      detail+=("template_id_missing")
      warn "cleanup: no template server ID recorded; refusing delete-by-name"
      rc=1
    else
      lookup_template_by_name "$template"
      case "$LOOKUP_STATUS" in
        error)
          detail+=("template_lookup_error:${LOOKUP_ERROR}")
          warn "cleanup: template JSON lookup failed ($LOOKUP_ERROR); retaining manifest"
          rc=1
          ;;
        absent)
          say "cleanup: owned template already absent: $template ($tpl_id)"
          detail+=("template_already_absent")
          ;;
        found)
          if [[ "$LOOKUP_ID" != "$tpl_id" ]]; then
            detail+=("template_id_mismatch:$LOOKUP_ID")
            warn "cleanup: live template ID $LOOKUP_ID != registered $tpl_id; refusing delete"
            rc=1
          else
            say "cleanup: deleting template $template id=$tpl_id"
            if ! coder_cmd templates delete "$template" --yes; then
              detail+=("template_delete_failed")
              warn "cleanup: template delete failed for $template"
              rc=1
            else
              lookup_template_by_name "$template"
              case "$LOOKUP_STATUS" in
                error)
                  detail+=("template_postdelete_lookup_error:${LOOKUP_ERROR}")
                  warn "cleanup: post-delete template lookup failed; cannot confirm absence"
                  rc=1
                  ;;
                found)
                  detail+=("template_still_listed")
                  warn "cleanup: owned template still listed after delete: $template"
                  rc=1
                  ;;
                absent)
                  say "cleanup: owned template gone"
                  detail+=("template_deleted:$tpl_id")
                  ;;
                *)
                  detail+=("template_postdelete_unknown")
                  rc=1
                  ;;
              esac
            fi
          fi
          ;;
        *)
          detail+=("template_lookup_unknown")
          rc=1
          ;;
      esac
    fi
  fi

  # Verify protected resources still present via structured lookup (fail closed).
  lookup_workspace_by_name "$PROTECTED_WORKSPACE_NAME"
  case "$LOOKUP_STATUS" in
    found) say "cleanup: gcp-dev still present" ;;
    absent)
      warn "gcp-dev not visible after cleanup — investigate (harness must not delete it)"
      detail+=("gcp-dev_missing")
      rc=1
      ;;
    *)
      warn "gcp-dev lookup failed after cleanup ($LOOKUP_ERROR)"
      detail+=("gcp-dev_lookup_error")
      rc=1
      ;;
  esac
  lookup_template_by_name "$PROTECTED_TEMPLATE_NAME"
  case "$LOOKUP_STATUS" in
    found) say "cleanup: gcp-development still present" ;;
    absent)
      warn "gcp-development template missing after cleanup — investigate"
      detail+=("gcp-development_missing")
      rc=1
      ;;
    *)
      warn "gcp-development lookup failed after cleanup ($LOOKUP_ERROR)"
      detail+=("gcp-development_lookup_error")
      rc=1
      ;;
  esac

  CLEANUP_DETAIL="$(IFS=,; echo "${detail[*]}")"
  if [[ "$rc" -eq 0 ]]; then
    CLEANUP_RESULT="ok"
    rm -rf "$STAGE_ROOT" "$TMP_ROOT"
    rm -f "$OWNED_REGISTRY"
    say "cleanup: finished (verified)"
    return 0
  fi

  CLEANUP_RESULT="unverified_or_failed"
  warn "cleanup: unfinished; ownership manifest retained at $OWNED_REGISTRY"
  say "cleanup: finished with failures ($CLEANUP_DETAIL)"
  return 1
}
