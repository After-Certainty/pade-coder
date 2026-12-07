#!/usr/bin/env bash
# Stage and push isolated per-run gacc-* template versions.
set -euo pipefail

# shellcheck source=coder.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/coder.sh"

stage_copy_baseline() {
  local dest="$1"
  rm -rf "$dest"
  mkdir -p "$dest"
  rsync -a \
    --exclude '.terraform' \
    --exclude '.terraform.lock.hcl' \
    --exclude 'history' \
    --exclude '.git' \
    "$TEMPLATE_SRC/" "$dest/"
  [[ -d "$dest/modules/rc-allowlist" ]] \
    || die "staged tree missing modules/rc-allowlist"
  [[ -f "$dest/rc-inputs/handoff/evidence.sig" ]] \
    || die "staged tree missing Exp016 evidence.sig"
}

# First push creates the uniquely named template; later pushes add versions.
# Records ownership only after a successful push that yields a server ID.
# First push is create-only: refuse if the name appeared after registration.
push_acceptance_version() {
  local stage_dir="$1"
  local version_name="$2"
  local message="${3:-Experiment 003 acceptance version $version_name}"
  local template_name first_push=0
  template_name="$(owned_get ACCEPTANCE_TEMPLATE_NAME)"
  [[ -n "$template_name" ]] || die "ACCEPTANCE_TEMPLATE_NAME not registered before push"

  refuse_protected_template "$template_name"
  if [[ -n "$(owned_get ACCEPTANCE_TEMPLATE_ID)" ]]; then
    require_owned_template "$template_name"
  else
    first_push=1
    # Create-only: re-check absence immediately before upsert-capable push.
    lookup_template_by_name "$template_name"
    case "$LOOKUP_STATUS" in
      found)
        die "refusing first push: template $template_name already exists (id=$LOOKUP_ID); would upsert foreign template"
        ;;
      error)
        die "refusing first push: template lookup error ($LOOKUP_ERROR)"
        ;;
      absent) ;;
      *) die "refusing first push: unexpected lookup status $LOOKUP_STATUS" ;;
    esac
  fi
  [[ -d "$stage_dir" ]] || die "stage directory missing: $stage_dir"

  local vars_file
  vars_file="$TMP_ROOT/vars-${version_name}.yaml"
  write_trusted_rc_vars "$vars_file"

  say "pushing template $template_name version=$version_name from $stage_dir"
  if ! coder_cmd templates push "$template_name" \
    --directory "$stage_dir" \
    --name "$version_name" \
    --message "$message" \
    --variables-file "$vars_file" \
    --yes; then
    # If the template never appeared, drop the pending name so cleanup is noop.
    lookup_template_by_name "$template_name"
    if [[ "$LOOKUP_STATUS" == "absent" ]]; then
      warn "push failed and template absent; clearing pending template name from registry"
      owned_set "ACCEPTANCE_TEMPLATE_NAME" ""
    elif [[ "$LOOKUP_STATUS" == "found" && "$first_push" -eq 1 ]]; then
      # Appeared despite failed push report — do not claim ownership of unknown ID.
      warn "push failed but template listed; marking TEMPLATE_PUSH_AMBIGUOUS (no ID claim)"
      owned_set "TEMPLATE_PUSH_AMBIGUOUS" "1"
    fi
    die "templates push failed for $template_name@$version_name; fail closed (no delete by name alone)"
  fi

  lookup_template_by_name "$template_name"
  case "$LOOKUP_STATUS" in
    found) ;;
    absent) die "templates push reported success but template absent for $template_name" ;;
    *) die "templates push reported success but lookup error for $template_name: $LOOKUP_ERROR" ;;
  esac
  local tid="$LOOKUP_ID"
  if [[ -z "$(owned_get ACCEPTANCE_TEMPLATE_ID)" ]]; then
    # First successful create: record ID + creator.
    if [[ -n "$(owned_get OWNER_USER_ID)" && -n "$LOOKUP_OWNER_ID" ]]; then
      [[ "$LOOKUP_OWNER_ID" == "$(owned_get OWNER_USER_ID)" ]] \
        || die "template created_by $LOOKUP_OWNER_ID != harness owner $(owned_get OWNER_USER_ID)"
    fi
    owned_set "ACCEPTANCE_TEMPLATE_ID" "$tid"
    say "recorded template ID: $tid"
  else
    [[ "$(owned_get ACCEPTANCE_TEMPLATE_ID)" == "$tid" ]] \
      || die "template ID changed after push: $(owned_get ACCEPTANCE_TEMPLATE_ID) -> $tid"
  fi

  owned_set "LAST_TEMPLATE_VERSION" "$version_name"
  owned_set "TEMPLATE_PUSHED" "1"

  # Prefer short TTL so orphans autostop if cleanup is interrupted.
  coder_cmd templates edit "$template_name" --default-ttl 2h >/dev/null \
    || warn "templates edit --default-ttl 2h failed (non-fatal)"
}

