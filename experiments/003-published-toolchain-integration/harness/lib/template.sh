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

# Create-only initial template allocation via `coder templates create`.
# Unlike `templates push` (upsert), create refuses an existing name.
# After the server ID is recorded and verified, a named first version is
# established with push against the owned ID only.
create_acceptance_template() {
  local stage_dir="$1"
  local version_name="${2:-baseline}"
  local message="${3:-Experiment 003 acceptance template create}"
  local template_name
  template_name="$(owned_get ACCEPTANCE_TEMPLATE_NAME)"
  [[ -n "$template_name" ]] || die "ACCEPTANCE_TEMPLATE_NAME not registered before create"
  [[ -z "$(owned_get ACCEPTANCE_TEMPLATE_ID)" ]] \
    || die "ACCEPTANCE_TEMPLATE_ID already set; refuse create-only path"
  [[ -d "$stage_dir" ]] || die "stage directory missing: $stage_dir"
  refuse_protected_template "$template_name"

  lookup_template_by_name "$template_name"
  case "$LOOKUP_STATUS" in
    found)
      die "refusing templates create: $template_name already exists (id=$LOOKUP_ID)"
      ;;
    error)
      die "refusing templates create: lookup error ($LOOKUP_ERROR)"
      ;;
    absent) ;;
    *) die "refusing templates create: unexpected lookup $LOOKUP_STATUS" ;;
  esac

  local vars_file
  vars_file="$TMP_ROOT/vars-create-${version_name}.yaml"
  write_trusted_rc_vars "$vars_file"

  say "creating template $template_name (create-only) from $stage_dir"
  if ! coder_cmd templates create "$template_name" \
    --directory "$stage_dir" \
    --message "$message" \
    --variables-file "$vars_file" \
    --default-ttl 2h \
    --ignore-lockfile \
    --yes; then
    lookup_template_by_name "$template_name"
    case "$LOOKUP_STATUS" in
      found)
        warn "templates create failed but name listed (id=$LOOKUP_ID); NOT adopting ID"
        owned_set "TEMPLATE_PUSH_AMBIGUOUS" "1"
        owned_set "ACCEPTANCE_TEMPLATE_NAME" ""
        owned_set "CREATE_FAILED_TEMPLATE_NAME" "$template_name"
        owned_set "CREATE_FAILED_TEMPLATE_ID_OBSERVED" "$LOOKUP_ID"
        ;;
      absent)
        warn "templates create failed and template absent; clearing pending name"
        owned_set "ACCEPTANCE_TEMPLATE_NAME" ""
        ;;
      error)
        warn "templates create failed and lookup error ($LOOKUP_ERROR); marking ambiguous"
        owned_set "TEMPLATE_PUSH_AMBIGUOUS" "1"
        owned_set "ACCEPTANCE_TEMPLATE_NAME" ""
        owned_set "CREATE_FAILED_TEMPLATE_NAME" "$template_name"
        ;;
    esac
    die "templates create failed for $template_name; fail closed (no ID adoption)"
  fi

  lookup_template_by_name "$template_name"
  case "$LOOKUP_STATUS" in
    found) ;;
    absent) die "templates create reported success but template absent for $template_name" ;;
    *) die "templates create reported success but lookup error: $LOOKUP_ERROR" ;;
  esac
  if [[ -n "$(owned_get OWNER_USER_ID)" && -n "$LOOKUP_OWNER_ID" ]]; then
    [[ "$LOOKUP_OWNER_ID" == "$(owned_get OWNER_USER_ID)" ]] \
      || die "template created_by $LOOKUP_OWNER_ID != harness owner $(owned_get OWNER_USER_ID)"
  fi
  owned_set "ACCEPTANCE_TEMPLATE_ID" "$LOOKUP_ID"
  owned_set "TEMPLATE_CREATED" "1"
  say "recorded template ID from create: $LOOKUP_ID"

  # Establish a predictable named version on the owned template only.
  push_acceptance_version "$stage_dir" "$version_name" "$message"
}

# Push a new version to an already-owned template (ID required).
# Never used for first allocation — that must go through create_acceptance_template.
push_acceptance_version() {
  local stage_dir="$1"
  local version_name="$2"
  local message="${3:-Experiment 003 acceptance version $version_name}"
  local template_name
  template_name="$(owned_get ACCEPTANCE_TEMPLATE_NAME)"
  [[ -n "$template_name" ]] || die "ACCEPTANCE_TEMPLATE_NAME not registered before push"
  [[ -n "$(owned_get ACCEPTANCE_TEMPLATE_ID)" ]] \
    || die "ACCEPTANCE_TEMPLATE_ID missing; refuse push without create-only allocation first"

  refuse_protected_template "$template_name"
  require_owned_template "$template_name"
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
    die "templates push failed for $template_name@$version_name; fail closed"
  fi

  lookup_template_by_name "$template_name"
  case "$LOOKUP_STATUS" in
    found) ;;
    absent) die "templates push reported success but template absent for $template_name" ;;
    *) die "templates push reported success but lookup error for $template_name: $LOOKUP_ERROR" ;;
  esac
  [[ "$(owned_get ACCEPTANCE_TEMPLATE_ID)" == "$LOOKUP_ID" ]] \
    || die "template ID changed after push: $(owned_get ACCEPTANCE_TEMPLATE_ID) -> $LOOKUP_ID"

  owned_set "LAST_TEMPLATE_VERSION" "$version_name"
  owned_set "TEMPLATE_PUSHED" "1"

  coder_cmd templates edit "$template_name" --default-ttl 2h >/dev/null \
    || warn "templates edit --default-ttl 2h failed (non-fatal)"
}

# Register a collision-checked template name before create (ID filled after create).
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
    lookup_workspace_by_name "$ws_name"
    case "$LOOKUP_STATUS" in
      found)
        warn "create failed but workspace listed (id=$LOOKUP_ID); NOT adopting ID"
        owned_set "WORKSPACE_CREATE_AMBIGUOUS" "1"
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
