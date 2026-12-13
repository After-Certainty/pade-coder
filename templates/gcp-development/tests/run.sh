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
  if shellcheck -s bash "${active_scripts[@]}" tests/run.sh tests/install_release.sh tests/rc_pade_install.sh tests/rc_verify.sh tests/codex_permissions.sh; then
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

if rg -n 'self_update\.auto\s*=\s*false' scripts/mise.toml > /dev/null \
  && rg -n 'disable_update_warning\s*=\s*true' scripts/mise.toml > /dev/null; then
  pass "mise.toml disables self-update and update warnings"
else
  fail "mise.toml missing self_update.auto=false / disable_update_warning"
fi

if rg -n '^go\s*=' scripts/mise.toml; then
  fail "Go must not be managed by Mise"
else
  pass "Go not listed in mise.toml"
fi

if rg -n 'install_workspace_go|rc_go_sha256|go\.dev/dl' pade.tf development.tf scripts/go-toolchain.sh.tftpl scripts/development.sh scripts/rc-verify.sh.tftpl > /dev/null; then
  pass "RC/dev Go remains checksum-installed"
else
  fail "checksummed Go install path missing"
fi

if rg -n 'rc-cli_.*_linux_amd64\.tar\.gz' scripts/development.sh > /dev/null \
  && rg -n '\$bin_dir/rc"' scripts/development.sh > /dev/null; then
  pass "development tooling always installs rc-cli"
else
  fail "rc-cli release install missing from development.sh"
fi

if rg -n 'resource "coder_script" "rc_pade_install"' -A6 pade.tf | rg -n 'count\s*=\s*data\.coder_workspace\.me\.start_count' > /dev/null \
  && ! rg -n 'resource "coder_script" "rc_pade_install"' -A6 pade.tf | rg -n 'local\.rc_enabled' > /dev/null; then
  pass "rc-pade install sync unit is always-on (start_count)"
else
  fail "rc_pade_install must run for every start, not only when RC is enabled"
fi

if rg -n 'install_release.*rc-pade|install_release "\$RC_PADE_DIR" rc-pade' scripts/rc-install.sh.tftpl > /dev/null \
  && rg -n 'coder exp sync complete' scripts/rc-install.sh.tftpl > /dev/null \
  && ! rg -n 'go build|archive/\$RC_PADE_COMMIT|GOMODCACHE|cmd/rc-pade' scripts/rc-install.sh.tftpl; then
  pass "rc-install is the sole checksum-pinned rc-pade installer + sync unit"
else
  fail "rc-install must install_release rc-pade and complete sync (no source build)"
fi

if rg -n 'rc-pade-.*-linux-amd64\.tar\.gz' scripts/development.sh; then
  fail "rc-pade must not also be installed from development.sh"
else
  pass "no duplicate rc-pade install in development.sh"
fi

if rg -n 'rc_pade_bind_commit' pade.tf scripts/; then
  fail "obsolete rc_pade_bind_commit pin still present"
else
  pass "obsolete rc-pade source commit pin removed"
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

if rg -n 'module\s+"rc_allowlist"' pade.tf > /dev/null \
  && rg -n 'allow_capabilities\s*=\s*module\.rc_allowlist\.allow_capabilities' pade.tf > /dev/null \
  && rg -n 'rc-inputs/allow-capabilities\.txt' pade.tf > /dev/null; then
  pass "bindings allowlist derived from allow-capabilities.txt via rc-allowlist module"
else
  fail "bindings allowlist is not derived from operator allow-capabilities.txt via rc-allowlist"
fi

if [[ -f modules/rc-allowlist/main.tf && -f modules/rc-allowlist/main.tftest.hcl ]]; then
  pass "rc-allowlist module and Terraform tests present"
else
  fail "rc-allowlist module or main.tftest.hcl missing"
fi

if rg -n 'expect_failures\s*=\s*\[var\.csv\]' modules/rc-allowlist/main.tftest.hcl > /dev/null \
  && rg -n 'rc_on_empty_segment_fails|rc_on_invalid_characters_fails|rc_on_valid_changed_allowlist' modules/rc-allowlist/main.tftest.hcl > /dev/null; then
  pass "rc-allowlist Terraform tests cover empty, empty-segment, invalid, and changed allowlists"
