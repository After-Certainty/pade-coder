#!/usr/bin/env bash
# Experiment 003 final live acceptance harness (Mac → Coder CLI → GCE).
#
# Provisions an isolated per-run gcp-acceptance-* template/workspace, closes the
# four remaining Exp003 gates, writes sanitized evidence, and cleans up owned
# resources. Never targets gcp-dev or the active gcp-development template.
set -euo pipefail

HARNESS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$HARNESS_DIR/lib/common.sh"
# shellcheck source=lib/coder.sh
source "$HARNESS_DIR/lib/coder.sh"
# shellcheck source=lib/template.sh
source "$HARNESS_DIR/lib/template.sh"
# shellcheck source=lib/wait.sh
source "$HARNESS_DIR/lib/wait.sh"
# shellcheck source=lib/assert.sh
source "$HARNESS_DIR/lib/assert.sh"
# shellcheck source=lib/evidence.sh
source "$HARNESS_DIR/lib/evidence.sh"
# shellcheck source=lib/cleanup.sh
source "$HARNESS_DIR/lib/cleanup.sh"

WS_NAME=""
TEMPLATE_NAME=""
GATE_STATUS="incomplete"
CLEANED=0
SIGNAL_RECEIVED=""
# Cleanup EXIT trap is installed only after exclusive run-dir acquisition.
CLEANUP_TRAP_INSTALLED=0

on_signal() {
  local sig="${1:-INT}"
  SIGNAL_RECEIVED="$sig"
  warn "received SIG${sig}; initiating fail-closed cleanup"
  GATE_STATUS="interrupted"
  # EXIT trap performs evidence finalize + cleanup.
  exit 130
}

on_exit() {
  local rc=$?
  # Prefer signal-driven status when set.
  if [[ -n "$SIGNAL_RECEIVED" && "$GATE_STATUS" != "passed" ]]; then
    GATE_STATUS="interrupted"
  fi
  # Finalize evidence before cleanup so buffers/logs survive teardown.
  if [[ "$GATE_STATUS" != "passed" ]]; then
    evidence_finalize "${GATE_STATUS}-exit_${rc}" "${WS_NAME:-}" || true
  fi
  # Only cleanup when this process acquired its own run isolation.
  if [[ "$CLEANED" -eq 0 && "${OWNED_ACQUIRED:-0}" == "1" ]]; then
    if cleanup_owned; then
      CLEANED=1
    else
      warn "cleanup_owned reported errors; ownership manifest retained"
      # Do not mark CLEANED — leave manifest for retry. Propagate failure.
      if [[ "$rc" -eq 0 ]]; then
        rc=1
      fi
    fi
  fi
  exit "$rc"
}

run_probe() {
  local label="$1"
  local probe="$2"
  say "probe: $label ($probe)"
  local out
  out="$(ssh_script "$WS_NAME" "$HARNESS_DIR/probes/$probe")"
  printf '%s\n' "$out"
  evidence_section "Probe: $label"
  evidence_code "$(printf '%s\n' "$out" | sanitize_text)"
}

say "=== Experiment 003 final live acceptance ==="

# Acquire exclusive run directory BEFORE installing cleanup EXIT trap so a
# rejected reuse cannot mutate another run's manifest.
init_run_isolation
owned_init
trap 'on_signal INT' INT
trap 'on_signal TERM' TERM
trap on_exit EXIT
CLEANUP_TRAP_INSTALLED=1

coder_preflight | tee "$TMP_ROOT/whoami.txt" >/dev/null
owned_record_owner "$(cat "$TMP_ROOT/whoami.txt")"

# Confirm gcp-dev exists and will be left alone (before allocating owned names).
coder_cmd list | tee "$TMP_ROOT/coder-list-before.txt" >/dev/null
grep -q 'gcp-dev' "$TMP_ROOT/coder-list-before.txt" \
  || warn "gcp-dev not listed before harness (still will not create/delete it)"

# Per-run unique names (compact stamp + random; Coder template name <= 32);
# refuse collisions before any mutation.
TEMPLATE_NAME="$(allocate_acceptance_template_name)"
WS_NAME="$(allocate_acceptance_workspace_name)"
register_acceptance_template "$TEMPLATE_NAME"

say "workspace=$WS_NAME template=$TEMPLATE_NAME run=$RUN_ID"
refuse_protected_workspace "$WS_NAME"
refuse_protected_template "$TEMPLATE_NAME"

evidence_init
evidence_section "Preflight"
evidence_code "$(sanitize_text <"$TMP_ROOT/whoami.txt")"
evidence_section "Coder list (before)"
evidence_code "$(sanitize_text <"$TMP_ROOT/coder-list-before.txt")"
evidence_note "- Run ID: \`$RUN_ID\` (isolated paths under \`runs/$RUN_ID/\`)"
evidence_note "- Owned template (collision-checked): \`$TEMPLATE_NAME\`"
evidence_note "- Owned workspace (collision-checked): \`$WS_NAME\`"

