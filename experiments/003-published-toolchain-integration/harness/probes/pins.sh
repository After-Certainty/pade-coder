#!/usr/bin/env bash
# Remote probe: published toolchain pins.
set -euo pipefail

die() { echo "pins: $*" >&2; exit 1; }

export PATH="${HOME}/.local/bin:${HOME}/.local/share/mise/shims:${PATH}"

command -v pade >/dev/null || die "pade missing"
command -v rc >/dev/null || die "rc missing"
command -v rc-pade >/dev/null || die "rc-pade missing"
command -v go >/dev/null || die "go missing"

pade_v="$(pade --version)"
rc_v="$(rc --version)"
rcp_v="$(rc-pade --version)"
go_v="$(go version)"

echo "pade: $pade_v"
echo "rc: $rc_v"
echo "rc-pade: $rcp_v"
echo "go: $go_v"

[[ "$pade_v" == "pade version v0.4.2 ("* ]] || die "expected PADE v0.4.2, got: $pade_v"
[[ "$rc_v" == *v0.6.3* ]] || die "expected rc v0.6.3, got: $rc_v"
[[ "$rcp_v" == *v0.1.0* ]] || die "expected rc-pade v0.1.0, got: $rcp_v"
[[ "$go_v" == *go1.27.4* ]] || die "expected go1.27.4, got: $go_v"

# Registry module pin is a template HCL fact; assert consumer binary matches override.
echo "PINS_OK"
