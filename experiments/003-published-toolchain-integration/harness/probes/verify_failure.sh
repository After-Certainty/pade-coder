#!/usr/bin/env bash
# Remote probe: cryptographic verify rejection fail-closed state.
set -euo pipefail

die() { echo "verify_failure: $*" >&2; exit 1; }

DOWNSTREAM="$HOME/.config/pade/rc-downstream"
LOG_DIR="$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs"
BINDINGS="${PADE_BINDINGS:-$HOME/.config/pade/coder-bindings.yaml}"

test -f "$LOG_DIR/run.log" || die "verify run.log missing"
grep -Eq 'STOP: untrusted_handoff verification_failed|sync_complete_skipped_after_failure' "$LOG_DIR/run.log" \
  || die "missing crypto/fail-closed markers in run.log"

test ! -e "$LOG_DIR/verify.ok" || die "verify.ok must be absent after crypto rejection"
test ! -e "$LOG_DIR/handoff.ok" || die "handoff.ok must be absent after crypto rejection"
test ! -e "$DOWNSTREAM/verified-profile.yaml" || die "verified-profile.yaml must be absent"
test ! -e "$DOWNSTREAM/development-session.yaml" || die "development-session.yaml must be absent"

test -f "$BINDINGS" || die "bindings file missing"
if grep -Eq 'github\.repo\.(read|write):' "$BINDINGS"; then
  die "stale capabilities remain after verify failure"
fi
grep -q 'capabilities: {}' "$BINDINGS" || grep -q 'capabilities:{}' "$BINDINGS" \
  || die "bindings not cleared to empty"

# Capabilities must not resolve.
if command -v pade >/dev/null 2>&1 && [[ -f "$DOWNSTREAM/development-session.yaml" ]]; then
  die "session unexpectedly present for capability resolve check"
fi

echo "VERIFY_FAILURE_OK"
# Emit sanitized log excerpt for evidence (no secrets expected here).
echo "--- run.log excerpt ---"
grep -E 'STOP:|sync_complete_skipped|untrusted_handoff|verification_failed' "$LOG_DIR/run.log" | tail -20 || true
