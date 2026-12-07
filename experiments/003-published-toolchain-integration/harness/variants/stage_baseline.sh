#!/usr/bin/env bash
# Stage an unmodified Exp016-embed copy of gcp-development for acceptance.
set -euo pipefail

# shellcheck source=../lib/template.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/template.sh"

DEST="${1:-$STAGE_ROOT/baseline}"
stage_copy_baseline "$DEST"
say "staged baseline at $DEST"
printf '%s\n' "$DEST"
