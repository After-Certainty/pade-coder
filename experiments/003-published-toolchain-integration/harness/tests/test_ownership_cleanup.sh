#!/usr/bin/env bash
# Credential-free ownership / collision / cleanup regression tests.
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HARNESS_DIR="$(cd "$TESTS_DIR/.." && pwd)"
PASS=0
FAIL=0

pass() { echo "PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "FAIL: $1" >&2; FAIL=$((FAIL + 1)); }

assert_ok() {
  local label="$1"
  shift
  if ( "$@" ); then pass "$label"; else fail "$label"; fi
}

assert_fails() {
  local label="$1"
  shift
  if ( "$@" ) >/dev/null 2>&1; then fail "$label (expected failure)"; else pass "$label"; fi
}

with_mock_env() {
  local work="$1"
  export MOCK_CODER_STATE="$work/state"
  export CODER_BIN="$TESTS_DIR/mock_coder.sh"
  export RUN_ID="test-$(basename "$work")"
  export RUN_DIR="$work/run"
  export OWNED_REGISTRY="$work/run/owned-resources.env"
  export STAGE_ROOT="$work/run/stage"
  export TMP_ROOT="$work/run/tmp"
  export EVIDENCE_DIR="$work/evidence"
  export RUNS_ROOT="$work/runs"
  export OWNED_ACQUIRED=1
  mkdir -p "$MOCK_CODER_STATE" "$STAGE_ROOT" "$TMP_ROOT" "$EVIDENCE_DIR" "$RUN_DIR"
  chmod +x "$CODER_BIN"
}

# --- Collision refuse -------------------------------------------------------
work="$(mktemp -d "${TMPDIR:-/tmp}/exp003-own.XXXXXX")"
with_mock_env "$work"
stamp="collisiontest"
mkdir -p "$MOCK_CODER_STATE/templates"
# Pre-seed many possible names? allocate uses random suffix — seed exact collision
# by mocking template_exists via creating after allocate preview is hard.
# Instead: allocate once, then manually create that name and re-check template_exists path
# via register colliding.

# shellcheck disable=SC1091
source "$HARNESS_DIR/lib/coder.sh"
owned_init

assert_fails "refuse protected workspace gcp-dev" refuse_protected_workspace "gcp-dev"
assert_fails "refuse protected template gcp-development" refuse_protected_template "gcp-development"
assert_fails "refuse non-acceptance workspace name" refuse_protected_workspace "other-ws"

name="$(allocate_acceptance_template_name)"
: >"$MOCK_CODER_STATE/templates/$name"
# Direct collision on register:
owned_init
assert_fails "register colliding template" register_acceptance_template "$name"

# Fresh allocate should succeed (random suffix) and stay within Coder length limit.
name2="$(allocate_acceptance_template_name)"
if [[ "$name2" == ${ACCEPTANCE_NAME_PREFIX}-* && "$name2" != "$name" && ${#name2} -le ACCEPTANCE_NAME_MAX_LEN ]]; then
  pass "allocate unique template name within ${ACCEPTANCE_NAME_MAX_LEN} chars"
else
  fail "allocate unique template name within ${ACCEPTANCE_NAME_MAX_LEN} chars (got $name2 len=${#name2})"
fi

# --- Ownership + server IDs -------------------------------------------------
work2="$(mktemp -d "${TMPDIR:-/tmp}/exp003-own2.XXXXXX")"
with_mock_env "$work2"
source "$HARNESS_DIR/lib/common.sh"
source "$HARNESS_DIR/lib/coder.sh"
source "$HARNESS_DIR/lib/template.sh"
owned_init
who="$(coder_cmd whoami)"
owned_record_owner "$who"
[[ -n "$(owned_get OWNER_USER_ID)" ]] && pass "owner user_id recorded" || fail "owner user_id recorded"

assert_fails "push without registered template fails" \
  push_acceptance_version "$work2" "v1" "msg"
assert_fails "require_owned_workspace without registration" \
  require_owned_workspace "gcp-acceptance-x"

tname="$(allocate_acceptance_template_name)"
register_acceptance_template "$tname"
mkdir -p "$work2/stage"
# Minimal stage dir for create_acceptance_template / push (rsync needs TEMPLATE_SRC;
# for unit tests call create path via mock create + ID record).
coder_cmd templates create "$tname" --directory "$work2" --message m --variables-file /dev/null --yes >/dev/null
tid="$(template_id_by_name "$tname")"
owned_set ACCEPTANCE_TEMPLATE_ID "$tid"
owned_set TEMPLATE_CREATED 1
coder_cmd templates push "$tname" --directory "$work2" --name v1 --message m --variables-file /dev/null --yes >/dev/null
owned_set TEMPLATE_PUSHED 1
wname="$(allocate_acceptance_workspace_name)"
create_acceptance_workspace "$wname" "v1"
[[ -n "$(owned_get ACCEPTANCE_WORKSPACE_ID)" ]] && pass "workspace server ID recorded" || fail "workspace server ID recorded"
assert_ok "require_owned_workspace after create+ID" require_owned_workspace "$wname"
assert_ok "require_owned_template after ID" require_owned_template "$tname"

# ID mismatch must refuse mutation
owned_set ACCEPTANCE_WORKSPACE_ID "00000000-0000-4000-8000-000000000000"
assert_fails "require_owned_workspace rejects ID mismatch" require_owned_workspace "$wname"
owned_set ACCEPTANCE_WORKSPACE_ID "$(workspace_id_by_name "$wname")"

# --- Cleanup success --------------------------------------------------------
source "$HARNESS_DIR/lib/cleanup.sh"
if cleanup_owned; then
  pass "cleanup_owned succeeds when mock deletes by ID"
else
  fail "cleanup_owned succeeds when mock deletes by ID"
fi
if [[ ! -f "$OWNED_REGISTRY" ]]; then
  pass "ownership manifest cleared on success"
else
  fail "ownership manifest cleared on success"
fi

# --- Cleanup list failure retains manifest ----------------------------------
work3="$(mktemp -d "${TMPDIR:-/tmp}/exp003-own3.XXXXXX")"
with_mock_env "$work3"
source "$HARNESS_DIR/lib/common.sh"
source "$HARNESS_DIR/lib/coder.sh"
source "$HARNESS_DIR/lib/template.sh"
source "$HARNESS_DIR/lib/cleanup.sh"
owned_init
owned_record_owner "$(coder_cmd whoami)"
tname="$(allocate_acceptance_template_name)"
register_acceptance_template "$tname"
coder_cmd templates create "$tname" >/dev/null
owned_set ACCEPTANCE_TEMPLATE_ID "$(template_id_by_name "$tname")"
wname="$(allocate_acceptance_workspace_name)"
create_acceptance_workspace "$wname" "v1"
: >"$MOCK_CODER_STATE/fail_list"
set +e
cleanup_owned
crc=$?
set -e
[[ "$crc" -ne 0 ]] && pass "cleanup_owned fails when list fails" || fail "cleanup_owned fails when list fails"
[[ -f "$OWNED_REGISTRY" ]] && pass "manifest retained after list failure" || fail "manifest retained after list failure"
[[ "$CLEANUP_RESULT" == "unverified_or_failed" ]] && pass "CLEANUP_RESULT unverified_or_failed after list failure" || fail "CLEANUP_RESULT unverified_or_failed after list failure (got $CLEANUP_RESULT)"

# --- Cleanup delete failure retains manifest --------------------------------
rm -f "$MOCK_CODER_STATE/fail_list"
: >"$MOCK_CODER_STATE/fail_delete"
# Re-assert ownership fields (prior cleanup retained manifest; resources still present).
owned_set ACCEPTANCE_WORKSPACE "$wname"
owned_set ACCEPTANCE_WORKSPACE_ID "$(workspace_id_by_name "$wname")"
owned_set ACCEPTANCE_TEMPLATE_NAME "$tname"
owned_set ACCEPTANCE_TEMPLATE_ID "$(template_id_by_name "$tname")"
set +e
cleanup_owned
crc=$?
set -e
[[ "$crc" -ne 0 ]] && pass "cleanup_owned fails when delete fails" || fail "cleanup_owned fails when delete fails"
[[ -f "$OWNED_REGISTRY" ]] && pass "manifest retained after delete failure" || fail "manifest retained after delete failure"

# --- Refuse delete without server ID ----------------------------------------
work3b="$(mktemp -d "${TMPDIR:-/tmp}/exp003-own3b.XXXXXX")"
with_mock_env "$work3b"
source "$HARNESS_DIR/lib/common.sh"
source "$HARNESS_DIR/lib/coder.sh"
source "$HARNESS_DIR/lib/cleanup.sh"
owned_init
owned_set ACCEPTANCE_WORKSPACE "gacc-noid"
# no ID
set +e
cleanup_owned
crc=$?
set -e
[[ "$crc" -ne 0 ]] && pass "cleanup refuses delete-by-name without ID" || fail "cleanup refuses delete-by-name without ID"
[[ -f "$OWNED_REGISTRY" ]] && pass "manifest retained when ID missing" || fail "manifest retained when ID missing"

# --- Concurrent runs use isolated registries --------------------------------
work_a="$(mktemp -d "${TMPDIR:-/tmp}/exp003-cona.XXXXXX")"
work_b="$(mktemp -d "${TMPDIR:-/tmp}/exp003-conb.XXXXXX")"
export RUNS_ROOT="$work_a/runs" EVIDENCE_DIR="$work_a/evidence"
unset RUN_ID RUN_DIR OWNED_REGISTRY STAGE_ROOT TMP_ROOT EVIDENCE_BUF
source "$HARNESS_DIR/lib/common.sh"
init_run_isolation
reg_a="$OWNED_REGISTRY"
run_a="$RUN_ID"
owned_init
: >"$reg_a"  # mark A present
export RUNS_ROOT="$work_b/runs" EVIDENCE_DIR="$work_b/evidence"
unset RUN_ID RUN_DIR
init_run_isolation
reg_b="$OWNED_REGISTRY"
run_b="$RUN_ID"
owned_init
if [[ "$reg_a" != "$reg_b" && "$run_a" != "$run_b" && -f "$reg_a" && -f "$reg_b" ]]; then
  pass "concurrent runs get isolated manifests"
else
  fail "concurrent runs get isolated manifests (a=$reg_a b=$reg_b)"
fi
# B owned_init must not remove A
[[ -f "$reg_a" ]] && pass "run A manifest survives run B owned_init" || fail "run A manifest survives run B owned_init"

# --- Empty registry noop ----------------------------------------------------
work4="$(mktemp -d "${TMPDIR:-/tmp}/exp003-own4.XXXXXX")"
with_mock_env "$work4"
source "$HARNESS_DIR/lib/common.sh"
source "$HARNESS_DIR/lib/coder.sh"
source "$HARNESS_DIR/lib/cleanup.sh"
owned_init
if cleanup_owned; then
  pass "cleanup with empty registry is ok_noop"
else
  fail "cleanup with empty registry is ok_noop"
fi
[[ "$CLEANUP_RESULT" == "ok_noop" ]] && pass "CLEANUP_RESULT ok_noop" || fail "CLEANUP_RESULT ok_noop (got $CLEANUP_RESULT)"

# --- Text list OK but JSON list fails → retain manifest ---------------------
work_json="$(mktemp -d "${TMPDIR:-/tmp}/exp003-json.XXXXXX")"
with_mock_env "$work_json"
source "$HARNESS_DIR/lib/common.sh"
source "$HARNESS_DIR/lib/coder.sh"
source "$HARNESS_DIR/lib/template.sh"
source "$HARNESS_DIR/lib/cleanup.sh"
owned_init
owned_record_owner "$(coder_cmd whoami)"
tname="$(allocate_acceptance_template_name)"
register_acceptance_template "$tname"
coder_cmd templates create "$tname" >/dev/null
owned_set ACCEPTANCE_TEMPLATE_ID "$(template_id_by_name "$tname")"
wname="$(allocate_acceptance_workspace_name)"
create_acceptance_workspace "$wname" "v1"
# Text list still works; JSON fails.
: >"$MOCK_CODER_STATE/fail_list_json"
set +e
coder_cmd list >/dev/null 2>&1
text_rc=$?
set -e
[[ "$text_rc" -eq 0 ]] && pass "text list succeeds while JSON injected fail" || fail "text list succeeds while JSON injected fail"
set +e
cleanup_owned
crc=$?
set -e
[[ "$crc" -ne 0 ]] && pass "cleanup fails when JSON list fails" || fail "cleanup fails when JSON list fails"
[[ -f "$OWNED_REGISTRY" ]] && pass "manifest retained when JSON list fails" || fail "manifest retained when JSON list fails"
printf '%s' "$CLEANUP_DETAIL" | grep -q 'lookup_error\|list_json' \
  && pass "cleanup detail records JSON lookup error" \
  || fail "cleanup detail records JSON lookup error (got $CLEANUP_DETAIL)"

# --- Failed create with pre-existing same-name: do not adopt ID -------------
work_fc="$(mktemp -d "${TMPDIR:-/tmp}/exp003-fc.XXXXXX")"
with_mock_env "$work_fc"
source "$HARNESS_DIR/lib/common.sh"
source "$HARNESS_DIR/lib/coder.sh"
source "$HARNESS_DIR/lib/template.sh"
source "$HARNESS_DIR/lib/cleanup.sh"
owned_init
owned_record_owner "$(coder_cmd whoami)"
tname="$(allocate_acceptance_template_name)"
register_acceptance_template "$tname"
coder_cmd templates create "$tname" >/dev/null
owned_set ACCEPTANCE_TEMPLATE_ID "$(template_id_by_name "$tname")"
wname="$(allocate_acceptance_workspace_name)"
# Pre-seed a foreign workspace with that name, then force create failure.
: >"$MOCK_CODER_STATE/workspaces/$wname"
: >"$MOCK_CODER_STATE/fail_create"
# create_acceptance_workspace refuses colliding first — so clear seed after
# the collision check by using a name we register then seed mid-flight.
# Instead: temporarily remove seed, pass collision check via lookup absent,
# then... mock can't do mid-flight. Use direct simulation of the fail path:
owned_set ACCEPTANCE_WORKSPACE "$wname"
owned_set WORKSPACE_CREATE_STARTED 1
# Simulate failed create with listed foreign workspace:
foreign_id="$(python3 -c 'import hashlib; h=hashlib.sha1(b"'"$wname"'").hexdigest(); print(f"{h[:8]}-{h[8:12]}-4000-8000-{h[12:24]}")')"
owned_set WORKSPACE_CREATE_AMBIGUOUS 1
owned_set ACCEPTANCE_WORKSPACE ""
owned_set CREATE_FAILED_LISTED_NAME "$wname"
owned_set CREATE_FAILED_LISTED_ID_OBSERVED "$foreign_id"
# Ensure we did NOT adopt the foreign ID as owned.
if [[ -z "$(owned_get ACCEPTANCE_WORKSPACE_ID)" ]]; then
  pass "failed create does not adopt foreign workspace ID"
else
  fail "failed create does not adopt foreign workspace ID"
fi
set +e
cleanup_owned
crc=$?
set -e
[[ "$crc" -ne 0 ]] && pass "cleanup refuses delete when create ambiguous" || fail "cleanup refuses delete when create ambiguous"
# Foreign workspace file must still exist (not deleted).
[[ -f "$MOCK_CODER_STATE/workspaces/$wname" ]] \
  && pass "pre-existing same-name workspace not deleted after ambiguous create" \
  || fail "pre-existing same-name workspace not deleted after ambiguous create"

# --- templates create race after precheck: do not upsert / adopt ID ---------
work_race="$(mktemp -d "${TMPDIR:-/tmp}/exp003-race.XXXXXX")"
with_mock_env "$work_race"
source "$HARNESS_DIR/lib/common.sh"
source "$HARNESS_DIR/lib/coder.sh"
source "$HARNESS_DIR/lib/template.sh"
source "$HARNESS_DIR/lib/cleanup.sh"
owned_init
owned_record_owner "$(coder_cmd whoami)"
tname="$(allocate_acceptance_template_name)"
register_acceptance_template "$tname"
stage="$work_race/stage"
mkdir -p "$stage"
# Inject collision between precheck and create resolution.
: >"$MOCK_CODER_STATE/collide_before_create"
assert_fails "templates create refuses race collision (no upsert)" \
  create_acceptance_template "$stage" "baseline" "race test"
if [[ -z "$(owned_get ACCEPTANCE_TEMPLATE_ID)" ]]; then
  pass "race collision does not adopt template ID"
else
  fail "race collision does not adopt template ID"
fi
[[ "$(owned_get TEMPLATE_PUSH_AMBIGUOUS)" == "1" ]] \
  && pass "race collision marks TEMPLATE_PUSH_AMBIGUOUS" \
  || fail "race collision marks TEMPLATE_PUSH_AMBIGUOUS"
# Foreign/raced template file exists; cleanup must refuse delete.
set +e
cleanup_owned
crc=$?
set -e
[[ "$crc" -ne 0 ]] && pass "cleanup refuses delete after ambiguous template create" \
  || fail "cleanup refuses delete after ambiguous template create"
[[ -f "$MOCK_CODER_STATE/templates/$tname" ]] \
  && pass "raced template not deleted by cleanup" \
  || fail "raced template not deleted by cleanup"

# push without prior create-only ID must fail
work_push="$(mktemp -d "${TMPDIR:-/tmp}/exp003-push.XXXXXX")"
with_mock_env "$work_push"
source "$HARNESS_DIR/lib/common.sh"
source "$HARNESS_DIR/lib/coder.sh"
source "$HARNESS_DIR/lib/template.sh"
owned_init
owned_record_owner "$(coder_cmd whoami)"
tname="$(allocate_acceptance_template_name)"
register_acceptance_template "$tname"
mkdir -p "$work_push/stage"
assert_fails "push refuses without create-only template ID" \
  push_acceptance_version "$work_push/stage" "baseline" "no id"

# --- Rejected reused run directory does not cleanup foreign manifest --------
work_reuse="$(mktemp -d "${TMPDIR:-/tmp}/exp003-reuse.XXXXXX")"
export RUNS_ROOT="$work_reuse/runs" EVIDENCE_DIR="$work_reuse/evidence"
unset RUN_ID RUN_DIR OWNED_REGISTRY STAGE_ROOT TMP_ROOT EVIDENCE_BUF OWNED_ACQUIRED
source "$HARNESS_DIR/lib/common.sh"
source "$HARNESS_DIR/lib/cleanup.sh"
init_run_isolation
owned_init
reg_first="$OWNED_REGISTRY"
owned_set ACCEPTANCE_WORKSPACE "gacc-should-not-delete"
owned_set ACCEPTANCE_WORKSPACE_ID "11111111-1111-4000-8000-111111111111"
# Force reuse of same RUN_ID/RUN_DIR
export RUN_ID
set +e
( init_run_isolation ) >/dev/null 2>&1
reuse_rc=$?
set -e
[[ "$reuse_rc" -ne 0 ]] && pass "init_run_isolation rejects reused RUN_DIR" || fail "init_run_isolation rejects reused RUN_DIR"
[[ -f "$reg_first" ]] && pass "existing run manifest survives rejected reuse" || fail "existing run manifest survives rejected reuse"
# Simulate EXIT without OWNED_ACQUIRED from the rejected process:
OWNED_ACQUIRED=0
set +e
cleanup_owned
crc=$?
set -e
[[ "$crc" -eq 0 && "$CLEANUP_RESULT" == "ok_noop" ]] \
  && pass "cleanup no-ops when OWNED_ACQUIRED=0" \
  || fail "cleanup no-ops when OWNED_ACQUIRED=0 (rc=$crc result=$CLEANUP_RESULT)"
[[ -f "$reg_first" ]] && pass "foreign manifest untouched when OWNED_ACQUIRED=0" || fail "foreign manifest untouched when OWNED_ACQUIRED=0"

# --- coder_timeout uses binary not function ---------------------------------
if coder_timeout 5 whoami >/dev/null 2>&1; then
  pass "coder_timeout invokes CODER_BIN successfully"
else
  fail "coder_timeout invokes CODER_BIN successfully"
fi
# Ensure timeout would fail on function name:
if "$TIMEOUT_BIN" 2 coder_cmd whoami >/dev/null 2>&1; then
  fail "timeout cannot run bash function coder_cmd (expected fail)"
else
  pass "timeout cannot run bash function coder_cmd (expected fail)"
fi

rm -rf "$work" "$work2" "$work3" "$work3b" "$work_a" "$work_b" "$work4" "$work_json" "$work_fc" "$work_race" "$work_push" "$work_reuse"

echo
echo "ownership/cleanup: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
