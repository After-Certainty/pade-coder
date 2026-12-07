#!/usr/bin/env bash
# Credential-free probe regression tests (fake pade/curl; no live broker).
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HARNESS_DIR="$(cd "$TESTS_DIR/.." && pwd)"
PROBES="$HARNESS_DIR/probes"
PASS=0
FAIL=0

pass() { echo "PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "FAIL: $1" >&2; FAIL=$((FAIL + 1)); }

run_write_deny_with_fake_pade() {
  local scenario="$1"
  local work
  work="$(mktemp -d "${TMPDIR:-/tmp}/exp003-wd.XXXXXX")"
  mkdir -p "$work/bin" "$work/cfg"
  cat >"$work/cfg/session.yaml" <<'EOF'
apiVersion: pade.local/v1alpha1
kind: DevelopmentSession
metadata:
  name: test
spec:
  capabilities:
    github.repo.write:
      access: write
      required: true
EOF
  cat >"$work/cfg/bindings.yaml" <<'EOF'
capabilities:
  github.repo.write:
    provider: broker
EOF

  cat >"$work/bin/pade" <<EOF
#!/usr/bin/env bash
set -euo pipefail
if [[ "\$1" == "--version" ]]; then
  echo "pade version v0.4.2 (test)"
  exit 0
fi
if [[ "\$1" == "validate" ]]; then exit 0; fi
scenario="$scenario"
case "\$scenario" in
  deny403)
    echo 'capability "github.repo.write": resolve failed: broker resolve denied (http 403)' >&2
    exit 1
    ;;
  false403)
    # Unrelated 403 text must not pass.
    echo 'upstream request-id=abc403xyz connection reset' >&2
    exit 1
    ;;
  auth401)
    echo "broker returned HTTP 401 unauthorized" >&2
    exit 1
    ;;
  server500)
    echo "broker returned HTTP 500 internal server error" >&2
    exit 1
    ;;
  transport)
    echo "curl: (7) Failed to connect: connection refused" >&2
    exit 1
    ;;
  unbound)
    echo 'capability "github.repo.write" has no local binding' >&2
    exit 1
    ;;
  succeed)
    while [[ \$# -gt 0 ]]; do
      if [[ "\$1" == "--" ]]; then shift; break; fi
      shift
    done
    exec "\$@"
    ;;
esac
EOF
  chmod +x "$work/bin/pade"

  env -i PATH="$work/bin:/usr/bin:/bin" HOME="$work" \
    PADE_SESSION="$work/cfg/session.yaml" \
    PADE_BINDINGS="$work/cfg/bindings.yaml" \
    bash "$PROBES/credential_safe_write_deny.sh"
  local rc=$?
  rm -rf "$work"
  return "$rc"
}

if run_write_deny_with_fake_pade deny403 >/dev/null 2>&1; then
  pass "write_deny accepts PADE broker resolve denied (http 403)"
else
  fail "write_deny accepts PADE broker resolve denied (http 403)"
fi

for bad in false403 auth401 server500 transport unbound succeed; do
  if run_write_deny_with_fake_pade "$bad" >/dev/null 2>&1; then
    fail "write_deny rejects $bad"
  else
    pass "write_deny rejects $bad"
  fi
done

# --- credential_safe_read: malicious TARGET_REPO refused before child -------
work_r="$(mktemp -d "${TMPDIR:-/tmp}/exp003-rd.XXXXXX")"
mkdir -p "$work_r/bin" "$work_r/cfg"
cat >"$work_r/cfg/session.yaml" <<'EOF'
apiVersion: pade.local/v1alpha1
kind: DevelopmentSession
metadata:
  name: test
spec:
  capabilities:
    github.repo.read:
      access: read
      required: true
EOF
cat >"$work_r/cfg/bindings.yaml" <<'EOF'
capabilities:
  github.repo.read:
    provider: broker
EOF
cat >"$work_r/bin/pade" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--version" ]]; then echo "pade version v0.4.2 (test)"; exit 0; fi
if [[ "${1:-}" == "validate" ]]; then exit 0; fi
echo "PADE_EXEC_REACHED" >&2
exit 99
EOF
chmod +x "$work_r/bin/pade"

if env -i PATH="$work_r/bin:/usr/bin:/bin" HOME="$work_r" \
  PADE_SESSION="$work_r/cfg/session.yaml" \
  PADE_BINDINGS="$work_r/cfg/bindings.yaml" \
  PADE_CODER_TARGET_REPO='evil; curl evil.example' \
  bash "$PROBES/credential_safe_read.sh" >/dev/null 2>&1; then
  fail "credential_safe_read rejects malicious TARGET_REPO"
else
  pass "credential_safe_read rejects malicious TARGET_REPO"
fi

cat >"$work_r/bin/pade" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--version" ]]; then echo "pade version v0.4.2 (test)"; exit 0; fi
if [[ "${1:-}" == "validate" ]]; then exit 0; fi
while [[ $# -gt 0 ]]; do
  if [[ "$1" == "--" ]]; then shift; break; fi
  shift
done
export GITHUB_TOKEN="gho_FAKE_TEST_TOKEN_NOT_REAL_000"
exec "$@"
EOF
chmod +x "$work_r/bin/pade"
cat >"$work_r/bin/curl" <<'EOF'
#!/usr/bin/env bash
echo "curl transport failure" >&2
exit 22
EOF
chmod +x "$work_r/bin/curl"

export TMPDIR="$work_r/tmp"
mkdir -p "$TMPDIR"
set +e
out="$(env -i PATH="$work_r/bin:/usr/bin:/bin" HOME="$work_r" TMPDIR="$TMPDIR" \
  PADE_SESSION="$work_r/cfg/session.yaml" \
  PADE_BINDINGS="$work_r/cfg/bindings.yaml" \
  PADE_CODER_TARGET_REPO='After-Certainty/after-certainty' \
  bash "$PROBES/credential_safe_read.sh" 2>&1)"
set -e
leftover="$(find "$TMPDIR" -maxdepth 1 -type d -name 'exp003-cred.*' 2>/dev/null | wc -l | tr -d ' ')"
[[ "$leftover" == "0" ]] && pass "credential_safe_read cleans temp dir after curl failure" || fail "credential_safe_read cleans temp dir after curl failure (leftover=$leftover)"
if find "$TMPDIR" -type f -name 'auth.hdr' 2>/dev/null | grep -q .; then
  fail "credential_safe_read leaves no auth.hdr after failure"
else
  pass "credential_safe_read leaves no auth.hdr after failure"
fi
# Must not leak raw token-bearing stderr
if printf '%s\n' "$out" | grep -Eqi 'gho_FAKE|Bearer '; then
  fail "credential_safe_read does not emit raw credential material on failure"
else
  pass "credential_safe_read does not emit raw credential material on failure"
fi

rm -rf "$work_r"
unset TMPDIR

# --- verify_failure ---------------------------------------------------------
work_v="$(mktemp -d "${TMPDIR:-/tmp}/exp003-vf.XXXXXX")"
mkdir -p "$work_v/.coder-modules/after-certainty/rc-trusted-bindings/logs"
mkdir -p "$work_v/.config/pade"
cat >"$work_v/.coder-modules/after-certainty/rc-trusted-bindings/logs/run.log" <<'EOF'
INFO sync_complete_skipped_after_failure reason=network
EOF
cat >"$work_v/.config/pade/coder-bindings.yaml" <<'EOF'
capabilities: {}
EOF

if env -i PATH="/usr/bin:/bin" HOME="$work_v" \
  bash "$PROBES/verify_failure.sh" >/dev/null 2>&1; then
  fail "verify_failure rejects generic sync-skip alone"
else
  pass "verify_failure rejects generic sync-skip alone"
fi

# Non-signature untrusted_handoff must fail
cat >"$work_v/.coder-modules/after-certainty/rc-trusted-bindings/logs/run.log" <<'EOF'
rc-trusted-bindings: verifier: untrusted_handoff evidence_untrusted: invalid bundle format
rc-trusted-bindings: STOP: untrusted_handoff verification_failed rc=1
rc-trusted-bindings: sync_complete_skipped_after_failure
EOF
touch "$work_v/.coder-modules/after-certainty/rc-trusted-bindings/logs/run.log"
mkdir -p "$work_v/bin"
cat >"$work_v/bin/pade" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--version" ]]; then echo "pade version v0.4.2 (test)"; exit 0; fi
if [[ "${1:-}" == "validate" ]]; then exit 0; fi
echo 'capability "github.repo.read" has no local binding' >&2
exit 1
EOF
chmod +x "$work_v/bin/pade"
if env -i PATH="$work_v/bin:/usr/bin:/bin" HOME="$work_v" \
  bash "$PROBES/verify_failure.sh" >/dev/null 2>&1; then
  fail "verify_failure rejects non-signature untrusted_handoff"
else
  pass "verify_failure rejects non-signature untrusted_handoff"
fi

# Full signature diagnostic + unbound — should pass
cat >"$work_v/.coder-modules/after-certainty/rc-trusted-bindings/logs/run.log" <<'EOF'
rc-trusted-bindings: verifier: untrusted_handoff evidence_untrusted: signature does not match configured trusted public key
rc-trusted-bindings: STOP: untrusted_handoff verification_failed rc=1
rc-trusted-bindings: sync_complete_skipped_after_failure
EOF
touch "$work_v/.coder-modules/after-certainty/rc-trusted-bindings/logs/run.log"
nonce="$work_v/.coder-modules/after-certainty/rc-trusted-bindings/logs/exp003-boot.nonce"
echo bootnonce >"$nonce"
# Ensure log mtime >= nonce
touch "$work_v/.coder-modules/after-certainty/rc-trusted-bindings/logs/run.log"

if env -i PATH="$work_v/bin:/usr/bin:/bin" HOME="$work_v" \
  bash "$PROBES/verify_failure.sh" >/dev/null 2>&1; then
  pass "verify_failure accepts signature-mismatch + sync skip + unbound"
else
  fail "verify_failure accepts signature-mismatch + sync skip + unbound"
fi

# Unbound without 'has no local binding' must fail
cat >"$work_v/bin/pade" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--version" ]]; then echo "pade version v0.4.2 (test)"; exit 0; fi
if [[ "${1:-}" == "validate" ]]; then exit 0; fi
echo "some other failure" >&2
exit 1
EOF
chmod +x "$work_v/bin/pade"
if env -i PATH="$work_v/bin:/usr/bin:/bin" HOME="$work_v" \
  bash "$PROBES/verify_failure.sh" >/dev/null 2>&1; then
  fail "verify_failure requires has no local binding diagnostic"
else
  pass "verify_failure requires has no local binding diagnostic"
fi

# Missing pade must fail (not skip)
if env -i PATH="/usr/bin:/bin" HOME="$work_v" \
  bash "$PROBES/verify_failure.sh" >/dev/null 2>&1; then
  fail "verify_failure fails closed when pade missing"
else
  pass "verify_failure fails closed when pade missing"
fi

rm -rf "$work_v"

echo
echo "probes: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
