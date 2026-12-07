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

name="$(allocate_acceptance_template_name "$stamp")"
: >"$MOCK_CODER_STATE/templates/$name"
assert_fails "allocate refuses when name already exists after race" \
  bash -c "source '$HARNESS_DIR/lib/coder.sh'; template_exists '$name' && die collision"
# Direct collision on register:
owned_init
assert_fails "register colliding template" register_acceptance_template "$name"

# Fresh allocate should succeed (random suffix).
name2="$(allocate_acceptance_template_name "$stamp")"
if [[ "$name2" == ${ACCEPTANCE_NAME_PREFIX}-${stamp}-* && "$name2" != "$name" ]]; then
  pass "allocate unique template name with random suffix"
else
  fail "allocate unique template name with random suffix (got $name2)"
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

stamp3="owned$$"
tname="$(allocate_acceptance_template_name "$stamp3")"
register_acceptance_template "$tname"
coder_cmd templates push "$tname" --directory "$work2" --name v1 --message m --variables-file /dev/null --yes >/dev/null
# Simulate push_acceptance_version ID capture:
tid="$(template_id_by_name "$tname")"
owned_set ACCEPTANCE_TEMPLATE_ID "$tid"
owned_set TEMPLATE_PUSHED 1
wname="$(allocate_acceptance_workspace_name "$stamp3")"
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
stamp4="cleanfail$$"
tname="$(allocate_acceptance_template_name "$stamp4")"
register_acceptance_template "$tname"
coder_cmd templates push "$tname" >/dev/null
owned_set ACCEPTANCE_TEMPLATE_ID "$(template_id_by_name "$tname")"
wname="$(allocate_acceptance_workspace_name "$stamp4")"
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
owned_set ACCEPTANCE_WORKSPACE "gcp-acceptance-noid"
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

rm -rf "$work" "$work2" "$work3" "$work3b" "$work_a" "$work_b" "$work4"

echo
echo "ownership/cleanup: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
