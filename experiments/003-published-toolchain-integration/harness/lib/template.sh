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
# Records ownership only after a successful push of a name we collision-checked.
push_acceptance_version() {
  local stage_dir="$1"
  local version_name="$2"
  local message="${3:-Experiment 003 acceptance version $version_name}"
  local template_name
  template_name="$(owned_get ACCEPTANCE_TEMPLATE_NAME)"
  [[ -n "$template_name" ]] || die "ACCEPTANCE_TEMPLATE_NAME not registered before push"

  refuse_protected_template "$template_name"
  require_owned_template "$template_name"
  [[ -d "$stage_dir" ]] || die "stage directory missing: $stage_dir"

  local vars_file
  vars_file="$TMP_ROOT/vars-${version_name}.yaml"
  write_trusted_rc_vars "$vars_file"

  say "pushing template $template_name version=$version_name from $stage_dir"
  coder_cmd templates push "$template_name" \
    --directory "$stage_dir" \
    --name "$version_name" \
    --message "$message" \
    --variables-file "$vars_file" \
    --yes

  owned_set "LAST_TEMPLATE_VERSION" "$version_name"
  owned_set "TEMPLATE_PUSHED" "1"

  # Prefer short TTL so orphans autostop if cleanup is interrupted.
  coder_cmd templates edit "$template_name" --default-ttl 2h >/dev/null \
    || warn "templates edit --default-ttl 2h failed (non-fatal)"
}

# Register a collision-checked template name before the first push.
register_acceptance_template() {
  local name="$1"
  refuse_protected_template "$name"
  if template_exists "$name"; then
    die "refusing to register colliding template: $name"
  fi
  owned_set "ACCEPTANCE_TEMPLATE_NAME" "$name"
  say "registered owned template name: $name"
}

create_acceptance_workspace() {
  local ws_name="$1"
  local version_name="$2"
  local template_name
  template_name="$(owned_get ACCEPTANCE_TEMPLATE_NAME)"
  [[ -n "$template_name" ]] || die "ACCEPTANCE_TEMPLATE_NAME not registered before create"

  refuse_protected_workspace "$ws_name"
  refuse_protected_template "$template_name"
  require_owned_template "$template_name"
  if workspace_listed "$ws_name"; then
    die "refusing to create colliding workspace: $ws_name"
  fi

  say "creating workspace $ws_name on $template_name@$version_name"
  # Register before create so EXIT cleanup can delete a half-provisioned workspace.
  owned_set "ACCEPTANCE_WORKSPACE" "$ws_name"
  coder_cmd create "$ws_name" \
    --template "$template_name" \
    --template-version "$version_name" \
    --parameter "gcp_region=us-central1-a" \
    --parameter "machine_type=e2-standard-4" \
    --parameter "boot_disk_size=50" \
    --parameter "enable_docker=false" \
    --parameter "browser_ide=none" \
    --yes
  owned_set "WORKSPACE_CREATED" "1"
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
