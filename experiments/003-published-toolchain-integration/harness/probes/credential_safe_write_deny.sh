#!/usr/bin/env bash
# Credential-safe GitHub write denial probe (broker HTTP 403; child not run).
#
# Never performs an actual GitHub write. Requires the released PADE v0.4.2
# broker resolve-denied diagnostic with http 403 — not a loose digit match.
set -euo pipefail

die() { echo "credential_safe_write_deny: $*" >&2; exit 1; }

SESSION="${PADE_SESSION:-$HOME/.config/pade/rc-downstream/development-session.yaml}"
BINDINGS="${PADE_BINDINGS:-$HOME/.config/pade/coder-bindings.yaml}"

command -v pade >/dev/null || die "pade missing"
test -f "$SESSION" || die "DevelopmentSession missing: $SESSION"
test -f "$BINDINGS" || die "bindings missing: $BINDINGS"
grep -q 'github.repo.write' "$BINDINGS" || die "write capability not locally bound (configured ≠ allowed)"

pade_v="$(pade --version)"
[[ "$pade_v" == "pade version v0.4.2 ("* ]] || die "expected PADE v0.4.2, got: $pade_v"

umask 077
WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/exp003-write.XXXXXX")"
chmod 0700 "$WORKDIR"
MARKER="$WORKDIR/child-ran"
cleanup() { rm -rf "$WORKDIR"; }
trap cleanup EXIT INT TERM

set +e
# Capture stderr for classification only; never print raw provider output.
err="$(
  env -u GITHUB_TOKEN -u GH_TOKEN \
    pade exec -f "$SESSION" --bindings "$BINDINGS" \
      --capability github.repo.write --quiet -- \
      bash -eu -c 'touch "$1"; echo WRITE_CHILD_RAN; exit 0' bash "$MARKER" \
    2>&1
)"
rc=$?
set -e

child_ran=0
if [[ -e "$MARKER" ]]; then
  child_ran=1
fi

echo "WRITE_EXIT:$rc"
echo "WRITE_CHILD:$([[ "$child_ran" -eq 0 ]] && echo not_run || echo ran)"

# Sanitize for classification only (never emit).
safe_err="$(
  printf '%s\n' "$err" | python3 -c '
import re,sys
t=sys.stdin.read()
t=re.sub(r"(?i)(authorization:\s*bearer\s+)\S+", r"\1[REDACTED]", t)
t=re.sub(r"eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+", "[REDACTED_JWT]", t)
t=re.sub(r"gh[pousr]_[A-Za-z0-9]{10,}", "[REDACTED_GH_TOKEN]", t)
print(t)
'
)"

[[ "$rc" -ne 0 ]] || die "write capability unexpectedly succeeded"
[[ "$child_ran" -eq 0 ]] || die "write child ran despite broker denial"

# Reject unrelated failures (401/500/transport/unbound) as a passing denial.
if printf '%s\n' "$safe_err" | grep -Eqi '401|unauthorized|unauthenticated'; then
  die "broker returned 401/unauthenticated — not an authorization denial (403)"
fi
if printf '%s\n' "$safe_err" | grep -Eqi '\b500\b|internal server|connection refused|timed out|Could not resolve'; then
  die "transport or server error — not an authorization denial (403)"
fi
if printf '%s\n' "$safe_err" | grep -Eqi 'not bound|unbound|no binding|capability .* not (found|configured|bound)|has no local binding'; then
  die "capability unbound locally — not a broker authorization denial"
fi

# Require the released PADE v0.4.2 diagnostic shape (not a bare "403" digit).
# Observed live: capability "github.repo.write": resolve failed: broker resolve denied (http 403)
if ! printf '%s\n' "$safe_err" | grep -Eq \
  'resolve failed: broker resolve denied \(http 403\)'; then
  die "expected PADE broker resolve denied (http 403) diagnostic"
fi

echo "DENY_CLASS:PADE_BROKER_RESOLVE_DENIED_HTTP_403"
echo "CREDENTIAL_SAFE_WRITE_DENY_OK"
