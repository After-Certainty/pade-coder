#!/usr/bin/env bash
# Remote probe: cryptographic verify rejection fail-closed state.
#
# Requires the signature/untrusted-handoff diagnostic AND withheld sync
# completion — not the generic sync_complete_skipped_after_failure marker alone.
set -euo pipefail

die() { echo "verify_failure: $*" >&2; exit 1; }

DOWNSTREAM="$HOME/.config/pade/rc-downstream"
LOG_DIR="$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs"
BINDINGS="${PADE_BINDINGS:-$HOME/.config/pade/coder-bindings.yaml}"

test -f "$LOG_DIR/run.log" || die "verify run.log missing"

# Require the cryptographic/untrusted handoff diagnostic specifically.
grep -Eq 'STOP: untrusted_handoff verification_failed' "$LOG_DIR/run.log" \
  || die "missing untrusted_handoff verification_failed diagnostic (crypto rejection)"

# Also require withheld sync completion (fail-closed orchestration).
grep -Eq 'sync_complete_skipped_after_failure' "$LOG_DIR/run.log" \
  || die "missing sync_complete_skipped_after_failure marker"

# Prefer evidence that this is the current boot's log: mtime within last 2h.
if command -v stat >/dev/null 2>&1; then
  # Linux stat -c %Y; ignore failure on other platforms.
  mtime="$(stat -c %Y "$LOG_DIR/run.log" 2>/dev/null || true)"
  now="$(date +%s)"
  if [[ -n "$mtime" && "$mtime" =~ ^[0-9]+$ ]]; then
    age=$((now - mtime))
    if (( age > 7200 )); then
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
# Fail if any capability key appears under capabilities:
if re.search(r"(?m)^\s{2,}[A-Za-z0-9._-]+:\s*$", text.split("capabilities:", 1)[-1] if "capabilities:" in text else text):
    # Heuristic: indented keys after capabilities: indicate entries.
    body = text.split("capabilities:", 1)[-1]
    if re.search(r"(?m)^\s+[A-Za-z0-9._-]+:", body) and "capabilities: {}" not in text and "capabilities:{}" not in text:
        raise SystemExit(1)
if "capabilities: {}" not in text and "capabilities:{}" not in text:
    # Also accept multi-line empty map: capabilities:\n{} or capabilities:\n  {}
    if not re.search(r"(?ms)capabilities:\s*\{\s*\}", text):
        raise SystemExit(1)
PY

# Previously authorized capability must not resolve: use a separate minimal
# DevelopmentSession so we do not depend on the absent RC-generated session.
if command -v pade >/dev/null 2>&1; then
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
  set +e
  unbound_out="$(
    env -u GITHUB_TOKEN -u GH_TOKEN \
      pade exec -f "$tmpdir/session.yaml" --bindings "$BINDINGS" \
        --capability github.repo.read --quiet -- \
        bash -eu -c 'echo UNBOUND_CHILD_RAN; exit 0' 2>&1
  )"
  unbound_rc=$?
  set -e
  [[ "$unbound_rc" -ne 0 ]] || die "previously authorized capability unexpectedly resolved"
  printf '%s\n' "$unbound_out" | grep -q 'UNBOUND_CHILD_RAN' \
    && die "unbound capability child ran"
  echo "UNBOUND_CAPABILITY_REJECTED"
fi

echo "VERIFY_FAILURE_OK"
echo "--- run.log excerpt ---"
grep -E 'STOP: untrusted_handoff|sync_complete_skipped|verification_failed' "$LOG_DIR/run.log" | tail -20 || true
