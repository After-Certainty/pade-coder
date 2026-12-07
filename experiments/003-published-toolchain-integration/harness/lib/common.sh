#!/usr/bin/env bash
# Shared paths and constants for Experiment 003 final acceptance harness.
set -euo pipefail

HARNESS_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HARNESS_DIR="$(cd "$HARNESS_LIB_DIR/.." && pwd)"
EXP003_DIR="$(cd "$HARNESS_DIR/.." && pwd)"
REPO_ROOT="$(cd "$EXP003_DIR/../.." && pwd)"

TEMPLATE_SRC="${TEMPLATE_SRC:-$REPO_ROOT/templates/gcp-development}"
STAGE_ROOT="${STAGE_ROOT:-$HARNESS_DIR/.stage}"
TMP_ROOT="${TMP_ROOT:-$HARNESS_DIR/.tmp}"
EVIDENCE_DIR="${EVIDENCE_DIR:-$EXP003_DIR/evidence}"
OWNED_REGISTRY="${OWNED_REGISTRY:-$EXP003_DIR/owned-resources.env}"

ACCEPTANCE_TEMPLATE_NAME="${ACCEPTANCE_TEMPLATE_NAME:-gcp-acceptance}"
PROTECTED_TEMPLATE_NAME="gcp-development"
PROTECTED_WORKSPACE_NAME="gcp-dev"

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

BINDINGS_PATH_DEFAULT="\$HOME/.config/pade/coder-bindings.yaml"
RC_DOWNSTREAM="\$HOME/.config/pade/rc-downstream"
VERIFY_LOG_DIR="\$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs"

say() { printf 'exp003-harness: %s\n' "$*"; }
warn() { printf 'exp003-harness: WARN: %s\n' "$*" >&2; }
die() { printf 'exp003-harness: ERROR: %s\n' "$*" >&2; exit 1; }

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

mkdir -p "$STAGE_ROOT" "$TMP_ROOT" "$EVIDENCE_DIR"
