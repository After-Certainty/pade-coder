#!/usr/bin/env bash
# Stage baseline with operator policy that does not cover rc.source_control demand.
# Canonical Exp016 handoff bytes and allowlist remain unchanged.
set -euo pipefail

# shellcheck source=../lib/template.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/template.sh"

DEST="${1:-$STAGE_ROOT/unsupported-demand}"
stage_copy_baseline "$DEST"

cat >"$DEST/rc-inputs/policy.yaml" <<'EOF'
# Experiment 003 acceptance variant: empty rules so verified demand has no
# covering projection (unsupported / no projection rule matches).
apiVersion: rc-pade.local/v1alpha1
kind: ProjectionPolicy
rules: []
EOF

cmp -s \
  "$TEMPLATE_SRC/rc-inputs/handoff/evidence.sig" \
  "$DEST/rc-inputs/handoff/evidence.sig" \
  || die "handoff signature must remain unchanged for unsupported-demand variant"

cmp -s \
  "$TEMPLATE_SRC/rc-inputs/allow-capabilities.txt" \
  "$DEST/rc-inputs/allow-capabilities.txt" \
  || die "allowlist must remain unchanged for unsupported-demand variant"

say "staged unsupported-demand at $DEST"
printf '%s\n' "$DEST"
