#!/usr/bin/env bash
# Coder CLI wrappers with hard guards against touching gcp-dev / gcp-development.
set -euo pipefail

# shellcheck source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

refuse_protected_workspace() {
  local name="$1"
  local base="${name##*/}"
  if [[ "$base" == "$PROTECTED_WORKSPACE_NAME" ]] || [[ "$name" == *"/gcp-dev" ]]; then
    die "refusing action that targets protected workspace: $name"
  fi
  if [[ "$base" != gcp-acceptance-* ]]; then
    die "refusing workspace outside gcp-acceptance-* ownership: $name"
  fi
}

refuse_protected_template() {
  local name="$1"
  if [[ "$name" == "$PROTECTED_TEMPLATE_NAME" ]]; then
    die "refusing action that targets protected template: $name"
  fi
  if [[ "$name" != "$ACCEPTANCE_TEMPLATE_NAME" ]]; then
    die "refusing template outside $ACCEPTANCE_TEMPLATE_NAME ownership: $name"
  fi
}

coder_preflight() {
  require_cmd coder
  require_cmd rsync
  require_cmd python3
  require_cmd ssh
  local who
  who="$(coder whoami 2>&1)" || die "coder whoami failed; authenticate first"
  printf '%s\n' "$who" | grep -qi 'authenticated' \
    || die "coder does not appear authenticated: $who"
  say "coder preflight ok"
  printf '%s\n' "$who"
}

owned_init() {
  : >"$OWNED_REGISTRY"
  {
    echo "# Experiment 003 owned resources — auto-cleaned; do not hand-edit"
    echo "ACCEPTANCE_TEMPLATE_NAME=$ACCEPTANCE_TEMPLATE_NAME"
  } >>"$OWNED_REGISTRY"
}

owned_set() {
  local key="$1"
  local value="$2"
  if grep -q "^${key}=" "$OWNED_REGISTRY" 2>/dev/null; then
    # portable in-place update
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

write_rich_params() {
  local out="$1"
  cat >"$out" <<'EOF'
gcp_region: us-central1-a
machine_type: e2-standard-4
boot_disk_size: "50"
enable_docker: "false"
browser_ide: none
EOF
}

ssh_remote() {
  local ws="$1"
  shift
  refuse_protected_workspace "$ws"
  # Login shell so PADE_BINDINGS and PATH match interactive dogfood.
  # --wait no: never block on startup scripts during probes/waits.
  # Pass the remote command as a single argv element (no local `$*` re-split).
  local remote_cmd="$*"
  coder ssh --wait no "$ws" -- bash -login -c "$remote_cmd"
}

ssh_script() {
  local ws="$1"
  local remote_script="$2"
  refuse_protected_workspace "$ws"
  # Stream a local probe script over SSH stdin.
  coder ssh --wait no "$ws" -- bash -login -s <"$remote_script"
}
