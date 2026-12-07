#!/usr/bin/env bash
# Run credential-free Exp003 harness unit tests.
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
chmod +x "$TESTS_DIR"/mock_coder.sh \
  "$TESTS_DIR"/test_ownership_cleanup.sh \
  "$TESTS_DIR"/test_probes.sh

echo "=== Exp003 harness unit tests ==="
"$TESTS_DIR/test_ownership_cleanup.sh"
echo
"$TESTS_DIR/test_probes.sh"
echo
echo "=== All Exp003 harness unit tests passed ==="