else
  fail "rc-allowlist Terraform tests missing required cases"
fi

if rg -n 'variable\s+"csv"' -A25 modules/rc-allowlist/main.tf | rg -n 'validation' > /dev/null \
  && ! rg -n '^check\s+"rc_allow' pade.tf > /dev/null; then
  pass "allowlist uses hard variable validation instead of advisory check"
else
  fail "allowlist still relies on advisory check or lacks variable validation"
fi

printf '== rc-allowlist terraform test ==\n'
if (
  cd modules/rc-allowlist
  terraform init -backend=false > /dev/null
  terraform test -verbose
); then
  pass "rc-allowlist terraform test"
else
  fail "rc-allowlist terraform test failed"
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
  pass "docs link to upstream Experiment 015 historical baseline"
else
  fail "missing Experiment 015 historical baseline link"
fi

if rg -n 'rc-pade/tree/main/experiments/016-published-toolchain-handoff' README.md docs/MIGRATION.md rc-inputs/SOURCE.txt > /dev/null \
  && [[ -f ../../experiments/003-published-toolchain-integration/README.md ]]; then
  pass "docs link to Experiment 016 / Experiment 003 published-toolchain path"
else
  fail "missing Experiment 016 / Experiment 003 published-toolchain links"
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

printf '== Exp016 handoff embeds ==\n'
ext_dir=rc-inputs/handoff/extensions
ext_count=0
if [[ -d "$ext_dir" ]]; then
  ext_count="$(find "$ext_dir" -maxdepth 1 -type f -name '*.yaml' | wc -l | tr -d ' ')"
fi
if [[ "$ext_count" == "1" ]] \
  && [[ -f "$ext_dir/4171f8120792887d3088e30a7bcfb6bad58f887056cedd56416937e0c3842d1d.yaml" ]]; then
  pass "single published source-control/0.2.0 extension embed present"
else
  fail "expected exactly one Exp016 extension embed (4171f812…)"
fi

if ! ls "$ext_dir"/6f74ec92*.yaml "$ext_dir"/36d3fb00*.yaml "$ext_dir"/db303fb4*.yaml "$ext_dir"/e6ab6b30*.yaml > /dev/null 2>&1; then
  pass "obsolete Exp015 multi-extension embeds absent"
else
  fail "obsolete Exp015 multi-extension embeds still present"
fi

profile_sha="$(sha256sum rc-inputs/handoff/profile.yaml | awk '{print $1}')"
pub_sha="$(sha256sum rc-inputs/trusted.pub | awk '{print $1}')"
policy_sha="$(sha256sum rc-inputs/policy.yaml | awk '{print $1}')"
if [[ "$profile_sha" == "d7500e073999c659779e5234edb48b16de4ceddf2ca8903fce88d95e0b6fb214" ]] \
  && [[ "$pub_sha" == "854f876794dff01a3fa950b2f566e5cab10b75742e5b43013262852b431c5a77" ]] \
  && [[ "$policy_sha" == "f726373b243074d45928a1f009ff3a37127d4a3f6ea4d5a3011c7c218cf622dc" ]] \
  && rg -n 'kind:\s*rc\.source_control' rc-inputs/policy.yaml > /dev/null; then
  pass "Exp016 profile/trust/policy digests and rc.source_control match"
else
  fail "Exp016 handoff digests or projection kind drifted"
fi

if [[ ! -e rc-inputs/signer.key ]] && ! find rc-inputs -name 'signer.key' | grep -q .; then
  pass "no private signer.key under rc-inputs"
else
  fail "private signer.key must not be present under rc-inputs"
fi

if rg -n 'rc_demos_commit\s*=\s*"8d1231b73a471e2d2b5fa272719aac235bef95f6"' pade.tf > /dev/null \
  && ! rg -n 'rc_go_rc_profiler_commit|fetching_go_rc_profiler|GO_PROFILER_COMMIT' pade.tf scripts/rc-verify.sh.tftpl > /dev/null; then
  pass "verifier pins rc-demos 8d1231b without go-rc-profiler fetch"
