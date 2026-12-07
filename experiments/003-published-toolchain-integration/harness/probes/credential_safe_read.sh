#!/usr/bin/env bash
# Credential-safe GitHub read probe (Experiment 003 / Exp016 constraints).
#
# - Material only from pade exec (GITHUB_TOKEN)
# - Unset ambient GITHUB_TOKEN / GH_TOKEN before and around curl
# - Fixed allowlisted origin https://api.github.com
# - curl -q, --proto '=https', --max-redirs 0
# - Token via 0600 header file (-H @file), never argv
# - Clean up header file; never print credentials; never call ambient gh
set -euo pipefail

die() { echo "credential_safe_read: $*" >&2; exit 1; }

TARGET_REPO="${PADE_CODER_TARGET_REPO:-After-Certainty/after-certainty}"
SESSION="${PADE_SESSION:-$HOME/.config/pade/rc-downstream/development-session.yaml}"
BINDINGS="${PADE_BINDINGS:-$HOME/.config/pade/coder-bindings.yaml}"
ORIGIN="https://api.github.com"

command -v pade >/dev/null || die "pade missing"
command -v curl >/dev/null || die "curl missing"
test -f "$SESSION" || die "DevelopmentSession missing: $SESSION"
test -f "$BINDINGS" || die "bindings missing: $BINDINGS"

pade_v="$(pade --version)"
[[ "$pade_v" == "pade version v0.4.2 ("* ]] || die "expected PADE v0.4.2, got: $pade_v"

pade validate -f "$SESSION" >/dev/null

# Refuse non-allowlisted origins before any credential material exists.
[[ "$ORIGIN" == "https://api.github.com" ]] || die "refusing non-allowlisted origin"

HDR=""
cleanup() {
  if [[ -n "${HDR:-}" && -e "$HDR" ]]; then
    rm -f "$HDR"
  fi
}
trap cleanup EXIT

# Clear ambient provider credentials for the entire pade exec tree.
set +e
out="$(
  env -u GITHUB_TOKEN -u GH_TOKEN \
    pade exec -f "$SESSION" --bindings "$BINDINGS" \
      --capability github.repo.read --quiet -- \
      bash -eu -c '
        set -euo pipefail
        ORIGIN="https://api.github.com"
        TARGET_REPO="'"$TARGET_REPO"'"
        test -n "${GITHUB_TOKEN:-}" || { echo "NO_MATERIAL" >&2; exit 2; }
        # Never call ambient gh.
        if command -v gh >/dev/null 2>&1; then
          : # present is fine; must not be used
        fi
        HDR="$(mktemp)"
        chmod 0600 "$HDR"
        # Write Authorization header only into the tempfile; never echo token.
        printf "Authorization: Bearer %s\n" "$GITHUB_TOKEN" >"$HDR"
        # Drop token from this shell environment before curl.
        unset GITHUB_TOKEN GH_TOKEN
        code="$(
          env -u GITHUB_TOKEN -u GH_TOKEN \
            curl -q -sS -o /tmp/exp003-gh-read.body -w "%{http_code}" \
              --proto "=https" --max-redirs 0 \
              -H @"$HDR" \
              -H "Accept: application/vnd.github+json" \
              "$ORIGIN/repos/$TARGET_REPO"
        )"
        rm -f "$HDR"
        if [[ "$code" != "200" ]]; then
          echo "HTTP_$code" >&2
          exit 1
        fi
        grep -q "\"full_name\": \"$TARGET_REPO\"" /tmp/exp003-gh-read.body \
          || { echo "REPO_MISMATCH" >&2; exit 1; }
        rm -f /tmp/exp003-gh-read.body
        echo "READ_OK"
      '
)"
rc=$?
set -e

# Sanitize: never leave body/token artifacts.
rm -f /tmp/exp003-gh-read.body 2>/dev/null || true

[[ "$rc" -eq 0 ]] || die "read probe failed rc=$rc out=$out"
printf '%s\n' "$out" | grep -q 'READ_OK' || die "READ_OK missing: $out"
# Ensure we did not echo a token-looking string.
printf '%s\n' "$out" | grep -Eqi 'gh[pousr]_|Bearer eyJ' && die "possible credential leak in output"
echo "CREDENTIAL_SAFE_READ_OK"
