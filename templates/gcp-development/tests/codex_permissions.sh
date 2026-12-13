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
  HOME="$home" CODEX_HOME="$home/.codex" python3 - "$home" "$expr" << 'PY'
import sys, tomllib
from pathlib import Path
home = Path(sys.argv[1])
expr = sys.argv[2]
config = tomllib.loads((home / ".codex" / "config.toml").read_text())
if not eval(expr, {"config": config, "home": str(home)}):
    raise SystemExit("assertion failed")
PY
}

run_provision() {
  local home="$1"
  HOME="$home" CODEX_HOME="$home/.codex" bash "$script"
}

mode_of() {
  python3 - "$1" << 'PY'
import os, sys
print(oct(os.stat(sys.argv[1]).st_mode & 0o777))
PY
}

fresh="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-fresh.XXXXXX")"
preserved="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-keep.XXXXXX")"
readonly_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-ro.XXXXXX")"
managed_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-managed.XXXXXX")"
invalid_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-invalid.XXXXXX")"
mkdir -p "$HOME/.cache"
custom_home="$(mktemp -d "$HOME/.cache/codex-perm-custom.XXXXXX")"
false_root_home="$(mktemp -d "$HOME/.cache/codex-perm-false.XXXXXX")"
managed_ro_home="$(mktemp -d "$HOME/.cache/codex-perm-mro.XXXXXX")"
legacy_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-legacy.XXXXXX")"
mode_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-mode.XXXXXX")"
link_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-link.XXXXXX")"
sandbox_home=""
cleanup() {
  rm -rf "$fresh" "$preserved" "$readonly_home" "$managed_home" "$invalid_home" \
    "$custom_home" "$false_root_home" "$managed_ro_home" "$legacy_home" \
    "$mode_home" "$link_home" ${sandbox_home:+"$sandbox_home"}
}
trap cleanup EXIT

mkdir -p "$fresh/src"
run_provision "$fresh" > /dev/null
if assert_python "$fresh" 'config.get("default_permissions") == "gce-workspace" and config["permissions"]["gce-workspace"]["extends"] == ":workspace" and config["permissions"]["gce-workspace"]["workspace_roots"][home + "/src"] is True and config["permissions"]["gce-workspace"]["network"]["enabled"] is True and config.get("approval_policy") == "on-request" and "sandbox_mode" not in config and "danger-full-access" not in str(config)'; then
  pass "fresh config provisions the gce-workspace profile"
else
  fail "fresh config did not provision the expected profile"
fi
if [[ "$(mode_of "$fresh/.codex/config.toml")" == "0o600" ]]; then
  pass "fresh config.toml is mode 0600"
else
  fail "fresh config.toml mode was not 0600"
fi
if [[ -e "$fresh/.codex/auth.json" ]]; then
  fail "fresh provisioning created auth.json"
else
  pass "fresh provisioning does not create auth.json"
fi

first_sum="$(sha256sum "$fresh/.codex/config.toml" | awk '{print $1}')"
run_provision "$fresh" > /dev/null
second_sum="$(sha256sum "$fresh/.codex/config.toml" | awk '{print $1}')"
if [[ "$first_sum" == "$second_sum" && "$(mode_of "$fresh/.codex/config.toml")" == "0o600" ]]; then
  pass "second provisioning run is idempotent"
else
  fail "second provisioning run rewrote config.toml"
fi

mkdir -p "$preserved/.codex" "$preserved/src"
cat > "$preserved/.codex/config.toml" << 'EOF'
model = "gpt-5.6-luna"
approval_policy = "never"
sandbox_mode = "workspace-write"

[sandbox_workspace_write]
network_access = false
writable_roots = ["/opt/extra"]

[projects."/home/example/src/pade"]
trust_level = "trusted"
EOF
chmod 0600 "$preserved/.codex/config.toml"
printf 'keep-auth\n' > "$preserved/.codex/auth.json"
auth_sum="$(sha256sum "$preserved/.codex/auth.json" | awk '{print $1}')"
run_provision "$preserved" > /dev/null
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
cat > "$readonly_home/.codex/config.toml" << 'EOF'
sandbox_mode = "read-only"
approval_policy = "untrusted"
EOF
before="$(cat "$readonly_home/.codex/config.toml")"
run_provision "$readonly_home" > /dev/null
after="$(cat "$readonly_home/.codex/config.toml")"
if [[ "$before" == "$after" ]] && assert_python "$readonly_home" 'config.get("sandbox_mode") == "read-only" and config.get("approval_policy") == "untrusted" and "default_permissions" not in config'; then
  pass "explicit read-only sandbox preference is preserved"
else
  fail "read-only sandbox preference was widened"
fi