# Register a collision-checked template name before the first push (ID filled after push).
register_acceptance_template() {
  local name="$1"
  refuse_protected_template "$name"
  lookup_template_by_name "$name"
  case "$LOOKUP_STATUS" in
    found) die "refusing to register colliding template: $name (id=$LOOKUP_ID)" ;;
    error) die "refusing to register template: lookup error ($LOOKUP_ERROR)" ;;
    absent) ;;
    *) die "refusing to register template: unexpected lookup $LOOKUP_STATUS" ;;
  esac
  owned_set "ACCEPTANCE_TEMPLATE_NAME" "$name"
  say "registered owned template name (pending ID): $name"
}

create_acceptance_workspace() {
  local ws_name="$1"
  local version_name="$2"
  local template_name
  template_name="$(owned_get ACCEPTANCE_TEMPLATE_NAME)"
  [[ -n "$template_name" ]] || die "ACCEPTANCE_TEMPLATE_NAME not registered before create"
  [[ -n "$(owned_get ACCEPTANCE_TEMPLATE_ID)" ]] \
    || die "ACCEPTANCE_TEMPLATE_ID missing; refuse create without server ID"

  refuse_protected_workspace "$ws_name"
  refuse_protected_template "$template_name"
  require_owned_template "$template_name"

  lookup_workspace_by_name "$ws_name"
  case "$LOOKUP_STATUS" in
    found) die "refusing to create colliding workspace: $ws_name (id=$LOOKUP_ID)" ;;
    error) die "refusing create: workspace lookup error ($LOOKUP_ERROR)" ;;
    absent) ;;
    *) die "refusing create: unexpected lookup $LOOKUP_STATUS" ;;
  esac

  say "creating workspace $ws_name on $template_name@$version_name"
  # Record intent name only — do NOT claim a server ID until create is proven.
  owned_set "ACCEPTANCE_WORKSPACE" "$ws_name"
  owned_set "WORKSPACE_CREATE_STARTED" "1"

  if ! coder_cmd create "$ws_name" \
    --template "$template_name" \
    --template-version "$version_name" \
    --parameter "gcp_region=us-central1-a" \
    --parameter "machine_type=e2-standard-4" \
    --parameter "boot_disk_size=50" \
    --parameter "enable_docker=false" \
    --parameter "browser_ide=none" \
    --yes; then
    # Fail closed: never adopt an ID from name alone after a failed create.
    # Retain pending evidence for operator reconciliation; cleanup must not delete.
    lookup_workspace_by_name "$ws_name"
    case "$LOOKUP_STATUS" in
      found)
        warn "create failed but workspace listed (id=$LOOKUP_ID); NOT adopting ID"
        owned_set "WORKSPACE_CREATE_AMBIGUOUS" "1"
        # Clear name from deletable ownership — keep evidence flags only.
        owned_set "ACCEPTANCE_WORKSPACE" ""
        owned_set "CREATE_FAILED_LISTED_NAME" "$ws_name"
        owned_set "CREATE_FAILED_LISTED_ID_OBSERVED" "$LOOKUP_ID"
        ;;
      absent)
        warn "create failed and workspace absent; clearing workspace name from registry"
        owned_set "ACCEPTANCE_WORKSPACE" ""
        ;;
      error)
        warn "create failed and workspace lookup error ($LOOKUP_ERROR); marking ambiguous"
        owned_set "WORKSPACE_CREATE_AMBIGUOUS" "1"
        owned_set "ACCEPTANCE_WORKSPACE" ""
        owned_set "CREATE_FAILED_LISTED_NAME" "$ws_name"
        ;;
    esac
    die "coder create failed for $ws_name; fail closed (no ID adoption)"
  fi

  # Proven create path: structured lookup must find the workspace with matching owner.
  lookup_workspace_by_name "$ws_name"
  case "$LOOKUP_STATUS" in
    found) ;;
    absent) die "create reported success but workspace absent for $ws_name" ;;
    *) die "create reported success but lookup error for $ws_name: $LOOKUP_ERROR" ;;
  esac
  local wid="$LOOKUP_ID" owner_id="$LOOKUP_OWNER_ID"
  if [[ -n "$(owned_get OWNER_USER_ID)" ]]; then
    [[ -n "$owner_id" ]] || die "created workspace missing owner_id"
    [[ "$owner_id" == "$(owned_get OWNER_USER_ID)" ]] \
      || die "created workspace owner $owner_id != harness owner $(owned_get OWNER_USER_ID)"
  fi
  # Prefer confirming it sits on our template ID when available.
  if [[ -n "$(owned_get ACCEPTANCE_TEMPLATE_ID)" && -n "$LOOKUP_TEMPLATE_ID" ]]; then
    [[ "$LOOKUP_TEMPLATE_ID" == "$(owned_get ACCEPTANCE_TEMPLATE_ID)" ]] \
      || die "created workspace template_id $LOOKUP_TEMPLATE_ID != owned template $(owned_get ACCEPTANCE_TEMPLATE_ID)"
  fi
  owned_set "ACCEPTANCE_WORKSPACE_ID" "$wid"
  owned_set "WORKSPACE_CREATED" "1"
  say "recorded workspace ID: $wid"
}

update_acceptance_workspace() {
  local ws_name="$1"
  local version_name="$2"
  refuse_protected_workspace "$ws_name"
  require_owned_workspace "$ws_name"
  say "updating workspace $ws_name to template-version $version_name"
  coder_cmd update "$ws_name" --template-version "$version_name" --yes
  owned_set "LAST_TEMPLATE_VERSION" "$version_name"
}
