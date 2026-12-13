#!/usr/bin/env bash
# Deterministic Codex permission provisioning checks.
# Sandbox probes run only when Codex 0.174.0 is already installed.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
script="$root/scripts/codex-permissions.sh"
failures=0

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  failures=$((failures + 1))
}

pass() {
  printf 'PASS: %s\n' "$*"
}

assert_python() {
  local home="$1"
  local expr="$2"
  HOME="$home" CODEX_HOME="$home/.codex" python3 - "$home" "$expr" <<'PY'
import sys, tomllib
from pathlib import Path
home = Path(sys.argv[1])
expr = sys.argv[2]
config = tomllib.loads((home / ".codex" / "config.toml").read_text())
if not eval(expr, {"config": config, "home": str(home)}):
    raise SystemExit(f"assertion failed: {expr}\n{config}")
PY
}

run_provision() {
  local home="$1"
  HOME="$home" CODEX_HOME="$home/.codex" bash "$script"
}

fresh="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-fresh.XXXXXX")"
preserved="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-keep.XXXXXX")"
readonly_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-ro.XXXXXX")"
managed_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-managed.XXXXXX")"
invalid_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-invalid.XXXXXX")"
sandbox_home=""
cleanup() {
  rm -rf "$fresh" "$preserved" "$readonly_home" "$managed_home" "$invalid_home" ${sandbox_home:+"$sandbox_home"}
}
trap cleanup EXIT

mkdir -p "$fresh/src"
run_provision "$fresh" >/dev/null
if assert_python "$fresh" 'config.get("default_permissions") == "gce-workspace" and config["permissions"]["gce-workspace"]["extends"] == ":workspace" and config["permissions"]["gce-workspace"]["workspace_roots"][home + "/src"] is True and config["permissions"]["gce-workspace"]["network"]["enabled"] is True and config.get("approval_policy") == "on-request" and "sandbox_mode" not in config and "danger-full-access" not in str(config)'; then
  pass "fresh config provisions the gce-workspace profile"
else
  fail "fresh config did not provision the expected profile"
fi
if [[ -e "$fresh/.codex/auth.json" ]]; then
  fail "fresh provisioning created auth.json"
else
  pass "fresh provisioning does not create auth.json"
fi

first_sum="$(sha256sum "$fresh/.codex/config.toml" | awk '{print $1}')"
run_provision "$fresh" >/dev/null
second_sum="$(sha256sum "$fresh/.codex/config.toml" | awk '{print $1}')"
if [[ "$first_sum" == "$second_sum" ]]; then
  pass "second provisioning run is idempotent"
else
  fail "second provisioning run rewrote config.toml"
fi

mkdir -p "$preserved/.codex" "$preserved/src"
cat > "$preserved/.codex/config.toml" <<'EOF'
model = "gpt-5.6-luna"
approval_policy = "never"
sandbox_mode = "workspace-write"

[sandbox_workspace_write]
network_access = false
writable_roots = ["/opt/extra"]

[projects."/home/example/src/pade"]
trust_level = "trusted"
EOF
printf 'keep-auth\n' > "$preserved/.codex/auth.json"
auth_sum="$(sha256sum "$preserved/.codex/auth.json" | awk '{print $1}')"
run_provision "$preserved" >/dev/null
if assert_python "$preserved" 'config.get("model") == "gpt-5.6-luna" and config.get("approval_policy") == "never" and config["projects"]["/home/example/src/pade"]["trust_level"] == "trusted" and config["permissions"]["gce-workspace"]["network"]["enabled"] is False and config["permissions"]["gce-workspace"]["workspace_roots"]["/opt/extra"] is True and config["permissions"]["gce-workspace"]["workspace_roots"][home + "/src"] is True and "sandbox_mode" not in config'; then
  pass "existing preferences and a disabled network preference are preserved"
else
  fail "existing Codex preferences were not preserved"
fi
if [[ "$(sha256sum "$preserved/.codex/auth.json" | awk '{print $1}')" == "$auth_sum" ]]; then
  pass "existing auth.json is left unchanged"
else
  fail "auth.json was modified"
fi

