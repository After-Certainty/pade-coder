# Invoked as the workspace user by a nonblocking Coder startup script.
# shellcheck shell=bash

releases="$HOME/.local/share/coder-development/releases"
bin_dir="$HOME/.local/bin"
mkdir -p "$bin_dir"

mise_version=v2026.11.15
mise_dir="$releases/mise-$mise_version"
# Compressed release stays under the 100 MiB download bound (uncompressed exceeds it).
install_release "$mise_dir" bin/mise \
  "https://github.com/jdx/mise/releases/download/$mise_version/mise-$mise_version-linux-x64.tar.gz" \
  5f70c8b281b4b1d1a4e69c4e80ae9f41c3fe80c5adaf7078ea11411a43e2dd5d 1 100
ln -sfn "$mise_dir/bin/mise" "$bin_dir/mise"

# Use only the template's global defaults for bootstrap. A project can still
# override the defaults in normal interactive use after trusting its config.
(
  cd /
  export MISE_CONFIG_DIR=/etc/mise
  export MISE_GLOBAL_CONFIG_FILE=/etc/mise/config.toml
  export MISE_SELF_UPDATE_AUTO=false
  export MISE_DISABLE_UPDATE_WARNING=1
  "$bin_dir/mise" install --locked --jobs 1
)

install_workspace_go
ln -sfn "$GO_ROOT/bin/go" "$bin_dir/go"
ln -sfn "$GO_ROOT/bin/gofmt" "$bin_dir/gofmt"

codex_version=0.174.0
codex_dir="$releases/codex-$codex_version"
install_release "$codex_dir" bin/codex \
  "https://github.com/openai/codex/releases/download/rust-v$codex_version/codex-package-x86_64-unknown-linux-musl.tar.gz" \
  c354d08714521549f1b7f68de00c1eceab1672ef621f421e803ba056a7a51013 0 220
ln -sfn "$codex_dir/bin/codex" "$bin_dir/codex"

cursor_version=2026.12.04-3564be9
cursor_dir="$releases/cursor-$cursor_version"
install_release "$cursor_dir" cursor-agent \
  "https://downloads.cursor.com/lab/$cursor_version/linux/x64/agent-cli-package.tar.gz" \
  49a6a2d2c1aa87ad1156d1e639bdefc679c698e90191f7ef591803824063bc68 1 220
ln -sfn "$cursor_dir/cursor-agent" "$bin_dir/cursor-agent"
ln -sfn "$cursor_dir/cursor-agent" "$bin_dir/agent"

# Always-on RC CLIs for general development (independent of trusted RC bindings).
# Profile validate (rc) is not signed-handoff verification and is not wired into bind.
rc_cli_version=0.6.3
rc_cli_dir="$releases/rc-cli-$rc_cli_version"
install_release "$rc_cli_dir" bin/rc \
  "https://github.com/runtimeconditions/rc-cli/releases/download/v$rc_cli_version/rc-cli_${rc_cli_version}_linux_amd64.tar.gz" \
  87d00b966e67b2440a6fe9f154253b06e96d42d5363986895d0dda29f42342d1 0 32
ln -sfn "$rc_cli_dir/bin/rc" "$bin_dir/rc"

rc_pade_version=v0.1.0
rc_pade_dir="$releases/rc-pade-$rc_pade_version"
install_release "$rc_pade_dir" rc-pade \
  "https://github.com/After-Certainty/rc-pade/releases/download/$rc_pade_version/rc-pade-$rc_pade_version-linux-amd64.tar.gz" \
  ffe7d8ab8a7725855b13be656def5f013ff6c8ed93cc739ece98cfde9185598b 0 32
ln -sfn "$rc_pade_dir/rc-pade" "$bin_dir/rc-pade"
