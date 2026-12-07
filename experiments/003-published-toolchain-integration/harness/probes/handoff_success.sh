#!/usr/bin/env bash
# Remote probe: successful Exp016 verify + bind artifacts and digests.
set -euo pipefail

die() { echo "handoff_success: $*" >&2; exit 1; }

EXPECTED_PROFILE_SHA256="d7500e073999c659779e5234edb48b16de4ceddf2ca8903fce88d95e0b6fb214"
EXPECTED_SESSION_SHA256="2e4d0b1153f8075cf1f993d35de4dfcbe6acea9d69bf0004f4c56fc0bc0ab9df"

DOWNSTREAM="$HOME/.config/pade/rc-downstream"
LOG_DIR="$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs"
BINDINGS="${PADE_BINDINGS:-$HOME/.config/pade/coder-bindings.yaml}"

test -f "$LOG_DIR/verify.ok" || die "verify.ok missing"
test -f "$LOG_DIR/handoff.ok" || die "handoff.ok missing"
test -f "$DOWNSTREAM/verified-profile.yaml" || die "verified-profile.yaml missing"
test -f "$DOWNSTREAM/development-session.yaml" || die "development-session.yaml missing"
test -f "$BINDINGS" || die "bindings missing"

# No private signing key in success path.
test ! -e "$DOWNSTREAM/signer.key" || die "signer.key must not be present"
test ! -e "$DOWNSTREAM/handoff/signer.key" || die "handoff/signer.key must not be present"

profile_sha="$(sha256sum "$DOWNSTREAM/verified-profile.yaml" | awk '{print $1}')"
session_sha="$(sha256sum "$DOWNSTREAM/development-session.yaml" | awk '{print $1}')"
echo "profile_sha256=$profile_sha"
echo "session_sha256=$session_sha"

[[ "$profile_sha" == "$EXPECTED_PROFILE_SHA256" ]] \
  || die "profile digest mismatch want=$EXPECTED_PROFILE_SHA256 got=$profile_sha"
[[ "$session_sha" == "$EXPECTED_SESSION_SHA256" ]] \
  || die "session digest mismatch want=$EXPECTED_SESSION_SHA256 got=$session_sha"

grep -q 'github.repo.read' "$BINDINGS" || die "github.repo.read not bound"
grep -q 'github.repo.write' "$BINDINGS" || die "github.repo.write not bound"
grep -q 'provider: broker' "$BINDINGS" || die "broker provider missing"

# Independent signed-handoff verification markers.
grep -Eq 'complete_verify_only|verify' "$LOG_DIR/run.log" || true
if grep -Eq 'untrusted_handoff|sync_complete_skipped_after_failure' "$LOG_DIR/run.log"; then
  die "success path contains failure markers"
fi

echo "HANDOFF_SUCCESS_OK"