mkdir -p "$readonly_home/.codex"
cat > "$readonly_home/.codex/config.toml" <<'EOF'
sandbox_mode = "read-only"
approval_policy = "untrusted"
EOF
run_provision "$readonly_home" >/dev/null
if assert_python "$readonly_home" 'config.get("sandbox_mode") == "read-only" and config.get("approval_policy") == "untrusted" and "default_permissions" not in config'; then
  pass "explicit read-only sandbox preference is preserved"
else
  fail "read-only sandbox preference was widened"
fi

mkdir -p "$managed_home/.codex" "$managed_home/src"
cat > "$managed_home/.codex/requirements.toml" <<'EOF'
allowed_permission_profiles = { "gce-workspace" = true, ":workspace" = true, ":read-only" = true }

[permissions.gce-workspace.network]
enabled = false
EOF
run_provision "$managed_home" >/dev/null
if assert_python "$managed_home" 'config.get("default_permissions") == "gce-workspace" and config["permissions"]["gce-workspace"]["network"]["enabled"] is False'; then
  pass "managed network restriction is not relaxed"
else
  fail "managed network restriction was relaxed"
fi

mkdir -p "$invalid_home/.codex"
printf 'this is not toml =\n' > "$invalid_home/.codex/config.toml"
before="$(cat "$invalid_home/.codex/config.toml")"
if HOME="$invalid_home" CODEX_HOME="$invalid_home/.codex" bash "$script" >/dev/null 2>&1; then
  fail "invalid config.toml was accepted"
else
  after="$(cat "$invalid_home/.codex/config.toml")"
  if [[ "$before" == "$after" ]]; then
    pass "invalid config.toml is left unchanged"
  else
    fail "invalid config.toml was rewritten"
  fi
fi

if command -v codex >/dev/null 2>&1 && codex --version 2>/dev/null | grep -Fq '0.174.0'; then
  sandbox_home="$(mktemp -d "$HOME/.cache/codex-perm-sandbox.XXXXXX")"
  mkdir -p "$sandbox_home/src/work" "$sandbox_home/.codex"
  HOME="$sandbox_home" CODEX_HOME="$sandbox_home/.codex" bash "$script" >/dev/null
  probe_log="$(mktemp)"
  probe_script="$sandbox_home/sandbox-probe.sh"
  cat > "$probe_script" <<'EOF'
set +e
touch "$PWD/inside-probe"; echo inside:$?
rm -f "$PWD/inside-probe"
touch "$HOME/src/src-probe"; echo src:$?
rm -f "$HOME/src/src-probe"
touch "$HOME/outside-probe"; echo outside:$?
rm -f "$HOME/outside-probe"
code="$(curl -sS -o /dev/null -w "%{http_code}" -H "Metadata-Flavor: Google" --max-time 3 http://metadata.google.internal/computeMetadata/v1/instance/hostname)"
echo metadata:"$code"
if command -v pade >/dev/null 2>&1; then
  pade --version
  echo pade:$?
else
  echo pade:missing
fi
EOF
  set +e
  (
    cd "$sandbox_home/src/work"
    HOME="$sandbox_home" CODEX_HOME="$sandbox_home/.codex" codex sandbox -- bash "$probe_script"
  ) >"$probe_log" 2>&1
  sandbox_rc=$?
  set -e
  if grep -Eq 'eyJ[A-Za-z0-9_-]+\.' "$probe_log"; then
    fail "sandbox probe printed token-shaped material"
  fi
  if [[ $sandbox_rc -eq 0 ]] \
    && grep -Fq 'inside:0' "$probe_log" \
    && grep -Fq 'src:0' "$probe_log" \
    && grep -Fq 'outside:1' "$probe_log" \
    && grep -Fq 'metadata:200' "$probe_log" \
    && grep -Fq 'pade version v0.4.3' "$probe_log"; then
    pass "Codex 0.174.0 sandbox honors the provisioned profile"
  else
    fail "Codex 0.174.0 sandbox probe did not match the provisioned profile"
    sed -E 's/eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/[REDACTED_JWT]/g' "$probe_log" >&2 || true
  fi
  rm -f "$probe_log"
else
  printf 'NOTE: Codex 0.174.0 is not installed; skipped live sandbox probes\n'
fi

if ((failures > 0)); then
  printf '%d Codex permission check(s) failed\n' "$failures" >&2
  exit 1
fi
printf 'Codex permission checks passed.\n'
