#!/usr/bin/env bash
# Coder CLI wrappers with hard guards against touching gcp-dev / gcp-development.
set -euo pipefail

# shellcheck source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

is_acceptance_name() {
  local name="$1"
  local base="${name##*/}"
  [[ "$base" == ${ACCEPTANCE_NAME_PREFIX}-* ]]
}

refuse_protected_workspace() {
  local name="$1"
  local base="${name##*/}"
  if [[ "$base" == "$PROTECTED_WORKSPACE_NAME" ]] || [[ "$name" == *"/gcp-dev" ]]; then
    die "refusing action that targets protected workspace: $name"
  fi
  if ! is_acceptance_name "$base"; then
    die "refusing workspace outside ${ACCEPTANCE_NAME_PREFIX}-* ownership: $name"
  fi
}

refuse_protected_template() {
  local name="$1"
  if [[ "$name" == "$PROTECTED_TEMPLATE_NAME" ]]; then
    die "refusing action that targets protected template: $name"
  fi
  if ! is_acceptance_name "$name"; then
    die "refusing template outside ${ACCEPTANCE_NAME_PREFIX}-* ownership: $name"
  fi
}

# Ensure a name is registered as owned before mutating/deleting it.
require_owned_workspace() {
  local name="$1"
  local registered
  registered="$(owned_get ACCEPTANCE_WORKSPACE)"
  [[ -n "$registered" ]] || die "no owned workspace registered; refusing action on $name"
  [[ "$name" == "$registered" || "$name" == */"$registered" ]] \
    || die "workspace $name is not the registered owned workspace ($registered)"
}

require_owned_template() {
  local name="$1"
  local registered
  registered="$(owned_get ACCEPTANCE_TEMPLATE_NAME)"
  [[ -n "$registered" ]] || die "no owned template registered; refusing action on $name"
  [[ "$name" == "$registered" ]] \
    || die "template $name is not the registered owned template ($registered)"
}

coder_preflight() {
  require_cmd "$CODER_BIN"
  require_cmd rsync
  require_cmd python3
  local who
  who="$(coder_cmd whoami 2>&1)" || die "coder whoami failed; authenticate first"
  printf '%s\n' "$who" | grep -qi 'authenticated' \
    || die "coder does not appear authenticated: $who"
  say "coder preflight ok"
  printf '%s\n' "$who"
}

owned_init() {
  # Empty registry — do NOT pre-register any resource name. Names are recorded
  # only after collision checks and successful allocation/create.
  umask 077
  : >"$OWNED_REGISTRY"
  {
    echo "# Experiment 003 owned resources — auto-cleaned; do not hand-edit"
    echo "CREATED_AT_UTC=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  } >>"$OWNED_REGISTRY"
}

owned_set() {
  local key="$1"
  local value="$2"
  if grep -q "^${key}=" "$OWNED_REGISTRY" 2>/dev/null; then
    local tmp
    tmp="$(mktemp)"
    grep -v "^${key}=" "$OWNED_REGISTRY" >"$tmp"
    printf '%s=%s\n' "$key" "$value" >>"$tmp"
    mv "$tmp" "$OWNED_REGISTRY"
  else
    printf '%s=%s\n' "$key" "$value" >>"$OWNED_REGISTRY"
  fi
}

owned_get() {
  local key="$1"
  grep "^${key}=" "$OWNED_REGISTRY" 2>/dev/null | tail -1 | cut -d= -f2- || true
}

owned_record_owner() {
  local whoami_text="$1"
  owned_set "OWNER_WHOAMI" "$(printf '%s' "$whoami_text" | tr '\n' ' ' | cut -c1-200)"
  # Best-effort username extraction (e.g. "authenticated as ksteffe").
  local user
  user="$(printf '%s\n' "$whoami_text" | sed -n 's/.*authenticated as \([A-Za-z0-9._-]*\).*/\1/ip' | head -1 || true)"
  [[ -n "$user" ]] && owned_set "OWNER_USER" "$user"
}

template_exists() {
  local name="$1"
  local listing
  listing="$(coder_cmd templates list 2>&1)" || die "coder templates list failed: $listing"
  printf '%s\n' "$listing" | awk 'NR>1 {print $1}' | grep -qx "$name"
}

workspace_listed() {
  local name="$1"
  local base="${name##*/}"
  local listing
  listing="$(coder_cmd list 2>&1)" || die "coder list failed: $listing"
  printf '%s\n' "$listing" | awk 'NR>1 {print $1}' | grep -Eq "(^|/)${base}$"
}

# Allocate a unique acceptance template name; refuse collision.
allocate_acceptance_template_name() {
  local stamp="$1"
  local name="${ACCEPTANCE_NAME_PREFIX}-${stamp}"
  refuse_protected_template "$name"
  if template_exists "$name"; then
    die "template name collision: $name already exists; refusing to mutate"
  fi
  printf '%s\n' "$name"
}

# Allocate a unique acceptance workspace name; refuse collision.
allocate_acceptance_workspace_name() {
  local stamp="$1"
  local name="${ACCEPTANCE_NAME_PREFIX}-${stamp}"
  refuse_protected_workspace "$name"
  if workspace_listed "$name"; then
    die "workspace name collision: $name already exists; refusing to mutate"
  fi
  printf '%s\n' "$name"
}

write_trusted_rc_vars() {
  local out="$1"
  cat >"$out" <<EOF
project_id: "${DOGFOOD_PROJECT_ID}"
workspace_service_account: "${DOGFOOD_WORKSPACE_SA}"
pade_broker_endpoint: "${DOGFOOD_BROKER_ENDPOINT}"
enable_public_ip: "true"
enable_trusted_rc_bindings: "true"
pade_broker_capabilities: "[]"
EOF
}

ssh_remote() {
  local ws="$1"
  shift
  refuse_protected_workspace "$ws"
  require_owned_workspace "$ws"
  local remote_cmd="$*"
  coder_cmd ssh --wait no "$ws" -- bash -login -c "$remote_cmd"
}

ssh_script() {
  local ws="$1"
  local remote_script="$2"
  refuse_protected_workspace "$ws"
  require_owned_workspace "$ws"
  coder_cmd ssh --wait no "$ws" -- bash -login -s <"$remote_script"
}
