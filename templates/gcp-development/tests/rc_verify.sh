#!/usr/bin/env bash
# Credential-free executable regressions for the trusted-RC handoff verifier.
# Builds the pinned rc-demos verifier via the rendered rc-verify.sh.tftpl path.
# Distinguishes this automated check from live GCE/broker acceptance.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"

EXPECTED_PROFILE_SHA256="d7500e073999c659779e5234edb48b16de4ceddf2ca8903fce88d95e0b6fb214"
RC_DEMOS_COMMIT="8d1231b73a471e2d2b5fa272719aac235bef95f6"
GO_VERSION="$(rg -o --no-filename 'rc_go_version\s*=\s*"([^"]+)"' -r '$1' "$root/pade.tf")"
GO_SHA256="$(rg -o --no-filename 'rc_go_sha256\s*=\s*"([^"]+)"' -r '$1' "$root/pade.tf")"

shim_dir="$(mktemp -d)"
work_dir="$(mktemp -d)"
trap 'rm -rf "$shim_dir" "$work_dir"' EXIT

# macOS may lack util-linux flock.
if ! command -v flock > /dev/null 2>&1; then
  printf '#!/bin/sh\nshift\nexec "$@"\n' > "$shim_dir/flock"
  chmod +x "$shim_dir/flock"
fi

# Record coder exp sync lifecycle; never talk to a real Coder deployment.
# POSIX sh only: Ubuntu CI uses dash for #!/bin/sh.
cat > "$shim_dir/coder" << 'EOF'
#!/bin/sh
set -eu
log="${CODER_SYNC_LOG:?}"
printf '%s\n' "$*" >> "$log"
case "${1-} ${2-}" in
  "exp sync")
    op="${3-}"
    name="${4-}"
    case "$op" in
      start|complete|want) ;;
      *)
        printf 'unexpected coder exp sync op: %s\n' "$op" >&2
        exit 2
        ;;
    esac
    if [ -z "$name" ]; then
      printf 'missing sync name\n' >&2
      exit 2
    fi
    ;;
  *)
    printf 'unexpected coder invocation: %s\n' "$*" >&2
    exit 2
    ;;
esac
EOF
chmod +x "$shim_dir/coder"

export PATH="$shim_dir:$PATH"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

pass() {
  printf 'PASS: %s\n' "$*"
}

render_verify_script() {
  local out="$1"
  local sig_src="$2"

  RC_ROOT="$root" \
    OUT_PATH="$out" \
    SIG_SRC="$sig_src" \
    GO_VERSION="$GO_VERSION" \
    GO_SHA256="$GO_SHA256" \
    RC_DEMOS_COMMIT="$RC_DEMOS_COMMIT" \
    python3 << 'PY'
import base64
import os
import pathlib

root = pathlib.Path(os.environ["RC_ROOT"])
out = pathlib.Path(os.environ["OUT_PATH"])
sig_src = pathlib.Path(os.environ["SIG_SRC"])

def b64(path: pathlib.Path) -> str:
    return base64.b64encode(path.read_bytes()).decode("ascii")

replacements = {
    "${go_version}": os.environ["GO_VERSION"],
    "${go_sha256}": os.environ["GO_SHA256"],
    "${bindings_path}": "~/.config/pade/coder-bindings.yaml",
    "${pade_scripts}": "after-certainty-pade-install after-certainty-pade-bindings",
    "${rc_demos_commit}": os.environ["RC_DEMOS_COMMIT"],
    "${rc_input_handoff_profile_b64}": b64(root / "rc-inputs/handoff/profile.yaml"),
    "${rc_input_handoff_evidence_b64}": b64(root / "rc-inputs/handoff/evidence.json"),
    "${rc_input_handoff_signature_b64}": b64(sig_src),
    "${rc_input_ext_sc_b64}": b64(
        root
        / "rc-inputs/handoff/extensions/4171f8120792887d3088e30a7bcfb6bad58f887056cedd56416937e0c3842d1d.yaml"
    ),
    "${rc_input_trusted_pub_b64}": b64(root / "rc-inputs/trusted.pub"),
    "${rc_input_policy_b64}": b64(root / "rc-inputs/policy.yaml"),
    "${rc_input_allow_b64}": b64(root / "rc-inputs/allow-capabilities.txt"),
    "${rc_input_source_b64}": b64(root / "rc-inputs/SOURCE.txt"),
    "${rc_input_verify_main_b64}": b64(root / "rc-inputs/verify-handoff/main.go"),
}

releases = (root / "scripts/releases.sh").read_text()
go_toolchain = (root / "scripts/go-toolchain.sh.tftpl").read_text()
verify = (root / "scripts/rc-verify.sh.tftpl").read_text()
body = releases + "\n" + go_toolchain + "\n" + verify
for key, value in replacements.items():
    if key not in body:
        raise SystemExit(f"missing template key {key}")
    body = body.replace(key, value)
# releases.sh uses bash ${...} expansions; only Terraform tftpl keys must be gone.
import re
leftover = sorted(set(re.findall(
    r"\$\{(?:bindings_path|pade_scripts|rc_[a-z0-9_]+|go_version|go_sha256)\}",
    body,
)))
if leftover:
    raise SystemExit(f"unsubstituted template tokens remain: {leftover}")

out.write_text("#!/usr/bin/env bash\nset -euo pipefail\n" + body)
out.chmod(0o755)
PY
}

