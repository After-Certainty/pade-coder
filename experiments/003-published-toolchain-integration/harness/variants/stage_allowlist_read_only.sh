#!/usr/bin/env bash
# Stage baseline with allowlist narrowed to github.repo.read (policy still projects write).
set -euo pipefail

# shellcheck source=../lib/template.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/template.sh"

DEST="${1:-$STAGE_ROOT/allowlist-read-only}"
stage_copy_baseline "$DEST"

# Operator allowlist only — Exp016 handoff / policy unchanged.
printf 'github.repo.read\n' >"$DEST/rc-inputs/allow-capabilities.txt"

# Sanity: policy still mentions write projection.
grep -q 'github.repo.write' "$DEST/rc-inputs/policy.yaml" \
  || die "policy unexpectedly missing github.repo.write projection"

# Handoff signature must remain byte-identical to canonical Exp016.
cmp -s \
  "$TEMPLATE_SRC/rc-inputs/handoff/evidence.sig" \
  "$DEST/rc-inputs/handoff/evidence.sig" \
  || die "handoff signature must remain unchanged for allowlist variant"

say "staged allowlist-read-only at $DEST"
printf '%s\n' "$DEST"
