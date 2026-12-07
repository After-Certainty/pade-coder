#!/usr/bin/env bash
# Stage baseline with byte-flipped Exp016 evidence.sig (crypto rejection).
set -euo pipefail

# shellcheck source=../lib/template.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/template.sh"

DEST="${1:-$STAGE_ROOT/corrupt-sig}"
stage_copy_baseline "$DEST"

SIG="$DEST/rc-inputs/handoff/evidence.sig"
python3 - "$SIG" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
data = bytearray(path.read_bytes())
if len(data) != 64:
    raise SystemExit(f"expected 64-byte signature, got {len(data)}")
data[0] ^= 0xFF
path.write_bytes(bytes(data))
print(f"corrupted evidence.sig byte0 flip; sha256 follows")
PY
# Confirm bytes differ from canonical.
python3 - "$TEMPLATE_SRC/rc-inputs/handoff/evidence.sig" "$SIG" <<'PY'
import pathlib, sys, hashlib
a = pathlib.Path(sys.argv[1]).read_bytes()
b = pathlib.Path(sys.argv[2]).read_bytes()
assert a != b, "corrupt sig unexpectedly identical to canonical"
assert len(b) == 64
print("canonical_sha256", hashlib.sha256(a).hexdigest())
print("corrupt_sha256", hashlib.sha256(b).hexdigest())
PY

say "staged corrupt-sig at $DEST"
printf '%s\n' "$DEST"
