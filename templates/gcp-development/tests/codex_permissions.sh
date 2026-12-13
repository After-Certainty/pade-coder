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

# shellcheck source=../scripts/codex-permissions.sh
# shellcheck disable=SC1091
source "$script"

run_provision() {
  local home="$1"
  HOME="$home" CODEX_HOME="$home/.codex" provision_codex_permissions
}

mode_of() {
  python3 - "$1" << 'PY'
import os, sys
print(oct(os.stat(sys.argv[1]).st_mode & 0o777))
PY
}

expect_skip() {
  local home="$1"
  local label="$2"
  local before="$3"
  local err="$home/err"
  if ! run_provision "$home" > /dev/null 2> "$err"; then
    fail "$label aborted provisioning"
    return
  fi
  if [[ -f "$home/.codex/config.toml" ]]; then
    after="$(cat "$home/.codex/config.toml")"
  else
    after=""
  fi
  if [[ "$before" == "$after" ]] && grep -Fq 'skip:' "$err"; then
    pass "$label"
  else
    fail "$label changed config or omitted the skip diagnostic"
  fi
}

fresh="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-fresh.XXXXXX")"
preserved="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-keep.XXXXXX")"
readonly_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-ro.XXXXXX")"
managed_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-managed.XXXXXX")"
invalid_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-invalid.XXXXXX")"
mkdir -p "$HOME/.cache"
custom_home="$(mktemp -d "$HOME/.cache/codex-perm-custom.XXXXXX")"
false_root_home="$(mktemp -d "$HOME/.cache/codex-perm-false.XXXXXX")"
same_name_home="$(mktemp -d "$HOME/.cache/codex-perm-same.XXXXXX")"
managed_ro_home="$(mktemp -d "$HOME/.cache/codex-perm-mro.XXXXXX")"
managed_same_home="$(mktemp -d "$HOME/.cache/codex-perm-msame.XXXXXX")"
readonly_req_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-roreq.XXXXXX")"
legacy_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-legacy.XXXXXX")"
mode_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-mode.XXXXXX")"
link_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-link.XXXXXX")"
startup_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-start.XXXXXX")"
sandbox_home=""
cleanup() {
  rm -rf "$fresh" "$preserved" "$readonly_home" "$managed_home" "$invalid_home" \
    "$custom_home" "$false_root_home" "$same_name_home" "$managed_ro_home" \
    "$managed_same_home" "$readonly_req_home" \
    "$legacy_home" "$mode_home" "$link_home" "$startup_home" ${sandbox_home:+"$sandbox_home"}
}
trap cleanup EXIT

if grep -Eq 'BASH_SOURCE|provision_codex_permissions$' "$script"; then
  fail "permission fragment must define the function without auto-running it"
else
  pass "permission fragment is function-only"
fi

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
preserved_before="$(cat "$preserved/.codex/config.toml")"
expect_skip "$preserved" "existing workspace-write preferences are left unchanged" "$preserved_before"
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
expect_skip "$readonly_home" "explicit read-only sandbox preference is preserved" "$(cat "$readonly_home/.codex/config.toml")"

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
expect_skip "$custom_home" "custom permission profile and inherited denial are left unchanged" "$(cat "$custom_home/.codex/config.toml")"

mkdir -p "$same_name_home/.codex" "$same_name_home/src"
cat > "$same_name_home/.codex/config.toml" << 'EOF'
approval_policy = "on-request"
default_permissions = "gce-workspace"

[permissions.team-lock]
extends = ":read-only"

[permissions.gce-workspace]
extends = "team-lock"
EOF
expect_skip "$same_name_home" "same-name profile with inherited denial is left unchanged" "$(cat "$same_name_home/.codex/config.toml")"

mkdir -p "$false_root_home/.codex" "$false_root_home/src" "$false_root_home/outside-work"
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
expect_skip "$false_root_home" "explicit false src root is not widened" "$(cat "$false_root_home/.codex/config.toml")"

mkdir -p "$managed_ro_home/.codex" "$managed_ro_home/src"
cat > "$managed_ro_home/.codex/managed_config.toml" << 'EOF'
sandbox_mode = "read-only"
approval_policy = "on-request"
EOF
if ! run_provision "$managed_ro_home" > /dev/null 2> "$managed_ro_home/err"; then
  fail "managed read-only config aborted provisioning"
elif [[ ! -e "$managed_ro_home/.codex/config.toml" ]] && grep -Fq 'skip:' "$managed_ro_home/err"; then
  pass "managed read-only configuration is left in force"
else
  fail "managed read-only configuration caused a user config write"
fi

mkdir -p "$managed_same_home/.codex" "$managed_same_home/src"
cat > "$managed_same_home/.codex/managed_config.toml" << 'EOF'
default_permissions = "gce-workspace"

[permissions.gce-workspace]
extends = ":read-only"
EOF
if ! run_provision "$managed_same_home" > /dev/null 2> "$managed_same_home/err"; then
  fail "managed same-name inherited denial aborted provisioning"
