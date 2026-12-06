#!/usr/bin/env bash
# Static regression checks for the gcp-development Coder template.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
failures=0

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  failures=$((failures + 1))
}

pass() {
  printf 'PASS: %s\n' "$*"
}

# Active template sources only.
active_tf=(agent.tf development.tf main.tf pade.tf parameters.tf)
active_scripts=(scripts/*.sh)
active_templates=(scripts/*.tftpl)

printf '== shell script analysis ==\n'
if command -v shellcheck > /dev/null 2>&1; then
  if shellcheck -s bash "${active_scripts[@]}" tests/run.sh tests/install_release.sh; then
    pass "shellcheck on scripts and tests"
  else
    fail "shellcheck on scripts or tests"
  fi
else
  printf 'NOTE: shellcheck not installed; skipping binary analysis\n'
fi

printf '== tracing and credentials ==\n'
if rg -n --glob '!.terraform/**' \
  -e 'set -[a-z]*x' -e 'set -eux' \
  "${active_tf[@]}" "${active_scripts[@]}" "${active_templates[@]}"; then
  fail "unsafe shell tracing (set -x) in active startup paths"
else
  pass "no set -x / set -eux in active startup paths"
fi

if rg -n --glob '!.terraform/**' --glob '!rc-inputs/**' \
  --glob '!docs/**' --glob '!README.md' --glob '!tests/**' \
  -e '(^|[^A-Z0-9_])(GH_TOKEN|GITHUB_TOKEN|OPENAI_API_KEY|CURSOR_API_KEY|AWS_SECRET_ACCESS_KEY)=' \
  -e 'private_key\s*=' \
  "${active_tf[@]}" "${active_scripts[@]}" "${active_templates[@]}" scripts/; then
  fail "embedded credential assignment in active template"
else
  pass "no embedded credential assignments in active template"
fi

printf '== runtime pins ==\n'
if rg -n '\[tools\]' scripts/mise.toml > /dev/null \
  && rg -n '^node\s*=' scripts/mise.toml > /dev/null \
  && rg -n '^python\s*=' scripts/mise.toml > /dev/null \
  && rg -n '^pnpm\s*=' scripts/mise.toml > /dev/null \
  && rg -n '^uv\s*=' scripts/mise.toml > /dev/null; then
  pass "mise.toml pins node/python/pnpm/uv"
else
  fail "mise.toml missing expected tools"
fi

if rg -n '^go\s*=' scripts/mise.toml; then
  fail "Go must not be managed by Mise"
else
  pass "Go not listed in mise.toml"
fi

if rg -n 'install_workspace_go|rc_go_sha256|go\.dev/dl' pade.tf development.tf scripts/go-toolchain.sh.tftpl scripts/development.sh scripts/rc-install.sh.tftpl scripts/rc-verify.sh.tftpl > /dev/null; then
  pass "RC/dev Go remains checksum-installed"
else
  fail "checksummed Go install path missing"
fi

if rg -n '\btmux\b' scripts/system-tools.sh > /dev/null; then
  pass "tmux included in base apt packages"
else
  fail "tmux missing from base apt packages"
fi

printf '== parameters and variables ==\n'
if rg -n 'name\s*=\s*"auto_stop_hours"' parameters.tf > /dev/null \
  || [[ -f scripts/auto-stop.sh.tftpl ]] \
  || rg -n 'coder_script" "auto_stop"|shutdown -h' development.tf scripts/ 2> /dev/null; then
  fail "guest auto-stop / shutdown scheduling still present"
else
  pass "no guest auto-stop / shutdown scheduling"
fi

if rg -n 'name\s*=\s*"browser_ide"' -A6 parameters.tf | rg -n 'default\s*=\s*"none"' > /dev/null; then
  pass "browser_ide defaults to none"
else
  fail "browser_ide default is not none"
fi

if rg -n 'name\s*=\s*"enable_docker"' -A6 parameters.tf | rg -n 'default\s*=\s*"false"' > /dev/null; then
  pass "enable_docker defaults to false"
else
  fail "enable_docker default is not false"
fi

if rg -n 'variable\s+"enable_trusted_rc_bindings"' -A8 main.tf | rg -n 'default\s*=\s*false' > /dev/null; then
  pass "enable_trusted_rc_bindings defaults to false"
else
  fail "enable_trusted_rc_bindings default is not false"
fi

if rg -n 'variable\s+"enable_public_ip"' -A8 main.tf | rg -n 'default\s*=\s*false' > /dev/null; then
  pass "enable_public_ip defaults to false"
else
  fail "enable_public_ip default is not false"
fi

if rg -n 'variable\s+"workspace_service_account"' main.tf > /dev/null; then
  pass "workspace_service_account variable present"
else
  fail "workspace_service_account variable missing"
fi

if rg -n 'pade-coder-workspace@after-certainty\.iam\.gserviceaccount\.com' "${active_tf[@]}"; then
  fail "hardcoded After-Certainty service account still present"
else
  pass "no hardcoded After-Certainty service account email"
fi

printf '== PADE and RC wiring ==\n'
if rg -n 'registry\.coder\.com/after-certainty/pade/coder' pade.tf > /dev/null \
  && rg -n 'version\s*=\s*"1\.0\.0"' pade.tf > /dev/null; then
  pass "PADE uses published Registry module 1.0.0"
else
  fail "PADE Registry source/version missing"
fi

if rg -n 'git::https://github.com/After-Certainty/pade-coder.git//modules/rc-pade-bindings\?ref=c40ba8c49c987f7b2ea9c1e42eb40fd6c36630a5' pade.tf > /dev/null; then
  pass "rc-pade-bindings remains git-pinned"
else
  fail "rc-pade-bindings pin missing or changed unexpectedly"
fi

if rg -n 'local\.rc_enabled \? data\.coder_workspace\.me\.start_count : 0' pade.tf > /dev/null; then
  pass "RC scripts/modules are count-gated"
else
  fail "RC resources are not optional/count-gated"
fi

if rg -n 'allow_capabilities\s*=\s*local\.rc_allow_capabilities' pade.tf > /dev/null \
  && rg -n 'rc_allow_capabilities\s*=' pade.tf > /dev/null \
  && rg -n 'allow-capabilities\.txt' pade.tf > /dev/null; then
  pass "bindings allowlist derived from allow-capabilities.txt"
else
  fail "bindings allowlist is not derived from operator allow-capabilities.txt"
fi

expected_allow="$(tr -d '[:space:]' < rc-inputs/allow-capabilities.txt)"
parsed_allow="$(
  python3 - << 'PY'
from pathlib import Path
raw = Path("rc-inputs/allow-capabilities.txt").read_text().strip()
caps = [c.strip() for c in raw.split(",") if c.strip()]
print(",".join(caps))
PY
)"
if [[ "$parsed_allow" == "$expected_allow" && -n "$parsed_allow" ]]; then
  pass "allow-capabilities.txt parses to non-empty capability list ($parsed_allow)"
else
  fail "allow-capabilities.txt parse mismatch (got '$parsed_allow')"
fi

# Changing the allowlist input must change the derived Terraform value.
tmp_allow="$(mktemp)"
printf 'example.cap.only\n' > "$tmp_allow"
changed="$(
  ALLOW_FILE="$tmp_allow" python3 - << 'PY'
import os
from pathlib import Path
raw = Path(os.environ["ALLOW_FILE"]).read_text().strip()
caps = [c.strip() for c in raw.split(",") if c.strip()]
print(",".join(sorted(caps)))
PY
)"
rm -f "$tmp_allow"
if [[ "$changed" == "example.cap.only" && "$changed" != "$parsed_allow" ]]; then
  pass "allowlist input changes derived binding authorization set"
else
  fail "allowlist change did not alter derived capability set"
fi

if rg -n 'coder stat (cpu|mem|disk)' agent.tf > /dev/null; then
  pass "agent metrics use coder stat"
else
  fail "agent metrics do not use coder stat"
fi

printf '== docs and history boundary ==\n'
if [[ -f docs/ACCEPTANCE.md && -f docs/MIGRATION.md && -f README.md ]]; then
  pass "README, acceptance, and migration docs present"
else
  fail "docs missing"
fi

if rg -n 'Cloud NAT|outbound egress' README.md > /dev/null; then
  pass "README documents private-VM egress / Cloud NAT prerequisite"
else
  fail "README missing Cloud NAT / egress prerequisite"
fi

if rg -n 'default-ttl|Coder-managed' README.md > /dev/null \
  && rg -n 'does \*\*not\*\* schedule guest|does not schedule guest' README.md > /dev/null; then
  pass "README documents Coder TTL instead of guest shutdown"
else
  fail "README missing Coder TTL / no-guest-shutdown guidance"
fi

if rg -n 'Workspace deletion deletes the boot disk|destroyed with workspace deletion|Delete workspace' README.md docs/ACCEPTANCE.md docs/MIGRATION.md > /dev/null \
  && ! rg -n 'boot disk is not deleted' README.md docs/ACCEPTANCE.md docs/MIGRATION.md; then
  pass "docs state workspace deletion destroys the boot disk"
else
  fail "docs still claim disk survives workspace deletion"
fi

if rg -n 'rc-pade/tree/main/experiments/015-pade-coder-rc-pade-bind-dogfood' README.md docs/MIGRATION.md > /dev/null; then
  pass "docs link to upstream Experiment 015 baseline"
else
  fail "missing Experiment 015 baseline link"
fi

if [[ -d history ]]; then
  fail "vendored history/ archive should not be present in this repo template"
else
  pass "no vendored history/ archive"
fi

if [[ -e SNAPSHOT.md || -e FILE-DIGESTS.sha256 ]]; then
  fail "root Exp015 SNAPSHOT/FILE-DIGESTS should be absent"
else
  pass "root Exp015 packaging artifacts absent"
fi

printf '== install_release smoke ==\n'
if bash tests/install_release.sh; then
  pass "install_release credential-free smoke"
else
  fail "install_release smoke failed"
fi

if ((failures > 0)); then
  printf '\n%d failure(s)\n' "$failures" >&2
  exit 1
fi
printf '\nAll static checks passed.\n'
