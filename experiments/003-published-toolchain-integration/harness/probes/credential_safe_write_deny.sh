#!/usr/bin/env bash
# Credential-safe GitHub write denial probe (broker HTTP 403; child not run).
#
# Never performs an actual GitHub write. Asserts broker rejects capability
# resolution with HTTP 403 and that the child command does not execute.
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

MARKER="/tmp/exp003-write-child-ran.$$"
rm -f "$MARKER"

set +e
# Capture stderr for HTTP 403 classification; do not print secrets.
err="$(
  env -u GITHUB_TOKEN -u GH_TOKEN \
    pade exec -f "$SESSION" --bindings "$BINDINGS" \
      --capability github.repo.write --quiet -- \
      bash -eu -c 'touch "'"$MARKER"'"; echo WRITE_CHILD_RAN; exit 0' \
    2>&1
)"
rc=$?
set -e

child_ran=0
if [[ -e "$MARKER" ]]; then
  child_ran=1
fi
rm -f "$MARKER"

echo "WRITE_EXIT:$rc"
echo "WRITE_CHILD:$([[ "$child_ran" -eq 0 ]] && echo not_run || echo ran)"

# Sanitize err for classification only — strip token-like strings before echo.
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

# Expect failure with HTTP 403 and child not run.
[[ "$rc" -ne 0 ]] || die "write capability unexpectedly succeeded"
[[ "$child_ran" -eq 0 ]] || die "write child ran despite broker denial"
printf '%s\n' "$safe_err" | grep -Eq '403|forbidden|denied|unauthorized|broker' \
  || {
    echo "stderr_excerpt:"
    printf '%s\n' "$safe_err" | tail -40
    die "expected HTTP 403 / broker denial markers in stderr"
  }
# Prefer explicit 403 when present.
if printf '%s\n' "$safe_err" | grep -Eq '403'; then
  echo "DENY_CLASS:HTTP_403"
else
  echo "DENY_CLASS:BROKER_DENY"
fi

echo "CREDENTIAL_SAFE_WRITE_DENY_OK"