else
  fail "rc-demos / go-rc-profiler pins incorrect"
fi

if rg -n 'rc_go_version\s*=\s*"1\.27\.4"' pade.tf > /dev/null \
  && rg -n '7226736c2339719cda28fbf3a54d71aa63bcefe376e98cef00034268dab24840' pade.tf > /dev/null; then
  pass "shared Go toolchain pinned to 1.27.4"
else
  fail "Go 1.27.4 pin missing"
fi

if rg -n 'pade_version\s*=\s*"v0\.4\.3"' pade.tf > /dev/null; then
  pass "template overrides PADE Consumer to v0.4.3"
else
  fail "pade_version must be v0.4.3 in the maintained template"
fi

if rg -n 'rc_input_ext_common_b64|rc_input_ext_env_b64|rc_input_ext_ga_b64' pade.tf; then
  fail "obsolete multi-extension filebase64 locals still present"
else
  pass "pade.tf embeds only the Exp016 source-control extension"
fi

printf '== mise release artifact ==\n'
if rg -n 'mise-.*-linux-x64\.tar\.gz' scripts/development.sh > /dev/null \
  && ! rg -n 'mise-[^[:space:]]*-linux-x64"' scripts/development.sh > /dev/null; then
  pass "development tooling installs compressed mise linux-x64 tar.gz"
else
  fail "mise must use the compressed linux-x64.tar.gz artifact under the download bound"
fi

printf '== rc release artifacts ==\n'
if rg -n 'rc_cli_version=0\.6\.3' scripts/development.sh > /dev/null \
  && rg -n 'rc-cli_\$\{rc_cli_version\}_linux_amd64\.tar\.gz' scripts/development.sh > /dev/null \
  && rg -n 'rc_pade_version\s*=\s*"v0\.1\.0"' pade.tf > /dev/null \
  && rg -n 'rc_pade_sha256\s*=\s*"ffe7d8ab8a7725855b13be656def5f013ff6c8ed93cc739ece98cfde9185598b"' pade.tf > /dev/null \
  && rg -n 'rc-pade-\$RC_PADE_VERSION-linux-amd64\.tar\.gz' scripts/rc-install.sh.tftpl > /dev/null; then
  pass "rc-cli v0.6.3 and rc-pade v0.1.0 release pins present"
else
  fail "rc-cli / rc-pade version pins missing or drifted"
fi

printf '== Codex permission provisioning ==\n'
if rg -n 'scripts/codex-permissions.sh' development.tf > /dev/null \
  && rg -n 'provision_codex_permissions' scripts/development.sh > /dev/null \
  && ! rg -n 'BASH_SOURCE' scripts/codex-permissions.sh > /dev/null \
  && awk '/ln -sfn "\$codex_dir\/bin\/codex"/ {codex=NR} /provision_codex_permissions/ {prov=NR} /cursor_version=/ {cursor=NR} END {exit !(codex && prov && cursor && codex < prov && prov < cursor)}' scripts/development.sh \
  && ! rg -n 'default_permissions|gce-workspace|codex-permissions' ../../modules/pade > /dev/null; then
  pass "Codex permissions stay in the GCE template startup path"
else
  fail "Codex permission provisioning missing from the template or leaked into the Registry module"
fi

if bash tests/codex_permissions.sh; then
  pass "Codex permission provisioning regressions"
else
  fail "Codex permission provisioning regressions failed"
fi

printf '== install_release smoke ==\n'
if bash tests/install_release.sh; then
  pass "install_release credential-free smoke"
else
  fail "install_release smoke failed"
fi

printf '== rc-pade install sync regressions ==\n'
if bash tests/rc_pade_install.sh; then
  pass "rc-pade install sync regressions"
else
  fail "rc-pade install sync regressions failed"
fi

printf '== rc-verify executable regressions ==\n'
if bash tests/rc_verify.sh; then
  pass "rc-verify executable regressions (automated; not live acceptance)"
else
  fail "rc-verify executable regressions failed"
fi

if ((failures > 0)); then
  printf '\n%d failure(s)\n' "$failures" >&2
  exit 1
fi
printf '\nAll static checks passed.\n'