mkdir -p "$managed_home/.codex" "$managed_home/src"
cat > "$managed_home/.codex/requirements.toml" << 'EOF'
allowed_permission_profiles = { "gce-workspace" = true, ":workspace" = true, ":read-only" = true }

[permissions.gce-workspace.network]
enabled = false
EOF
run_provision "$managed_home" > /dev/null
if assert_python "$managed_home" 'config.get("default_permissions") == "gce-workspace" and config["permissions"]["gce-workspace"]["network"]["enabled"] is False'; then
  pass "managed network restriction is not relaxed"
else
  fail "managed network restriction was relaxed"
fi

mkdir -p "$custom_home/.codex" "$custom_home/src"
cat > "$custom_home/.codex/config.toml" << 'EOF'
approval_policy = "on-request"
default_permissions = "team-lock"

[permissions.team-lock]
extends = ":read-only"

[permissions.team-lock.workspace_roots]
"/opt/locked" = false

[permissions.team-lock.network]
enabled = false
EOF
custom_before="$(cat "$custom_home/.codex/config.toml")"
if run_provision "$custom_home" > /dev/null 2> "$custom_home/err"; then
  fail "custom permission profile was accepted for rewriting"
else
  custom_after="$(cat "$custom_home/.codex/config.toml")"
  if [[ "$custom_before" == "$custom_after" ]] && grep -Fq 'conflict:' "$custom_home/err"; then
    pass "custom permission profile and inherited denial are left unchanged"
  else
    fail "custom permission profile was mutated"
  fi
fi

mkdir -p "$false_root_home/.codex" "$false_root_home/src"
cat > "$false_root_home/.codex/config.toml" << EOF
approval_policy = "on-request"
default_permissions = "gce-workspace"

[permissions.gce-workspace]
extends = ":workspace"

[permissions.gce-workspace.workspace_roots]
"$false_root_home/src" = false

[permissions.gce-workspace.network]
enabled = true
EOF
false_before="$(cat "$false_root_home/.codex/config.toml")"
if run_provision "$false_root_home" > /dev/null 2> "$false_root_home/err"; then
  fail "explicit false src root was accepted"
else
  if [[ "$false_before" == "$(cat "$false_root_home/.codex/config.toml")" ]] \
    && assert_python "$false_root_home" 'config["permissions"]["gce-workspace"]["workspace_roots"][home + "/src"] is False'; then
    pass "explicit false src root is not widened"
  else
    fail "explicit false src root was changed"
  fi
fi

mkdir -p "$managed_ro_home/.codex" "$managed_ro_home/src"
cat > "$managed_ro_home/.codex/managed_config.toml" << 'EOF'
sandbox_mode = "read-only"
approval_policy = "on-request"
EOF
if run_provision "$managed_ro_home" > /dev/null 2> "$managed_ro_home/err"; then
  fail "managed read-only config was widened"
else
  if [[ ! -e "$managed_ro_home/.codex/config.toml" ]] && grep -Fq 'conflict:' "$managed_ro_home/err"; then
    pass "managed read-only configuration is left in force"
  else
    fail "managed read-only configuration caused a user config write"
  fi
fi

mkdir -p "$legacy_home/.codex" "$legacy_home/src"
cat > "$legacy_home/.codex/config.toml" << 'EOF'
sandbox_mode = "workspace-write"
approval_policy = "on-request"

[sandbox_workspace_write]
network_access = true
writable_roots = ["/home/example/src"]
exclude_slash_tmp = true
exclude_tmpdir_env_var = true
EOF
legacy_before="$(cat "$legacy_home/.codex/config.toml")"
if run_provision "$legacy_home" > /dev/null 2> "$legacy_home/err"; then
  fail "legacy sandbox exclusions were migrated"
else
  if [[ "$legacy_before" == "$(cat "$legacy_home/.codex/config.toml")" ]]; then
    pass "legacy sandbox exclusions are preserved"
  else
    fail "legacy sandbox exclusions were dropped"
  fi
fi

mkdir -p "$mode_home/.codex" "$mode_home/src"
run_provision "$mode_home" > /dev/null
chmod 0644 "$mode_home/.codex/config.toml"
run_provision "$mode_home" > /dev/null
if [[ "$(mode_of "$mode_home/.codex/config.toml")" == "0o600" ]]; then
  pass "loose config.toml mode is tightened to 0600"
else
  fail "loose config.toml mode was not tightened"
fi
chmod 0400 "$mode_home/.codex/config.toml"
run_provision "$mode_home" > /dev/null
if [[ "$(mode_of "$mode_home/.codex/config.toml")" == "0o400" ]]; then
  pass "stricter config.toml mode is preserved"
else
  fail "stricter config.toml mode was widened"
fi
chmod 0600 "$mode_home/.codex/config.toml"