elif [[ ! -e "$managed_same_home/.codex/config.toml" ]] && grep -Fq 'skip:' "$managed_same_home/err"; then
  pass "managed same-name inherited denial generates no user permission config"
else
  fail "managed same-name inherited denial wrote a user permission config"
fi

mkdir -p "$readonly_req_home/.codex" "$readonly_req_home/src"
cat > "$readonly_req_home/.codex/requirements.toml" << 'EOF'
allowed_sandbox_modes = ["read-only"]
EOF
if ! run_provision "$readonly_req_home" > /dev/null 2> "$readonly_req_home/err"; then
  fail "read-only-only requirements aborted provisioning"
elif [[ ! -e "$readonly_req_home/.codex/config.toml" ]] && grep -Fq 'skip:' "$readonly_req_home/err"; then
  pass "read-only-only requirements generate no user permission config"
else
  fail "read-only-only requirements wrote a user permission config"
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
expect_skip "$legacy_home" "legacy sandbox exclusions are preserved" "$(cat "$legacy_home/.codex/config.toml")"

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
if ! run_provision "$link_home" > /dev/null 2> "$link_home/err"; then
  fail "symlinked config.toml aborted provisioning"
elif [[ "$(cat "$link_home/target.toml")" == "target-config" && -L "$link_home/.codex/config.toml" ]] && grep -Fq 'skip:' "$link_home/err"; then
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
invalid_before="$(cat "$invalid_home/.codex/config.toml")"
if ! run_provision "$invalid_home" > /dev/null 2> "$invalid_home/err"; then
  fail "invalid config.toml aborted provisioning"
elif [[ "$invalid_before" == "$(cat "$invalid_home/.codex/config.toml")" ]] \
  && grep -Fq 'skip:' "$invalid_home/err" \
  && ! grep -Fq 'do-not-print-this-value' "$invalid_home/err"; then
  pass "invalid config.toml is left unchanged without printing contents"
else
  fail "invalid config.toml was rewritten or its contents were printed"
fi

startup_script="$startup_home/startup.sh"
{
  printf '#!/bin/bash\nset -euo pipefail\n'
  cat "$script"
  printf 'echo installed-codex\n'
  printf 'provision_codex_permissions\n'
  printf 'echo installed-cursor\n'
} > "$startup_script"
mkdir -p "$startup_home/conflict/.codex" "$startup_home/conflict/src" "$startup_home/fresh/src" \
  "$startup_home/managed/.codex" "$startup_home/managed/src"
cat > "$startup_home/conflict/.codex/config.toml" << 'EOF'
default_permissions = "team-lock"
[permissions.team-lock]
extends = ":read-only"
EOF
conflict_before="$(cat "$startup_home/conflict/.codex/config.toml")"
HOME="$startup_home/conflict" CODEX_HOME="$startup_home/conflict/.codex" bash "$startup_script" > "$startup_home/conflict.out" 2> "$startup_home/conflict.err"
if grep -Fq 'installed-codex' "$startup_home/conflict.out" \
  && grep -Fq 'installed-cursor' "$startup_home/conflict.out" \
  && [[ "$(grep -n 'installed-codex\|installed-cursor' "$startup_home/conflict.out" | head -1)" == *installed-codex ]] \
  && [[ "$conflict_before" == "$(cat "$startup_home/conflict/.codex/config.toml")" ]] \
  && grep -Fq 'skip:' "$startup_home/conflict.err"; then
  pass "concatenated startup continues after an existing-config skip"
else
  fail "concatenated startup stopped or rewrote a conflicting config"
fi
HOME="$startup_home/fresh" CODEX_HOME="$startup_home/fresh/.codex" bash "$startup_script" > "$startup_home/fresh.out" 2> "$startup_home/fresh.err"
if grep -Fq 'installed-codex' "$startup_home/fresh.out" \
  && grep -Fq 'codex permissions: updated' "$startup_home/fresh.out" \
  && grep -Fq 'installed-cursor' "$startup_home/fresh.out" \
  && python3 - "$startup_home/fresh.out" << 'PY'; then
import sys
text = open(sys.argv[1]).read().splitlines()
order = [line for line in text if line in {"installed-codex", "codex permissions: updated", "installed-cursor"}]
raise SystemExit(0 if order == ["installed-codex", "codex permissions: updated", "installed-cursor"] else 1)
PY
  pass "concatenated startup provisions only after Codex install"
else
  fail "concatenated startup call order was wrong"
fi
cat > "$startup_home/managed/.codex/managed_config.toml" << 'EOF'
default_permissions = "gce-workspace"

