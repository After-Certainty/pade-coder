#!/usr/bin/env bash
# Stage and push isolated gcp-acceptance template versions.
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

push_acceptance_version() {
  local stage_dir="$1"
  local version_name="$2"
  local message="${3:-Experiment 003 acceptance version $version_name}"
  refuse_protected_template "$ACCEPTANCE_TEMPLATE_NAME"
  [[ -d "$stage_dir" ]] || die "stage directory missing: $stage_dir"

  local vars_file
  vars_file="$TMP_ROOT/vars-${version_name}.yaml"
  write_trusted_rc_vars "$vars_file"

  say "pushing template $ACCEPTANCE_TEMPLATE_NAME version=$version_name from $stage_dir"
  coder templates push "$ACCEPTANCE_TEMPLATE_NAME" \
    --directory "$stage_dir" \
    --name "$version_name" \
    --message "$message" \
    --variables-file "$vars_file" \
    --yes

  owned_set "ACCEPTANCE_TEMPLATE_NAME" "$ACCEPTANCE_TEMPLATE_NAME"
  owned_set "LAST_TEMPLATE_VERSION" "$version_name"

  # Prefer short TTL so orphans autostop if cleanup is interrupted.
  coder templates edit "$ACCEPTANCE_TEMPLATE_NAME" --default-ttl 2h >/dev/null \
    || warn "templates edit --default-ttl 2h failed (non-fatal)"
}

create_acceptance_workspace() {
  local ws_name="$1"
  local version_name="$2"
  refuse_protected_workspace "$ws_name"
  refuse_protected_template "$ACCEPTANCE_TEMPLATE_NAME"

  say "creating workspace $ws_name on $ACCEPTANCE_TEMPLATE_NAME@$version_name"
  # Register before create so EXIT cleanup can delete a half-provisioned workspace.
  owned_set "ACCEPTANCE_WORKSPACE" "$ws_name"
  # Explicit --parameter flags match proven dogfood non-interactive create.
  coder create "$ws_name" \
    --template "$ACCEPTANCE_TEMPLATE_NAME" \
    --template-version "$version_name" \
    --parameter "gcp_region=us-central1-a" \
    --parameter "machine_type=e2-standard-4" \
    --parameter "boot_disk_size=50" \
    --parameter "enable_docker=false" \
    --parameter "browser_ide=none" \
    --yes
}

update_acceptance_workspace() {
  local ws_name="$1"
  local version_name="$2"
  refuse_protected_workspace "$ws_name"
  say "updating workspace $ws_name to template-version $version_name"
  coder update "$ws_name" --template-version "$version_name" --yes
  owned_set "LAST_TEMPLATE_VERSION" "$version_name"
}