mkdir -p "$link_home/.codex" "$link_home/src"
printf 'target-config\n' > "$link_home/target.toml"
ln -s "$link_home/target.toml" "$link_home/.codex/config.toml"
if run_provision "$link_home" > /dev/null 2>&1; then
  fail "symlinked config.toml was accepted"
elif [[ "$(cat "$link_home/target.toml")" == "target-config" && -L "$link_home/.codex/config.toml" ]]; then
  pass "symlinked config.toml is rejected without rewriting the target"
else
  fail "symlinked config.toml handling changed the target"
fi
rm -f "$link_home/.codex/config.toml"
printf 'stale-target\n' > "$link_home/stale-target"
ln -s "$link_home/stale-target" "$link_home/.codex/config.toml.tmp"
run_provision "$link_home" > /dev/null
if [[ "$(cat "$link_home/stale-target")" == "stale-target" && -f "$link_home/.codex/config.toml" && ! -L "$link_home/.codex/config.toml" ]]; then
  pass "stale predictable temp symlink is not followed"
else
  fail "stale temp symlink was followed or blocked provisioning"
fi

mkdir -p "$invalid_home/.codex"
printf 'secret_token = "do-not-print-this-value"\nthis is not toml =\n' > "$invalid_home/.codex/config.toml"
before="$(cat "$invalid_home/.codex/config.toml")"
if HOME="$invalid_home" CODEX_HOME="$invalid_home/.codex" bash "$script" > /dev/null 2> "$invalid_home/err"; then
  fail "invalid config.toml was accepted"
else
  after="$(cat "$invalid_home/.codex/config.toml")"
  if [[ "$before" == "$after" ]] && ! grep -Fq 'do-not-print-this-value' "$invalid_home/err"; then
    pass "invalid config.toml is left unchanged without printing contents"
  else
    fail "invalid config.toml was rewritten or its contents were printed"
  fi
fi

if command -v codex > /dev/null 2>&1 && codex --version 2> /dev/null | grep -Fq '0.174.0'; then
  sandbox_home="$(mktemp -d "$HOME/.cache/codex-perm-sandbox.XXXXXX")"
  mkdir -p "$sandbox_home/src/work" "$sandbox_home/outside-work" "$sandbox_home/.codex"
  HOME="$sandbox_home" CODEX_HOME="$sandbox_home/.codex" bash "$script" > /dev/null
  probe_log="$(mktemp)"
  probe_script="$sandbox_home/sandbox-probe.sh"
  cat > "$probe_script" << 'EOF'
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
  ) > "$probe_log" 2>&1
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
  fi

  custom_probe="$sandbox_home/custom-probe.sh"
  cat > "$custom_probe" << 'EOF'
set +e
touch "$PWD/custom-probe"; echo custom_write:$?
rm -f "$PWD/custom-probe"
EOF
  set +e
  (
    cd "$custom_home/src"
    HOME="$custom_home" CODEX_HOME="$custom_home/.codex" codex sandbox --permission-profile team-lock --cd "$custom_home/src" -- bash "$custom_probe"
  ) > "$probe_log" 2>&1
  set -e
  if grep -Fq 'custom_write:1' "$probe_log"; then
    pass "custom read-only profile remains effectively read-only"
  else
    fail "custom read-only profile was not effectively read-only"
  fi

  false_probe="$sandbox_home/false-probe.sh"
  cat > "$false_probe" << 'EOF'
set +e
touch "$HOME/src/false-root-probe"; echo false_root_write:$?
rm -f "$HOME/src/false-root-probe"
EOF
  set +e
  (
    cd "$false_root_home/outside-work"
    HOME="$false_root_home" CODEX_HOME="$false_root_home/.codex" codex sandbox -- bash "$false_probe"
  ) > "$probe_log" 2>&1
  set -e
  if grep -Fq 'false_root_write:1' "$probe_log"; then
    pass "explicit false src root remains unwritable outside the workspace cwd"
  else
    fail "explicit false src root became writable"
  fi

  managed_probe="$sandbox_home/managed-probe.sh"
  cat > "$managed_probe" << 'EOF'
set +e
touch "$PWD/managed-probe"; echo managed_write:$?
rm -f "$PWD/managed-probe"
EOF
  mkdir -p "$false_root_home/outside-work" "$managed_ro_home/src"
  set +e
  (
    cd "$managed_ro_home/src"
    HOME="$managed_ro_home" CODEX_HOME="$managed_ro_home/.codex" codex sandbox -- bash "$managed_probe"
  ) > "$probe_log" 2>&1
  set -e
  if grep -Fq 'managed_write:1' "$probe_log"; then
    pass "managed read-only configuration remains effectively read-only"
  else
    fail "managed read-only configuration was not effectively read-only"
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