# ---------------------------------------------------------------------------
# Gate 1 — Fresh trusted-RC workspace
# ---------------------------------------------------------------------------
say "=== Gate 1: fresh trusted RC workspace ==="
baseline_dir="$("$HARNESS_DIR/variants/stage_baseline.sh" | tail -1)"
# Create-only allocation (templates create), then named baseline version via push
# against the verified owned ID — never upsert an unowned name.
create_acceptance_template "$baseline_dir" "baseline" "Exp003 baseline Exp016 embeds"
create_acceptance_workspace "$WS_NAME" "baseline"

wait_agent_reachable "$WS_NAME" 1800
# Non-blocking SSH during init: we already reached the agent before scripts finish.
evidence_section "Gate 1 — non-blocking SSH"
evidence_note "- Agent SSH reachable while startup scripts may still be running (\`start_blocks_login = false\`)."

wait_verify_bind_success "$WS_NAME" 2400
wait_dev_tools "$WS_NAME" 1800

run_probe "pins" "pins.sh"
run_probe "handoff_success" "handoff_success.sh"
run_probe "tools_available" "tools_available.sh"
assert_bound_read_write_remote "$WS_NAME"

evidence_section "Gate 1 — result"
evidence_note "- **Passed**: fresh workspace with trusted RC from inception; pins; Exact Profile/DevelopmentSession digests; projected broker bindings; SSH/tools available."
say "Gate 1 passed"

# ---------------------------------------------------------------------------
# Gate 4 — Credential-safe probes (on success workspace)
# ---------------------------------------------------------------------------
say "=== Gate 4: credential-safe broker probes ==="
run_probe "credential_safe_read" "credential_safe_read.sh"
run_probe "credential_safe_write_deny" "credential_safe_write_deny.sh"
evidence_section "Gate 4 — result"
evidence_note "- **Passed**: Material-only read fulfillment; write broker denial with child not run; curl -q / HTTPS-only / no redirects / 0600 header file constraints enforced by probes."
say "Gate 4 passed"

# ---------------------------------------------------------------------------
# Gate 2 — Cryptographic rejection + recovery
# ---------------------------------------------------------------------------
say "=== Gate 2: corrupted-signature rejection ==="
corrupt_dir="$("$HARNESS_DIR/variants/stage_corrupt_sig.sh" | tail -1)"
push_acceptance_version "$corrupt_dir" "corrupt-sig" "Exp003 corrupted evidence.sig byte-flip"
update_acceptance_workspace "$WS_NAME" "corrupt-sig"
wait_agent_reachable "$WS_NAME" 1800
# Boot nonce for crypto-gate correlation (probe requires run.log newer than nonce).
BOOT_NONCE="$(python3 -c 'import secrets; print(secrets.token_hex(8))')"
ssh_remote "$WS_NAME" "
  set -e
  d=\"\$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs\"
  mkdir -p \"\$d\"
  printf '%s\n' '$BOOT_NONCE' >\"\$d/exp003-boot.nonce\"
  echo NONCE_OK
" | grep -q NONCE_OK || die "failed to write Gate 2 boot nonce"
wait_verify_failure "$WS_NAME" 2400

run_probe "verify_failure" "verify_failure.sh"
run_probe "tools_available_after_crypto_reject" "tools_available.sh"
assert_empty_bindings_remote "$WS_NAME"

evidence_section "Gate 2 — crypto rejection"
evidence_note "- **Passed**: byte-flipped \`evidence.sig\` rejected; sync complete withheld; stale bindings cleared; verified Profile/DevelopmentSession absent; SSH/tools remain."

say "Gate 2 recovery: restore baseline"
push_acceptance_version "$baseline_dir" "baseline-restore" "Exp003 restore trusted baseline after crypto reject"
update_acceptance_workspace "$WS_NAME" "baseline-restore"
wait_agent_reachable "$WS_NAME" 1800
wait_verify_bind_success "$WS_NAME" 2400
run_probe "handoff_success_after_recovery" "handoff_success.sh"
run_probe "credential_safe_read_after_recovery" "credential_safe_read.sh"

evidence_section "Gate 2 — recovery"
evidence_note "- **Passed**: restored trusted inputs; identical digests; read fulfillment works."
say "Gate 2 passed"

# ---------------------------------------------------------------------------
# Gate 3 — Allowlist vs unsupported demand
# ---------------------------------------------------------------------------
say "=== Gate 3a: allowlist exclusion ==="
allow_dir="$("$HARNESS_DIR/variants/stage_allowlist_read_only.sh" | tail -1)"
push_acceptance_version "$allow_dir" "allowlist-read-only" "Exp003 allowlist excludes write"
update_acceptance_workspace "$WS_NAME" "allowlist-read-only"
wait_agent_reachable "$WS_NAME" 1800
wait_bind_failure_after_verify "$WS_NAME" 2400
assert_bind_stderr_class "$WS_NAME" "allowlist"
assert_empty_bindings_remote "$WS_NAME"
run_probe "tools_available_allowlist" "tools_available.sh"
# Session absence is already required by wait_bind_failure_after_verify
# (marker BIND_FAIL_READY). Do not re-assert via coder_cmd ssh exit status —
# after bind fail-closed, ssh often returns non-zero / empty stdout while
# the workspace is marked incomplete.

