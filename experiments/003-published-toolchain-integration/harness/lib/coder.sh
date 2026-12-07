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

# Structured resource lookup — never conflate absence with API/parse failure.
# Sets globals: LOOKUP_STATUS={found|absent|error} LOOKUP_ID LOOKUP_OWNER_ID
# LOOKUP_TEMPLATE_ID LOOKUP_ERROR
LOOKUP_STATUS=""
LOOKUP_ID=""
LOOKUP_OWNER_ID=""
LOOKUP_TEMPLATE_ID=""
LOOKUP_ERROR=""

_lookup_reset() {
  LOOKUP_STATUS=""
  LOOKUP_ID=""
  LOOKUP_OWNER_ID=""
  LOOKUP_TEMPLATE_ID=""
  LOOKUP_ERROR=""
}

# Authoritative workspace lookup via a single JSON list call.
# Do not toggle set -e/+e here — that leaks into the caller's shell.
lookup_workspace_by_name() {
  local name="$1"
  local base="${name##*/}"
  local raw rc=0
  _lookup_reset
  rc=0
  raw="$(coder_cmd list -o json 2>&1)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    LOOKUP_STATUS="error"
    LOOKUP_ERROR="list_json_failed:$rc"
    return 0
  fi
  # Parse: print STATUS|id|owner_id|template_id or STATUS|reason
  local parsed
  parsed="$(
    LOOKUP_JSON="$raw" python3 -c '
import json,os,sys
base=sys.argv[1]
raw=os.environ.get("LOOKUP_JSON","")
try:
  d=json.loads(raw)
except Exception as e:
  print("error|json_parse:"+type(e).__name__)
  raise SystemExit(0)
if not isinstance(d, list):
  print("error|json_not_list")
  raise SystemExit(0)
matches=[w for w in d if isinstance(w, dict) and w.get("name")==base]
if len(matches)==0:
  print("absent|")
  raise SystemExit(0)
if len(matches)>1:
  print("error|ambiguous_name")
  raise SystemExit(0)
w=matches[0]
wid=w.get("id") or ""
oid=w.get("owner_id") or ""
tid=w.get("template_id") or ""
if not wid:
  print("error|missing_id_field")
  raise SystemExit(0)
print("found|%s|%s|%s" % (wid, oid, tid))
' "$base" 2>/dev/null
  )" || parsed="error|python_failed"
  case "$parsed" in
    found\|*)
      LOOKUP_STATUS="found"
      LOOKUP_ID="$(printf '%s' "$parsed" | cut -d'|' -f2)"
      LOOKUP_OWNER_ID="$(printf '%s' "$parsed" | cut -d'|' -f3)"
      LOOKUP_TEMPLATE_ID="$(printf '%s' "$parsed" | cut -d'|' -f4)"
      ;;
    absent\|*)
      LOOKUP_STATUS="absent"
      ;;
    error\|*)
      LOOKUP_STATUS="error"
      LOOKUP_ERROR="$(printf '%s' "$parsed" | cut -d'|' -f2-)"
      ;;
    *)
      LOOKUP_STATUS="error"
      LOOKUP_ERROR="unexpected_lookup_result"
      ;;
  esac
}

lookup_template_by_name() {
  local name="$1"
  local raw rc=0
  _lookup_reset
  rc=0
  raw="$(coder_cmd templates list -o json 2>&1)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    LOOKUP_STATUS="error"
    LOOKUP_ERROR="templates_list_json_failed:$rc"
    return 0
  fi
  local parsed
  parsed="$(
    LOOKUP_JSON="$raw" python3 -c '
import json,os,sys
name=sys.argv[1]
raw=os.environ.get("LOOKUP_JSON","")
try:
  d=json.loads(raw)
except Exception as e:
  print("error|json_parse:"+type(e).__name__)
  raise SystemExit(0)
if not isinstance(d, list):
  print("error|json_not_list")
  raise SystemExit(0)
matches=[]
for item in d:
  t=item.get("Template", item) if isinstance(item, dict) else {}
  if isinstance(t, dict) and t.get("name")==name:
    matches.append(t)
if len(matches)==0:
  print("absent|")
  raise SystemExit(0)
if len(matches)>1:
  print("error|ambiguous_name")
  raise SystemExit(0)
t=matches[0]
tid=t.get("id") or ""
oid=t.get("created_by_id") or ""
if not tid:
  print("error|missing_id_field")
  raise SystemExit(0)
print("found|%s|%s|" % (tid, oid))
' "$name" 2>/dev/null
  )" || parsed="error|python_failed"
  case "$parsed" in
    found\|*)
      LOOKUP_STATUS="found"
      LOOKUP_ID="$(printf '%s' "$parsed" | cut -d'|' -f2)"
      LOOKUP_OWNER_ID="$(printf '%s' "$parsed" | cut -d'|' -f3)"
      ;;
    absent\|*)
      LOOKUP_STATUS="absent"
      ;;
    error\|*)
      LOOKUP_STATUS="error"
      LOOKUP_ERROR="$(printf '%s' "$parsed" | cut -d'|' -f2-)"
      ;;
    *)
      LOOKUP_STATUS="error"
      LOOKUP_ERROR="unexpected_lookup_result"
      ;;
  esac
}

# Back-compat helpers used by require_owned_* (die on error; empty on absent).
template_id_by_name() {
  lookup_template_by_name "$1"
  case "$LOOKUP_STATUS" in
    found) printf '%s\n' "$LOOKUP_ID" ;;
    absent) return 1 ;;
    *) die "template lookup error for $1: ${LOOKUP_ERROR:-unknown}" ;;
  esac
}

workspace_id_by_name() {
  lookup_workspace_by_name "$1"
  case "$LOOKUP_STATUS" in
    found) printf '%s\n' "$LOOKUP_ID" ;;
    absent) return 1 ;;
    *) die "workspace lookup error for $1: ${LOOKUP_ERROR:-unknown}" ;;
  esac
}

workspace_owner_id_by_name() {
  lookup_workspace_by_name "$1"
  case "$LOOKUP_STATUS" in
    found) printf '%s\n' "$LOOKUP_OWNER_ID" ;;
    absent) return 1 ;;
    *) die "workspace lookup error for $1: ${LOOKUP_ERROR:-unknown}" ;;
  esac
}

# Verify live deployment URL matches the recorded CODER_URL (if set).
# Returns 0 on match / nothing recorded; 1 on mismatch or unreadable live URL.
verify_recorded_deployment() {
  local recorded live
  recorded="$(owned_get CODER_URL)"
  [[ -n "$recorded" ]] || return 0
  live="$(coder_cmd whoami -o json 2>/dev/null | python3 -c '
import json,sys
try:
  d=json.load(sys.stdin)
  if isinstance(d, list): d=d[0]
  print(d.get("url") or "")
except Exception:
  print("")
' 2>/dev/null || true)"
  if [[ -z "$live" ]]; then
    warn "could not resolve live CODER_URL from whoami"
    return 1
  fi
  if [[ "$live" != "$recorded" ]]; then
    warn "deployment URL mismatch: recorded=$recorded live=$live"
    return 1
  fi
  return 0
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
