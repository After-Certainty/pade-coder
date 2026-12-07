#!/usr/bin/env bash
# Remote probe: cryptographic verify rejection fail-closed state.
#
# Requires the signature-mismatch diagnostic (not a generic verifier failure),
# withheld sync completion, boot correlation via nonce mtime, and an unbound
# previously-authorized capability check with the actual local-binding diagnostic.
set -euo pipefail

die() { echo "verify_failure: $*" >&2; exit 1; }

DOWNSTREAM="$HOME/.config/pade/rc-downstream"
LOG_DIR="$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs"
BINDINGS="${PADE_BINDINGS:-$HOME/.config/pade/coder-bindings.yaml}"
NONCE_FILE="${EXP003_BOOT_NONCE_FILE:-$LOG_DIR/exp003-boot.nonce}"

test -f "$LOG_DIR/run.log" || die "verify run.log missing"

# Signature-specific diagnostic observed in historical RUN.md — not any
# untrusted_handoff failure (invalid bundle / other verifier errors differ).
grep -Eq 'evidence_untrusted: signature does not match configured trusted public key' "$LOG_DIR/run.log" \
  || die "missing signature-mismatch diagnostic (evidence_untrusted signature does not match)"

grep -Eq 'STOP: untrusted_handoff verification_failed' "$LOG_DIR/run.log" \
  || die "missing untrusted_handoff verification_failed diagnostic (crypto rejection)"

grep -Eq 'sync_complete_skipped_after_failure' "$LOG_DIR/run.log" \
  || die "missing sync_complete_skipped_after_failure marker"

# Boot correlation: optional nonce written after the corrupt-sig update's agent
# became reachable; run.log must be newer than that nonce (same boot).
if [[ -f "$NONCE_FILE" ]]; then
  if command -v stat >/dev/null 2>&1; then
    log_m="$(stat -c %Y "$LOG_DIR/run.log" 2>/dev/null || stat -f %m "$LOG_DIR/run.log" 2>/dev/null || true)"
    nonce_m="$(stat -c %Y "$NONCE_FILE" 2>/dev/null || stat -f %m "$NONCE_FILE" 2>/dev/null || true)"
    if [[ -n "$log_m" && -n "$nonce_m" && "$log_m" =~ ^[0-9]+$ && "$nonce_m" =~ ^[0-9]+$ ]]; then
      # Allow small skew: log may be updated as verify runs after nonce write.
      if (( log_m + 5 < nonce_m )); then
        die "run.log mtime older than boot nonce; refusing stale crypto markers"
      fi
    fi
  fi
fi

# Prefer evidence that this is a recent boot log: mtime within last 30m.
if command -v stat >/dev/null 2>&1; then
  mtime="$(stat -c %Y "$LOG_DIR/run.log" 2>/dev/null || stat -f %m "$LOG_DIR/run.log" 2>/dev/null || true)"
  now="$(date +%s)"
  if [[ -n "$mtime" && "$mtime" =~ ^[0-9]+$ ]]; then
    age=$((now - mtime))
    if (( age > 1800 )); then
      die "run.log mtime too old (${age}s); refusing stale crypto markers"
    fi
  fi
fi

test ! -e "$LOG_DIR/verify.ok" || die "verify.ok must be absent after crypto rejection"
test ! -e "$LOG_DIR/handoff.ok" || die "handoff.ok must be absent after crypto rejection"
test ! -e "$DOWNSTREAM/verified-profile.yaml" || die "verified-profile.yaml must be absent"
test ! -e "$DOWNSTREAM/development-session.yaml" || die "development-session.yaml must be absent"

test -f "$BINDINGS" || die "bindings file missing"
# Require an actually empty capability map (not merely absence of two names).
python3 - "$BINDINGS" <<'PY' || die "bindings not an empty capability map"
import sys, re
text = open(sys.argv[1], encoding="utf-8").read()
if "capabilities: {}" not in text and "capabilities:{}" not in text:
    if not re.search(r"(?ms)capabilities:\s*\{\s*\}", text):
        raise SystemExit(1)
body = text.split("capabilities:", 1)[-1] if "capabilities:" in text else text
if re.search(r"(?m)^\s+[A-Za-z0-9._-]+:", body) and "capabilities: {}" not in text and "capabilities:{}" not in text:
    if not re.search(r"(?ms)capabilities:\s*\{\s*\}", text):
        raise SystemExit(1)
PY

# Unbound check is mandatory (do not skip if pade missing).
command -v pade >/dev/null || die "pade missing; cannot assert unbound capability"
umask 077
tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/exp003-unbound.XXXXXX")"
trap 'rm -rf "$tmpdir"' EXIT
cat >"$tmpdir/session.yaml" <<'EOF'
apiVersion: pade.local/v1alpha1
kind: DevelopmentSession
metadata:
  name: exp003-unbound-check
spec:
  capabilities:
    github.repo.read:
      access: read
      required: true
EOF
# Validate the separate manifest before using it for unbound assertion.
pade validate -f "$tmpdir/session.yaml" >/dev/null \
  || die "unbound-check DevelopmentSession failed pade validate"

set +e
unbound_err="$(
  env -u GITHUB_TOKEN -u GH_TOKEN \
    pade exec -f "$tmpdir/session.yaml" --bindings "$BINDINGS" \
      --capability github.repo.read --quiet -- \
      bash -eu -c 'echo UNBOUND_CHILD_RAN; exit 0' 2>&1
)"
unbound_rc=$?
set -e
[[ "$unbound_rc" -ne 0 ]] || die "previously authorized capability unexpectedly resolved"
printf '%s\n' "$unbound_err" | grep -q 'UNBOUND_CHILD_RAN' \
  && die "unbound capability child ran"
# Require the actual local unbound diagnostic (PADE v0.4.2).
printf '%s\n' "$unbound_err" | grep -Eq 'has no local binding' \
  || die "expected PADE 'has no local binding' diagnostic for unbound capability"
echo "UNBOUND_CAPABILITY_REJECTED"

echo "VERIFY_FAILURE_OK"
echo "--- run.log excerpt ---"
grep -E 'evidence_untrusted: signature|STOP: untrusted_handoff|sync_complete_skipped' "$LOG_DIR/run.log" | tail -20 || true
