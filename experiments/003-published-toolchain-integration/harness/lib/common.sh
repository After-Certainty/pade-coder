#!/usr/bin/env bash
# Shared paths and constants for Experiment 003 final acceptance harness.
set -euo pipefail

HARNESS_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HARNESS_DIR="$(cd "$HARNESS_LIB_DIR/.." && pwd)"
EXP003_DIR="$(cd "$HARNESS_DIR/.." && pwd)"
REPO_ROOT="$(cd "$EXP003_DIR/../.." && pwd)"

TEMPLATE_SRC="${TEMPLATE_SRC:-$REPO_ROOT/templates/gcp-development}"
EVIDENCE_DIR="${EVIDENCE_DIR:-$EXP003_DIR/evidence}"
RUNS_ROOT="${RUNS_ROOT:-$EXP003_DIR/runs}"

# Prefix only — concrete names are always per-run unique (see allocate_*).
# Coder template names must be <= 32 characters, so this is abbreviated from
# the historical "gcp-acceptance" label while remaining clearly acceptance-scoped.
ACCEPTANCE_NAME_PREFIX="gacc"
PROTECTED_TEMPLATE_NAME="gcp-development"
PROTECTED_WORKSPACE_NAME="gcp-dev"
# Hard limit enforced by Coder for template names (keep workspaces in the same budget).
ACCEPTANCE_NAME_MAX_LEN=32

# Dogfood infra (unchanged broker/IAM).
DOGFOOD_PROJECT_ID="${DOGFOOD_PROJECT_ID:-after-certainty}"
DOGFOOD_WORKSPACE_SA="${DOGFOOD_WORKSPACE_SA:-pade-coder-workspace@after-certainty.iam.gserviceaccount.com}"
DOGFOOD_BROKER_ENDPOINT="${DOGFOOD_BROKER_ENDPOINT:-https://pade-broker-754719312452.us-central1.run.app}"

EXPECTED_PROFILE_SHA256="d7500e073999c659779e5234edb48b16de4ceddf2ca8903fce88d95e0b6fb214"
EXPECTED_SESSION_SHA256="2e4d0b1153f8075cf1f993d35de4dfcbe6acea9d69bf0004f4c56fc0bc0ab9df"

EXPECTED_PADE_VERSION="v0.4.2"
EXPECTED_RC_VERSION="v0.6.3"
EXPECTED_RC_PADE_VERSION="v0.1.0"
EXPECTED_GO_VERSION="go1.27.4"

SYNC_VERIFY="after-certainty-rc-trusted-bindings"
SYNC_BIND="after-certainty-rc-pade-bindings"

# Optional: override coder binary for tests (mock CLI).
CODER_BIN="${CODER_BIN:-coder}"

# GNU timeout (macOS may ship as gtimeout via coreutils).
if [[ -z "${TIMEOUT_BIN:-}" ]]; then
  if command -v timeout >/dev/null 2>&1; then
    TIMEOUT_BIN="$(command -v timeout)"
  elif command -v gtimeout >/dev/null 2>&1; then
    TIMEOUT_BIN="$(command -v gtimeout)"
  else
    TIMEOUT_BIN=""
  fi
fi

say() { printf 'exp003-harness: %s\n' "$*"; }
warn() { printf 'exp003-harness: WARN: %s\n' "$*" >&2; }
die() { printf 'exp003-harness: ERROR: %s\n' "$*" >&2; exit 1; }

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

coder_cmd() {
  "$CODER_BIN" "$@"
}

# Bounded invocation of the coder *binary* (not the coder_cmd function).
# Usage: coder_timeout <seconds> <coder-args...>
coder_timeout() {
  local secs="$1"
  shift
  [[ -n "$TIMEOUT_BIN" ]] || die "GNU timeout/gtimeout required for bounded coder invocations"
  "$TIMEOUT_BIN" "$secs" "$CODER_BIN" "$@"
}

# Allocate a per-run directory tree so concurrent harnesses cannot clobber
# each other's ownership manifest, stage, or tmp paths.
# Always binds STAGE/TMP/OWNED_REGISTRY to RUN_DIR (overwrites shared defaults).
# Exports paths so variant subprocesses inherit them.
# OWNED_ACQUIRED=1 only after exclusive RUN_DIR creation succeeds.
OWNED_ACQUIRED="${OWNED_ACQUIRED:-0}"

init_run_isolation() {
  local stamp rand
  stamp="$(date -u +%Y%m%d%H%M%S)"
  rand="$(python3 -c 'import secrets; print(secrets.token_hex(4))')"
  RUN_ID="${RUN_ID:-${stamp}-${rand}}"
  RUN_DIR="${RUN_DIR:-$RUNS_ROOT/$RUN_ID}"
  STAGE_ROOT="$RUN_DIR/stage"
  TMP_ROOT="$RUN_DIR/tmp"
  OWNED_REGISTRY="$RUN_DIR/owned-resources.env"
  EVIDENCE_BUF="$RUN_DIR/RUN.buf.md"
  export RUN_ID RUN_DIR STAGE_ROOT TMP_ROOT OWNED_REGISTRY EVIDENCE_BUF EVIDENCE_DIR RUNS_ROOT
  export CODER_BIN TIMEOUT_BIN
  mkdir -p "$RUNS_ROOT" "$EVIDENCE_DIR"
  # Exclusive acquisition: mkdir fails if RUN_DIR already exists (no -p).
  if ! mkdir "$RUN_DIR" 2>/dev/null; then
    die "run directory already exists at $RUN_DIR; refusing to reuse (exclusive acquisition)"
  fi
  mkdir -p "$STAGE_ROOT" "$TMP_ROOT"
  if [[ -f "$OWNED_REGISTRY" ]]; then
    die "owned registry already exists at $OWNED_REGISTRY; refusing to reuse"
  fi
  OWNED_ACQUIRED=1
  export OWNED_ACQUIRED
  say "run isolation: RUN_ID=$RUN_ID dir=$RUN_DIR (acquired)"
}

# Default dirs for library unit tests that skip init_run_isolation.
STAGE_ROOT="${STAGE_ROOT:-$HARNESS_DIR/.stage}"
TMP_ROOT="${TMP_ROOT:-$HARNESS_DIR/.tmp}"
OWNED_REGISTRY="${OWNED_REGISTRY:-$EXP003_DIR/owned-resources.env}"
mkdir -p "$STAGE_ROOT" "$TMP_ROOT" "$EVIDENCE_DIR" "$RUNS_ROOT"