assert_sync_want_start_complete() {
  local log="$1"
  local lines
  mapfile -t lines < "$log"
  [[ "${#lines[@]}" -eq 3 ]] || fail "expected 3 sync lines, got ${#lines[@]}: $(cat "$log")"
  [[ "${lines[0]}" == "exp sync want after-certainty-rc-trusted-bindings after-certainty-pade-install after-certainty-pade-bindings" ]] \
    || fail "unexpected sync want: ${lines[0]}"
  [[ "${lines[1]}" == "exp sync start after-certainty-rc-trusted-bindings" ]] \
    || fail "unexpected sync start: ${lines[1]}"
  [[ "${lines[2]}" == "exp sync complete after-certainty-rc-trusted-bindings" ]] \
    || fail "unexpected sync complete: ${lines[2]}"
}

assert_no_sync_complete() {
  local log="$1"
  if grep -q 'exp sync complete' "$log"; then
    fail "sync complete must not be recorded on verify failure: $(cat "$log")"
  fi
  grep -q 'exp sync start after-certainty-rc-trusted-bindings' "$log" \
    || fail "expected sync start before failure"
}

assert_empty_bindings() {
  local path="$1"
  [[ -f "$path" ]] || fail "bindings missing at $path"
  grep -q 'capabilities: {}' "$path" || fail "bindings not empty: $(cat "$path")"
  ! grep -q 'github.repo' "$path" || fail "stale capability remained in bindings"
}

printf '== rc-verify executable regressions ==\n'
printf 'NOTE: automated Checkpoint A coverage; not live GCE/broker acceptance\n'

# --- Success path: genuine Exp016 embeds ---
home_ok="$(mktemp -d)"
script_ok="$work_dir/rc-verify-ok.sh"
export HOME="$home_ok"
export CODER_SYNC_LOG="$home_ok/coder-sync.log"
: > "$CODER_SYNC_LOG"
mkdir -p "$HOME/.config/pade"
# Preseed non-empty bindings; verify must clear before trust.
cat > "$HOME/.config/pade/coder-bindings.yaml" << 'EOF'
version: "0.1"
capabilities:
  github.repo.read:
    access: read
EOF

render_verify_script "$script_ok" "$root/rc-inputs/handoff/evidence.sig"
set +e
bash "$script_ok"
ok_rc=$?
set -e
[[ "$ok_rc" -eq 0 ]] || fail "genuine bundle verify exited $ok_rc"

verified="$HOME/.config/pade/rc-downstream/verified-profile.yaml"
[[ -f "$verified" ]] || fail "verified-profile.yaml missing after success"
verified_sha="$(sha256sum "$verified" | awk '{print $1}')"
[[ "$verified_sha" == "$EXPECTED_PROFILE_SHA256" ]] \
  || fail "verified profile digest want=$EXPECTED_PROFILE_SHA256 got=$verified_sha"
cmp -s "$verified" "$root/rc-inputs/handoff/profile.yaml" \
  || fail "verified profile bytes differ from embedded Exp016 profile.yaml"
[[ -f "$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs/verify.ok" ]] \
  || fail "verify.ok missing after success"
[[ -f "$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs/handoff.ok" ]] \
  || fail "handoff.ok missing after success"
assert_sync_want_start_complete "$CODER_SYNC_LOG"
assert_empty_bindings "$HOME/.config/pade/coder-bindings.yaml"
pass "genuine Exp016 bundle verifies byte-identical Profile and completes sync"

# --- Failure path: corrupted signature ---
home_bad="$(mktemp -d)"
script_bad="$work_dir/rc-verify-bad.sh"
bad_sig="$work_dir/evidence.sig.corrupted"
cp "$root/rc-inputs/handoff/evidence.sig" "$bad_sig"
python3 - "$bad_sig" << 'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
data = bytearray(path.read_bytes())
if len(data) != 64:
    raise SystemExit(f"expected 64-byte signature, got {len(data)}")
data[0] ^= 0xFF
path.write_bytes(bytes(data))
PY

export HOME="$home_bad"
export CODER_SYNC_LOG="$home_bad/coder-sync.log"
: > "$CODER_SYNC_LOG"
mkdir -p "$HOME/.config/pade/rc-downstream"
cat > "$HOME/.config/pade/coder-bindings.yaml" << 'EOF'
version: "0.1"
capabilities:
  github.repo.write:
    access: write
EOF
# Stale verified output from a prior run must be removed on failure.
printf 'stale\n' > "$HOME/.config/pade/rc-downstream/verified-profile.yaml"

render_verify_script "$script_bad" "$bad_sig"
set +e
bash "$script_bad"
bad_rc=$?
set -e
[[ "$bad_rc" -ne 0 ]] || fail "corrupted signature unexpectedly succeeded"

assert_empty_bindings "$HOME/.config/pade/coder-bindings.yaml"
[[ ! -e "$HOME/.config/pade/rc-downstream/verified-profile.yaml" ]] \
  || fail "stale verified-profile.yaml remained after corrupted signature"
[[ ! -e "$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs/verify.ok" ]] \
  || fail "verify.ok must not exist after failure"
[[ ! -e "$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs/handoff.ok" ]] \
  || fail "handoff.ok must not exist after failure"
assert_no_sync_complete "$CODER_SYNC_LOG"
if ! grep -Eq 'sync_complete_skipped_after_failure|untrusted_handoff' \
  "$HOME/.coder-modules/after-certainty/rc-trusted-bindings/logs/run.log"; then
  fail "failure log missing untrusted/fail-closed marker"
fi
pass "corrupted signature fail-closes bindings, drops verified output, skips sync complete"

printf '\nrc_verify executable regressions passed.\n'
