#!/usr/bin/env bash
# Remote probe: SSH/general tooling remain available (fail-closed access).
set -euo pipefail

die() { echo "tools_available: $*" >&2; exit 1; }

# Ensure Mise shims are visible in non-interactive login shells.
export PATH="${HOME}/.local/bin:${HOME}/.local/share/mise/shims:${PATH}"
if command -v mise >/dev/null 2>&1; then
  eval "$(mise activate bash --shims 2>/dev/null || mise activate bash 2>/dev/null || true)"
fi

command -v git >/dev/null || die "git missing"
command -v curl >/dev/null || die "curl missing"
command -v jq >/dev/null || die "jq missing"
command -v tmux >/dev/null || die "tmux missing"
command -v rc >/dev/null || die "rc missing"
command -v rc-pade >/dev/null || die "rc-pade missing"
command -v pade >/dev/null || die "pade missing"

# Mise-managed tools — required once development bootstrap has finished.
type node >/dev/null 2>&1 || die "node not on PATH"
type python >/dev/null 2>&1 || die "python not on PATH"

echo "git=$(git --version)"
echo "tmux=$(tmux -V)"
echo "node=$(node --version 2>/dev/null || true)"
echo "python=$(python --version 2>/dev/null || true)"
echo "rc=$(rc --version)"
echo "rc-pade=$(rc-pade --version)"
echo "pade=$(pade --version)"
echo "TOOLS_OK"