[permissions.gce-workspace]
extends = ":read-only"
EOF
HOME="$startup_home/managed" CODEX_HOME="$startup_home/managed/.codex" bash "$startup_script" > "$startup_home/managed.out" 2> "$startup_home/managed.err"
if grep -Fq 'installed-codex' "$startup_home/managed.out" \
  && grep -Fq 'installed-cursor' "$startup_home/managed.out" \
  && [[ ! -e "$startup_home/managed/.codex/config.toml" ]] \
  && grep -Fq 'skip:' "$startup_home/managed.err"; then
  pass "concatenated startup continues after a managed-profile skip"
else
  fail "concatenated startup stopped or wrote config over a managed profile"
fi

if command -v codex > /dev/null 2>&1 && codex --version 2> /dev/null | grep -Fq '0.174.0'; then
  sandbox_home="$(mktemp -d "$HOME/.cache/codex-perm-sandbox.XXXXXX")"
  mkdir -p "$sandbox_home/src/work" "$sandbox_home/outside-work" "$sandbox_home/.codex"
  HOME="$sandbox_home" CODEX_HOME="$sandbox_home/.codex" provision_codex_permissions > /dev/null
  probe_log="$(mktemp)"
  probe_script="$sandbox_home/sandbox-probe.sh"
  cat > "$probe_script" << 'EOF'
set +e
pwd
echo cwd:"$PWD"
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
    cd "$sandbox_home/src/work" || exit 1
    HOME="$sandbox_home" CODEX_HOME="$sandbox_home/.codex" codex sandbox -- bash "$probe_script"
  ) > "$probe_log" 2>&1
  sandbox_rc=$?
  set -e
  if grep -Eq 'eyJ[A-Za-z0-9_-]+\.' "$probe_log"; then
    fail "sandbox probe printed token-shaped material"
  fi
  if [[ $sandbox_rc -eq 0 ]] \
    && grep -Fq "cwd:$sandbox_home/src/work" "$probe_log" \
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
pwd
echo cwd:"$PWD"
touch "$PWD/custom-probe"; echo custom_write:$?
rm -f "$PWD/custom-probe"
EOF
  set +e
  (
    cd "$custom_home/src" || exit 1
    HOME="$custom_home" CODEX_HOME="$custom_home/.codex" codex sandbox --permission-profile team-lock --cd "$custom_home/src" -- bash "$custom_probe"
  ) > "$probe_log" 2>&1
  set -e
  if grep -Fq "cwd:$custom_home/src" "$probe_log" && grep -Fq 'custom_write:1' "$probe_log"; then
    pass "custom read-only profile remains effectively read-only"
  else
    fail "custom read-only profile was not effectively read-only"
  fi

  same_probe="$sandbox_home/same-probe.sh"
  cat > "$same_probe" << 'EOF'
set +e
pwd
echo cwd:"$PWD"
touch "$PWD/same-probe"; echo same_write:$?
rm -f "$PWD/same-probe"
EOF
  set +e
  (
    cd "$same_name_home/src" || exit 1
    HOME="$same_name_home" CODEX_HOME="$same_name_home/.codex" codex sandbox --permission-profile gce-workspace --cd "$same_name_home/src" -- bash "$same_probe"
  ) > "$probe_log" 2>&1
  set -e
  if grep -Fq "cwd:$same_name_home/src" "$probe_log" && grep -Fq 'same_write:1' "$probe_log"; then
    pass "same-name inherited denial remains effectively read-only"
  else
    fail "same-name inherited denial was not effectively read-only"
  fi

  false_probe="$sandbox_home/false-probe.sh"
  cat > "$false_probe" << 'EOF'
set +e
pwd
echo cwd:"$PWD"
touch "$HOME/src/false-root-probe"; echo false_root_write:$?
rm -f "$HOME/src/false-root-probe"
EOF
  set +e
  (
    cd "$false_root_home/outside-work" || exit 1
    HOME="$false_root_home" CODEX_HOME="$false_root_home/.codex" codex sandbox -- bash "$false_probe"
  ) > "$probe_log" 2>&1
  false_rc=$?
  set -e
  if [[ $false_rc -eq 0 ]] \
    && grep -Fq "cwd:$false_root_home/outside-work" "$probe_log" \
    && grep -Fq 'false_root_write:1' "$probe_log"; then
    pass "explicit false src root remains unwritable outside the workspace cwd"
  else
    fail "explicit false src root probe did not run in the intended cwd or became writable"
  fi

  managed_probe="$sandbox_home/managed-probe.sh"
  cat > "$managed_probe" << 'EOF'
set +e
pwd
echo cwd:"$PWD"
touch "$PWD/managed-probe"; echo managed_write:$?
rm -f "$PWD/managed-probe"
EOF
  set +e
  (
    cd "$managed_ro_home/src" || exit 1
    HOME="$managed_ro_home" CODEX_HOME="$managed_ro_home/.codex" codex sandbox -- bash "$managed_probe"
  ) > "$probe_log" 2>&1
  set -e
  if grep -Fq "cwd:$managed_ro_home/src" "$probe_log" && grep -Fq 'managed_write:1' "$probe_log"; then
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
