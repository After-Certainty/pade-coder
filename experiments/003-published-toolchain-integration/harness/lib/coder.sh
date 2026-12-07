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

# Ensure registered name+server-ID+owner match before mutating/deleting.
require_owned_workspace() {
  local name="$1"
  local registered reg_id reg_owner live_id live_owner live_name
  registered="$(owned_get ACCEPTANCE_WORKSPACE)"
  reg_id="$(owned_get ACCEPTANCE_WORKSPACE_ID)"
  reg_owner="$(owned_get OWNER_USER_ID)"
  [[ -n "$registered" ]] || die "no owned workspace registered; refusing action on $name"
  [[ -n "$reg_id" ]] || die "no owned workspace ID registered; refusing action on $name"
  [[ "$name" == "$registered" || "$name" == */"$registered" ]] \
    || die "workspace $name is not the registered owned workspace ($registered)"

  live_id="$(workspace_id_by_name "$registered" || true)"
  [[ -n "$live_id" ]] || die "owned workspace $registered not found in live listing; refuse mutation"
  [[ "$live_id" == "$reg_id" ]] \
    || die "workspace ID mismatch for $registered: registered=$reg_id live=$live_id"

  if [[ -n "$reg_owner" ]]; then
    live_owner="$(workspace_owner_id_by_name "$registered" || true)"
    [[ "$live_owner" == "$reg_owner" ]] \
      || die "workspace owner mismatch for $registered: registered=$reg_owner live=$live_owner"
  fi
}

require_owned_template() {
  local name="$1"
  local registered reg_id live_id
  registered="$(owned_get ACCEPTANCE_TEMPLATE_NAME)"
  reg_id="$(owned_get ACCEPTANCE_TEMPLATE_ID)"
  [[ -n "$registered" ]] || die "no owned template registered; refusing action on $name"
  [[ -n "$reg_id" ]] || die "no owned template ID registered; refusing action on $name"
  [[ "$name" == "$registered" ]] \
    || die "template $name is not the registered owned template ($registered)"

  live_id="$(template_id_by_name "$registered" || true)"
  [[ -n "$live_id" ]] || die "owned template $registered not found in live listing; refuse mutation"
  [[ "$live_id" == "$reg_id" ]] \
    || die "template ID mismatch for $registered: registered=$reg_id live=$live_id"
}

coder_preflight() {
  require_cmd "$CODER_BIN"
  require_cmd rsync
  require_cmd python3
  [[ -n "$TIMEOUT_BIN" ]] || die "GNU timeout or gtimeout required (macOS: brew install coreutils)"
  local who
  who="$(coder_cmd whoami 2>&1)" || die "coder whoami failed; authenticate first"
  printf '%s\n' "$who" | grep -qi 'authenticated' \
    || die "coder does not appear authenticated: $who"
  say "coder preflight ok (timeout=$TIMEOUT_BIN)"
  printf '%s\n' "$who"
}

owned_init() {
  # Empty per-run registry — names/IDs recorded only after successful allocation.
  umask 077
  : >"$OWNED_REGISTRY"
  {
    echo "# Experiment 003 owned resources — auto-cleaned; do not hand-edit"
    echo "CREATED_AT_UTC=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "RUN_ID=${RUN_ID:-unknown}"
    echo "RUN_DIR=${RUN_DIR:-unknown}"
  } >>"$OWNED_REGISTRY"
}

