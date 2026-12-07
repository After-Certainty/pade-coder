#!/usr/bin/env bash
# Credential-free ownership / collision / cleanup regression tests.
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HARNESS_DIR="$(cd "$TESTS_DIR/.." && pwd)"
PASS=0
FAIL=0

pass() { echo "PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "FAIL: $1" >&2; FAIL=$((FAIL + 1)); }

# Subshell wrappers — helpers may call die/exit.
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
  export OWNED_REGISTRY="$work/owned-resources.env"
  export STAGE_ROOT="$work/stage"
  export TMP_ROOT="$work/tmp"
  export EVIDENCE_DIR="$work/evidence"
  mkdir -p "$MOCK_CODER_STATE" "$STAGE_ROOT" "$TMP_ROOT" "$EVIDENCE_DIR"
  chmod +x "$CODER_BIN"
}

# --- Collision refuse -------------------------------------------------------
work="$(mktemp -d "${TMPDIR:-/tmp}/exp003-own.XXXXXX")"
with_mock_env "$work"
stamp="collisiontest"
mkdir -p "$MOCK_CODER_STATE/templates"
: >"$MOCK_CODER_STATE/templates/gcp-acceptance-${stamp}"

# shellcheck disable=SC1091
source "$HARNESS_DIR/lib/coder.sh"
owned_init

assert_fails "allocate_acceptance_template_name refuses collision" \
  allocate_acceptance_template_name "$stamp"

stamp2="uniquetest$$"
name="$(allocate_acceptance_template_name "$stamp2")"
if [[ "$name" == "gcp-acceptance-${stamp2}" ]]; then
  pass "allocate unique template name"
else
  fail "allocate unique template name (got $name)"
fi

assert_fails "refuse protected workspace gcp-dev" refuse_protected_workspace "gcp-dev"
assert_fails "refuse protected template gcp-development" refuse_protected_template "gcp-development"
assert_fails "refuse non-acceptance workspace name" refuse_protected_workspace "other-ws"

# --- Ownership required before mutate ---------------------------------------
work2="$(mktemp -d "${TMPDIR:-/tmp}/exp003-own2.XXXXXX")"
with_mock_env "$work2"
# Re-source so paths pick up new OWNED_REGISTRY / CODER_BIN.
# shellcheck disable=SC1091
source "$HARNESS_DIR/lib/common.sh"
# shellcheck disable=SC1091
source "$HARNESS_DIR/lib/coder.sh"
# shellcheck disable=SC1091
source "$HARNESS_DIR/lib/template.sh"
owned_init

assert_fails "push without registered template fails" \
  push_acceptance_version "$work2" "v1" "msg"
assert_fails "require_owned_workspace without registration" \
  require_owned_workspace "gcp-acceptance-x"

stamp3="owned$$"
tname="$(allocate_acceptance_template_name "$stamp3")"
register_acceptance_template "$tname"
coder_cmd templates push "$tname" --directory "$work2" --name v1 --message m --variables-file /dev/null --yes >/dev/null
owned_set TEMPLATE_PUSHED 1
wname="$(allocate_acceptance_workspace_name "$stamp3")"
create_acceptance_workspace "$wname" "v1"
assert_ok "require_owned_workspace after create" require_owned_workspace "$wname"
assert_ok "require_owned_template after register" require_owned_template "$tname"

# --- Cleanup success --------------------------------------------------------
# shellcheck disable=SC1091
source "$HARNESS_DIR/lib/cleanup.sh"
if cleanup_owned; then
  pass "cleanup_owned succeeds when mock deletes"
else
  fail "cleanup_owned succeeds when mock deletes"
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
stamp4="cleanfail$$"
tname="$(allocate_acceptance_template_name "$stamp4")"
register_acceptance_template "$tname"
coder_cmd templates push "$tname" >/dev/null
wname="$(allocate_acceptance_workspace_name "$stamp4")"
create_acceptance_workspace "$wname" "v1"
: >"$MOCK_CODER_STATE/fail_list"
set +e
cleanup_owned
crc=$?
set -e
if [[ "$crc" -ne 0 ]]; then
  pass "cleanup_owned fails when list fails"
else
  fail "cleanup_owned fails when list fails"
fi
if [[ -f "$OWNED_REGISTRY" ]]; then
  pass "manifest retained after list failure"
else
  fail "manifest retained after list failure"
fi
if [[ "$CLEANUP_RESULT" == "unverified_or_failed" ]]; then
  pass "CLEANUP_RESULT unverified_or_failed after list failure"
else
  fail "CLEANUP_RESULT unverified_or_failed after list failure (got $CLEANUP_RESULT)"
fi

# --- Cleanup delete failure retains manifest --------------------------------
rm -f "$MOCK_CODER_STATE/fail_list"
: >"$MOCK_CODER_STATE/fail_delete"
owned_set ACCEPTANCE_WORKSPACE "$wname"
owned_set ACCEPTANCE_TEMPLATE_NAME "$tname"
set +e
cleanup_owned
crc=$?
set -e
if [[ "$crc" -ne 0 ]]; then
  pass "cleanup_owned fails when delete fails"
else
  fail "cleanup_owned fails when delete fails"
fi
if [[ -f "$OWNED_REGISTRY" ]]; then
  pass "manifest retained after delete failure"
else
  fail "manifest retained after delete failure"
fi

# --- No name fallback: empty registry is noop -------------------------------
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
if [[ "$CLEANUP_RESULT" == "ok_noop" ]]; then
  pass "CLEANUP_RESULT ok_noop"
else
  fail "CLEANUP_RESULT ok_noop (got $CLEANUP_RESULT)"
fi

rm -rf "$work" "$work2" "$work3" "$work4"

echo
echo "ownership/cleanup: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
