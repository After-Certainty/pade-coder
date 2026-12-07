#!/usr/bin/env bash
# Sanitized evidence capture for Experiment 003 final acceptance.
set -euo pipefail

# shellcheck source=coder.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/coder.sh"

EVIDENCE_RUN_MD="${EVIDENCE_RUN_MD:-$EVIDENCE_DIR/RUN.md}"
# Keep the buffer under evidence/ so cleanup of harness/.tmp cannot wipe it.
EVIDENCE_BUF="${EVIDENCE_BUF:-$EVIDENCE_DIR/.RUN.buf.md}"

evidence_init() {
  local tpl ws
  tpl="$(owned_get ACCEPTANCE_TEMPLATE_NAME 2>/dev/null || true)"
  ws="$(owned_get ACCEPTANCE_WORKSPACE 2>/dev/null || true)"
  mkdir -p "$EVIDENCE_DIR"
  cat >"$EVIDENCE_BUF" <<EOF
# Experiment 003 Final Live Acceptance — Evidence

- UTC start: $(date -u +%Y-%m-%dT%H:%M:%SZ)
- Host: local Mac harness via authenticated Coder CLI
- Run ID: \`${RUN_ID:-unknown}\` (isolated \`runs/\` paths)
- Acceptance template: \`${tpl:-pending-allocation}\` (per-run unique; \`gcp-development\` untouched)
- Acceptance workspace: \`${ws:-pending-allocation}\` (per-run unique; \`gcp-dev\` untouched)
- Template ID: \`$(owned_get ACCEPTANCE_TEMPLATE_ID 2>/dev/null || true)\`
- Workspace ID: \`$(owned_get ACCEPTANCE_WORKSPACE_ID 2>/dev/null || true)\`
- Owner user ID: \`$(owned_get OWNER_USER_ID 2>/dev/null || true)\`
- Protected workspace: \`gcp-dev\` must remain untouched

## Component pins (expected)

| Component | Pin |
|---|---|
| Registry PADE module | \`1.0.0\` |
| PADE Consumer | \`$EXPECTED_PADE_VERSION\` |
| rc-cli | \`$EXPECTED_RC_VERSION\` |
| rc-pade | \`$EXPECTED_RC_PADE_VERSION\` |
| Go (verifier) | \`$EXPECTED_GO_VERSION\` |
| Profile digest | \`$EXPECTED_PROFILE_SHA256\` |
| DevelopmentSession digest | \`$EXPECTED_SESSION_SHA256\` |

## Gate results

EOF
}

evidence_section() {
  local title="$1"
  printf '\n### %s\n\n' "$title" >>"$EVIDENCE_BUF"
}

evidence_note() {
  printf '%s\n' "$*" >>"$EVIDENCE_BUF"
}

evidence_code() {
  printf '\n```text\n%s\n```\n\n' "$*" >>"$EVIDENCE_BUF"
}

sanitize_text() {
  # Read input first — a heredoc must not steal stdin from piped callers.
  local text
  if [[ $# -gt 0 ]]; then
    text="$*"
  else
    text="$(cat)"
  fi
  # Drop likely secrets / tokens / JWTs / Authorization headers.
  PADE_SANITIZE_TEXT="$text" python3 - <<'PY'
import os, re, sys
text = os.environ.get("PADE_SANITIZE_TEXT", "")
text = re.sub(r'(?i)(authorization:\s*bearer\s+)\S+', r'\1[REDACTED]', text)
text = re.sub(r'(?i)(GITHUB_TOKEN|GH_TOKEN|CODER_SESSION_TOKEN)\s*=\s*\S+', r'\1=[REDACTED]', text)
text = re.sub(r'eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}', '[REDACTED_JWT]', text)
text = re.sub(r'gh[pousr]_[A-Za-z0-9]{20,}', '[REDACTED_GH_TOKEN]', text)
text = re.sub(r'(?i)-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----', '[REDACTED_PRIVATE_KEY]', text)
sys.stdout.write(text)
PY
}

evidence_capture_remote() {
  local ws="$1"
  local label="$2"
  local remote_cmd="$3"
  local out
  out="$(ssh_remote "$ws" "$remote_cmd" 2>&1 || true)"
  out="$(printf '%s\n' "$out" | sanitize_text)"
  evidence_section "$label"
  evidence_code "$out"
}

evidence_finalize() {
  local status="$1"
  local ws="${2:-}"
  local tpl
  tpl="$(owned_get ACCEPTANCE_TEMPLATE_NAME 2>/dev/null || true)"
  mkdir -p "$EVIDENCE_DIR"
  [[ -f "$EVIDENCE_BUF" ]] || evidence_init
  {
    printf '\n## Cleanup\n\n'
    printf -- '- Harness status: **%s**\n' "$status"
    printf -- '- UTC end: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    if [[ -n "$ws" ]]; then
      printf -- '- Acceptance workspace under test: `%s`\n' "$ws"
    fi
    if [[ -n "$tpl" ]]; then
      printf -- '- Acceptance template under test: `%s`\n' "$tpl"
    fi
    printf -- '- Cleanup result: `%s`\n' "${CLEANUP_RESULT:-not_run}"
    if [[ -n "${CLEANUP_DETAIL:-}" ]]; then
      printf -- '- Cleanup detail: `%s`\n' "$CLEANUP_DETAIL"
    fi
    if [[ "${CLEANUP_RESULT:-}" == "ok" || "${CLEANUP_RESULT:-}" == "ok_noop" ]]; then
      printf -- '- Ownership manifest: cleared after verified deletion\n'
    else
      printf -- '- Ownership manifest: retained at `owned-resources.env` for safe retry when cleanup is unverified\n'
    fi
    printf -- '- Protected resources: `gcp-dev` / `gcp-development` were never targeted by harness cleanup or mutation.\n'
  } >>"$EVIDENCE_BUF"
  cp "$EVIDENCE_BUF" "$EVIDENCE_RUN_MD"
  rm -f "$EVIDENCE_BUF"
  say "wrote sanitized evidence: $EVIDENCE_RUN_MD"
}