owned_set() {
  local key="$1"
  local value="$2"
  if grep -q "^${key}=" "$OWNED_REGISTRY" 2>/dev/null; then
    local tmp
    tmp="$(mktemp "$TMP_ROOT/owned.XXXXXX")"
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
  local json user_id username
  json="$(coder_cmd whoami -o json 2>/dev/null || true)"
  user_id="$(printf '%s' "$json" | python3 -c '
import json,sys
try:
  d=json.load(sys.stdin)
  if isinstance(d, list): d=d[0]
  print(d.get("user_id") or d.get("id") or "")
except Exception:
  print("")
' 2>/dev/null || true)"
  username="$(printf '%s' "$json" | python3 -c '
import json,sys
try:
  d=json.load(sys.stdin)
  if isinstance(d, list): d=d[0]
  print(d.get("username") or "")
except Exception:
  print("")
' 2>/dev/null || true)"
  if [[ -z "$username" ]]; then
    username="$(printf '%s\n' "$whoami_text" | sed -n 's/.*authenticated as \([A-Za-z0-9._-]*\).*/\1/ip' | head -1 || true)"
  fi
  [[ -n "$user_id" ]] || die "could not resolve owner user_id from coder whoami -o json"
  owned_set "OWNER_USER_ID" "$user_id"
  [[ -n "$username" ]] && owned_set "OWNER_USER" "$username"
  owned_set "CODER_URL" "$(printf '%s' "$json" | python3 -c '
import json,sys
try:
  d=json.load(sys.stdin)
  if isinstance(d, list): d=d[0]
  print(d.get("url") or "")
except Exception:
  print("")
' 2>/dev/null || true)"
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

template_id_by_name() {
  local name="$1"
  coder_cmd templates list -o json 2>/dev/null | python3 -c '
import json,sys
name=sys.argv[1]
d=json.load(sys.stdin)
for item in d:
  t=item.get("Template", item)
  if t.get("name")==name:
    print(t.get("id",""))
    raise SystemExit(0)
raise SystemExit(1)
' "$name"
}

workspace_id_by_name() {
  local name="$1"
  local base="${name##*/}"
  coder_cmd list -o json 2>/dev/null | python3 -c '
import json,sys
base=sys.argv[1]
d=json.load(sys.stdin)
for w in d:
  if w.get("name")==base:
    print(w.get("id",""))
    raise SystemExit(0)
raise SystemExit(1)
' "$base"
}

workspace_owner_id_by_name() {
  local name="$1"
  local base="${name##*/}"
  coder_cmd list -o json 2>/dev/null | python3 -c '
import json,sys
base=sys.argv[1]
d=json.load(sys.stdin)
for w in d:
  if w.get("name")==base:
    print(w.get("owner_id",""))
    raise SystemExit(0)
raise SystemExit(1)
' "$base"
}

# Build a unique acceptance resource name within Coder's length limit.
# stamp arg is ignored for length; we use compact UTC + random hex.
allocate_acceptance_name() {
  local kind="$1" # template|workspace (for error text only)
  local short_stamp rand name
  short_stamp="$(date -u +%y%m%d%H%M)" # 10 chars
  rand="$(python3 -c 'import secrets; print(secrets.token_hex(3))')" # 6 chars
  name="${ACCEPTANCE_NAME_PREFIX}-${short_stamp}-${rand}"
  if (( ${#name} > ACCEPTANCE_NAME_MAX_LEN )); then
    die "generated $kind name exceeds ${ACCEPTANCE_NAME_MAX_LEN} chars: $name (${#name})"
  fi
  printf '%s\n' "$name"
}

# Allocate a unique acceptance template name; refuse collision.
allocate_acceptance_template_name() {
  local name
  # Retry a few times on the unlikely random collision.
  local i
  for i in 1 2 3 4 5; do
    name="$(allocate_acceptance_name template)"
    refuse_protected_template "$name"
    if ! template_exists "$name"; then
      printf '%s\n' "$name"
      return 0
    fi
  done
  die "template name collision after retries (last=$name); refusing to mutate"
}

# Allocate a unique acceptance workspace name; refuse collision.
allocate_acceptance_workspace_name() {
  local name i
  for i in 1 2 3 4 5; do
    name="$(allocate_acceptance_name workspace)"
    refuse_protected_workspace "$name"
    if ! workspace_listed "$name"; then
      printf '%s\n' "$name"
      return 0
    fi
  done
  die "workspace name collision after retries (last=$name); refusing to mutate"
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
  shift 2 || true
  refuse_protected_workspace "$ws"
  require_owned_workspace "$ws"
  # Optional env assignments before the script (KEY=VAL ...).
  if [[ $# -gt 0 ]]; then
    coder_cmd ssh --wait no "$ws" -- env "$@" bash -login -s <"$remote_script"
  else
    coder_cmd ssh --wait no "$ws" -- bash -login -s <"$remote_script"
  fi
}