evidence_capture_remote "$WS_NAME" "Gate 3a bind script logs" '
  for f in /tmp/coder-script-*.log; do
    [ -f "$f" ] || continue
    grep -q after-certainty-rc-pade-bindings "$f" || continue
    echo "=== $f ==="
    cat "$f"
  done
'
evidence_section "Gate 3a — result"
evidence_note "- **Passed**: verify completed; bind withheld; allowlist stderr class matched; empty bindings; DevelopmentSession absent (wait_bind_failure_after_verify)."
say "=== Gate 3b: unsupported demand ==="
unsup_dir="$("$HARNESS_DIR/variants/stage_unsupported_demand.sh" | tail -1)"
push_acceptance_version "$unsup_dir" "unsupported-demand" "Exp003 unsupported demand empty rules"
update_acceptance_workspace "$WS_NAME" "unsupported-demand"
wait_agent_reachable "$WS_NAME" 1800
wait_bind_failure_after_verify "$WS_NAME" 2400
assert_bind_stderr_class "$WS_NAME" "unsupported"
assert_empty_bindings_remote "$WS_NAME"
run_probe "tools_available_unsupported" "tools_available.sh"

evidence_capture_remote "$WS_NAME" "Gate 3b bind script logs" '
  for f in /tmp/coder-script-*.log; do
    [ -f "$f" ] || continue
    grep -q after-certainty-rc-pade-bindings "$f" || continue
    echo "=== $f ==="
    cat "$f"
  done
'
evidence_section "Gate 3b — result"
evidence_note "- **Passed**: verify completed; bind withheld; unsupported-demand stderr class matched; distinguishable from allowlist and signature rejection."

# Restore baseline once more for broker-deny confirmation on projected path
# (Gate 4 already covered write deny; re-assert after gate 3 mutations).
say "=== Gate 3 close: restore baseline ==="
push_acceptance_version "$baseline_dir" "baseline-final" "Exp003 final baseline restore"
update_acceptance_workspace "$WS_NAME" "baseline-final"
wait_agent_reachable "$WS_NAME" 1800
wait_verify_bind_success "$WS_NAME" 2400
run_probe "handoff_success_final" "handoff_success.sh"
run_probe "credential_safe_write_deny_final" "credential_safe_write_deny.sh"

evidence_section "Gate 3 — overall"
evidence_note "- **Passed**: unsupported required demand, allowlist exclusion, valid allowlisted demand (Gate 1), and broker denial after successful projection (Gate 4 / final restore) are independently distinguishable."
say "Gate 3 passed"

GATE_STATUS="gates_passed"
evidence_section "Overall"
evidence_note "- All four remaining Experiment 003 live acceptance gates **passed**."
evidence_note "- Automated coverage (template \`tests/rc_verify.sh\`, \`tests/run.sh\`) remains distinct from this live evidence."
evidence_note "- Historical \`evidence/RUN.md\` from the 2026-12-07 live run records gate outcomes under the pre-hardening harness; this harness revision strengthens ownership, cleanup, and probe gates for subsequent runs."

# Capture IDs and post-run list before deleting owned resources.
WS_ID_EVIDENCE="$(owned_get ACCEPTANCE_WORKSPACE_ID)"
TPL_ID_EVIDENCE="$(owned_get ACCEPTANCE_TEMPLATE_ID)"
OWNER_ID_EVIDENCE="$(owned_get OWNER_USER_ID)"
evidence_note "- Workspace server ID: \`$WS_ID_EVIDENCE\`"
evidence_note "- Template server ID: \`$TPL_ID_EVIDENCE\`"
evidence_note "- Owner user ID: \`$OWNER_ID_EVIDENCE\`"

coder_cmd list | tee "$TMP_ROOT/coder-list-after-predelete.txt" >/dev/null || true
evidence_section "Coder list (before owned cleanup)"
evidence_code "$(sanitize_text <"$TMP_ROOT/coder-list-after-predelete.txt")"

if cleanup_owned; then
  CLEANED=1
else
  GATE_STATUS="cleanup_failed"
  evidence_section "Cleanup failure"
  evidence_note "- Cleanup returned nonzero (\`${CLEANUP_RESULT}\`: \`${CLEANUP_DETAIL}\`). Ownership manifest retained; not reporting overall completion."
  evidence_finalize "cleanup_failed" "$WS_NAME"
  die "owned cleanup failed or unverified; see $OWNED_REGISTRY"
fi

coder_cmd list | tee "$EVIDENCE_DIR/.coder-list-after.txt" >/dev/null || true
evidence_section "Coder list (after cleanup)"
evidence_code "$(sanitize_text <"$EVIDENCE_DIR/.coder-list-after.txt")"
rm -f "$EVIDENCE_DIR/.coder-list-after.txt"

GATE_STATUS="passed"
evidence_finalize "passed" "$WS_NAME"

say "=== Experiment 003 final live acceptance: ALL GATES PASSED ==="
