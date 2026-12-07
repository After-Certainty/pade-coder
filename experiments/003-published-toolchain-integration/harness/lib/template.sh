#!/usr/bin/env bash
# Stage and push isolated per-run gcp-acceptance-* template versions.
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
push_acceptance_version() {
  local stage_dir="$1"
  local version_name="$2"
  local message="${3:-Experiment 003 acceptance version $version_name}"
  local template_name
  template_name="$(owned_get ACCEPTANCE_TEMPLATE_NAME)"
  [[ -n "$template_name" ]] || die "ACCEPTANCE_TEMPLATE_NAME not registered before push"

  refuse_protected_template "$template_name"
  # First push: name registered but ID may be empty. Later pushes require ID match.
  if [[ -n "$(owned_get ACCEPTANCE_TEMPLATE_ID)" ]]; then
    require_owned_template "$template_name"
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
    if ! template_exists "$template_name"; then
      warn "push failed and template absent; clearing pending template name from registry"
      owned_set "ACCEPTANCE_TEMPLATE_NAME" ""
    fi
    die "templates push failed for $template_name@$version_name; fail closed (no delete by name alone)"
  fi

  local tid
  tid="$(template_id_by_name "$template_name" || true)"
  [[ -n "$tid" ]] || die "templates push reported success but template ID unresolved for $template_name"
  if [[ -z "$(owned_get ACCEPTANCE_TEMPLATE_ID)" ]]; then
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
  if template_exists "$name"; then
    die "refusing to register colliding template: $name"
  fi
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
  if workspace_listed "$ws_name"; then
    die "refusing to create colliding workspace: $ws_name"
  fi

  say "creating workspace $ws_name on $template_name@$version_name"
  # Register name before create so EXIT cleanup can attempt delete of a
  # half-provisioned workspace — but only after we also capture a server ID
  # (or fail closed without claiming ownership of an ambiguous name).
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
    # Ambiguous create outcome: do not delete by name alone. Keep manifest
    # for operator inspection; clear WORKSPACE name only if definitely absent.
    if workspace_listed "$ws_name"; then
      warn "create failed but workspace listed; capturing ID for fail-closed cleanup"
      local wid
      wid="$(workspace_id_by_name "$ws_name" || true)"
      if [[ -n "$wid" ]]; then
        owned_set "ACCEPTANCE_WORKSPACE_ID" "$wid"
        owned_set "WORKSPACE_CREATE_AMBIGUOUS" "1"
      fi
    else
      warn "create failed and workspace absent; clearing workspace name from registry"
      owned_set "ACCEPTANCE_WORKSPACE" ""
    fi
    die "coder create failed for $ws_name; fail closed"
  fi

  local wid owner_id
  wid="$(workspace_id_by_name "$ws_name" || true)"
  [[ -n "$wid" ]] || die "create reported success but workspace ID unresolved for $ws_name"
  owner_id="$(workspace_owner_id_by_name "$ws_name" || true)"
  if [[ -n "$(owned_get OWNER_USER_ID)" && -n "$owner_id" ]]; then
    [[ "$owner_id" == "$(owned_get OWNER_USER_ID)" ]] \
      || die "created workspace owner $owner_id != harness owner $(owned_get OWNER_USER_ID)"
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
