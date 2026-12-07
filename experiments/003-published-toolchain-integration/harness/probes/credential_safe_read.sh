#!/usr/bin/env bash
# Credential-safe GitHub read probe (Experiment 003 / Exp016 constraints).
#
# - Material only from pade exec (GITHUB_TOKEN)
# - Unset ambient GITHUB_TOKEN / GH_TOKEN before and around curl
# - Fixed allowlisted origin https://api.github.com
# - curl -q, --proto '=https', --max-redirs 0
# - Token via 0600 header file (-H @file), never argv
# - Child installs EXIT/INT/TERM trap before creating temp credential material
# - Never print credentials; never call ambient gh
set -euo pipefail

die() { echo "credential_safe_read: $*" >&2; exit 1; }

TARGET_REPO="${PADE_CODER_TARGET_REPO:-After-Certainty/after-certainty}"
SESSION="${PADE_SESSION:-$HOME/.config/pade/rc-downstream/development-session.yaml}"
BINDINGS="${PADE_BINDINGS:-$HOME/.config/pade/coder-bindings.yaml}"
ORIGIN="https://api.github.com"

# Validate owner/repo before any credential material exists.
[[ "$TARGET_REPO" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] \
  || die "invalid TARGET_REPO syntax (expected owner/repo): refusing"
[[ "$ORIGIN" == "https://api.github.com" ]] || die "refusing non-allowlisted origin"

command -v pade >/dev/null || die "pade missing"
command -v curl >/dev/null || die "curl missing"
test -f "$SESSION" || die "DevelopmentSession missing: $SESSION"
test -f "$BINDINGS" || die "bindings missing: $BINDINGS"

pade_v="$(pade --version)"
[[ "$pade_v" == "pade version v0.4.2 ("* ]] || die "expected PADE v0.4.2, got: $pade_v"

pade validate -f "$SESSION" >/dev/null

# Child receives TARGET_REPO as $1 (never interpolate into bash -c source).
# Cleanup trap lives inside the child before any tempfile is created.
set +e
# Capture stdout+stderr separately; never emit raw broker/child stderr.
combined="$(
  env -u GITHUB_TOKEN -u GH_TOKEN \
    pade exec -f "$SESSION" --bindings "$BINDINGS" \
      --capability github.repo.read --quiet -- \
      bash -eu -s -- "$TARGET_REPO" <<'CHILD' 2>&1
set -euo pipefail
TARGET_REPO="$1"
ORIGIN="https://api.github.com"
[[ "$TARGET_REPO" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || {
  echo "CLASS:BAD_REPO" >&2
  exit 2
}
[[ "$ORIGIN" == "https://api.github.com" ]] || {
  echo "CLASS:BAD_ORIGIN" >&2
  exit 2
}

WORKDIR=""
cleanup_child() {
  if [[ -n "${WORKDIR:-}" && -d "$WORKDIR" ]]; then
    rm -rf "$WORKDIR"
  fi
}
trap cleanup_child EXIT INT TERM

test -n "${GITHUB_TOKEN:-}" || { echo "CLASS:NO_MATERIAL" >&2; exit 2; }

umask 077
WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/exp003-cred.XXXXXX")"
chmod 0700 "$WORKDIR"
HDR="$WORKDIR/auth.hdr"
BODY="$WORKDIR/body.json"

# Write Authorization header only into the tempfile; never echo token.
printf "Authorization: Bearer %s\n" "$GITHUB_TOKEN" >"$HDR"
chmod 0600 "$HDR"
# Drop token from this shell environment before curl.
unset GITHUB_TOKEN GH_TOKEN

code="$(
  env -u GITHUB_TOKEN -u GH_TOKEN \
    curl -q -sS -o "$BODY" -w "%{http_code}" \
      --proto "=https" --max-redirs 0 \
      -H @"$HDR" \
      -H "Accept: application/vnd.github+json" \
      "$ORIGIN/repos/$TARGET_REPO"
)"
# Scrub header immediately after use (trap also removes WORKDIR).
rm -f "$HDR"

if [[ "$code" != "200" ]]; then
  echo "CLASS:HTTP_$code" >&2
  exit 1
fi
grep -q "\"full_name\": \"$TARGET_REPO\"" "$BODY" \
  || { echo "CLASS:REPO_MISMATCH" >&2; exit 1; }
echo "READ_OK"
CHILD
)"
rc=$?
set -e

if [[ "$rc" -ne 0 ]]; then
  # Emit only a safe classification token if present; never raw provider text.
  class="$(printf '%s\n' "$combined" | grep -Eo 'CLASS:[A-Z0-9_]+' | tail -1 || true)"
  if [[ -n "$class" ]]; then
    die "read probe failed rc=$rc ($class)"
  fi
  die "read probe failed rc=$rc"
fi
printf '%s\n' "$combined" | grep -q 'READ_OK' || die "READ_OK missing"
printf '%s\n' "$combined" | grep -Eqi 'gh[pousr]_|Bearer eyJ' && die "possible credential leak in output"
echo "CREDENTIAL_SAFE_READ_OK"
