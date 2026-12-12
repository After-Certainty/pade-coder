# Experiment 003 — published toolchain and Registry integration

## Status

**Experiment 003 complete (2026-12-07).** Final live acceptance closed the four
remaining gates via an isolated Mac→Coder harness (`harness/`) against a
temporary `gcp-acceptance-*` template/workspace. Historical sanitized evidence
from that live run: [`evidence/RUN.md`](evidence/RUN.md). The harness was
afterward hardened for unique per-run ownership, fail-closed cleanup, and
stricter probe classification (see [`harness/README.md`](harness/README.md));
those strengthen subsequent runs without rewriting the historical gate record.
Dogfood checkpoint evidence from 2026-12-06 on `gcp-dev` remains below for
provenance.

### Later Consumer pin (2026-12-12)

PADE **v0.4.3** is now the maintained template/module Consumer default. That
release adds workload identity discovery and does not change the broker
protocol. On 2026-12-12, `gcp-dev` installed checksum-verified released
`pade` v0.4.3 (`da6ffc9`), kept explicit `identity: gce`, detected GCE
identity without minting credentials during `--detect`, and proved
`github.repo.read` authorize / `github.repo.write` deny against the currently
deployed broker. Codex and Cursor Agent both invoked the same Consumer and
`PADE_BINDINGS`. This note is additional dated evidence. It does **not**
rewrite the 2026-12-06 / 2026-12-07 v0.4.2 Experiment 003 live records.

Do **not** treat this directory as a second independent live provenance trail
for the published-vocabulary handoff. Canonical producer evidence (checkpoints,
digests, producer-bundle) lives in
[`rc-pade` Experiment 016](https://github.com/After-Certainty/rc-pade/tree/main/experiments/016-published-toolchain-handoff).
Do not copy rc-pade provenance YAML into this repository.

## Question

Can a fresh GCE-backed Coder workspace consume trusted Runtime Conditions demand
through independently released tooling and the published Coder Registry PADE
module:

```text
Published RC workload declarations
        ↓
Released RC profiling tooling (rc-cli)
        ↓
Generated Profile
        ↓
Published extension resolution and validation
        ↓
Signed validation handoff (Exp016 producer-bundle)
        ↓
Durable operator-controlled artifact delivery (template-embedded rc-inputs)
        ↓
Fresh Coder workspace
        ↓
Independent handoff verification
        ↓
Exact verified Profile bytes
        ↓
Released rc-pade bind --verified-profile
        ↓
Registry PADE module-managed bindings
        ↓
Released PADE Consumer
        ↓
GCE workload identity
        ↓
Deployed broker
        ↓
Authorized capability fulfillment
```

without:

- manually staged binaries, bindings, or credentials;
- rebuilding released `rc-pade` or PADE from source;
- mandatory RC dependencies inside the PADE Registry module;
- private signing keys or durable provider credentials in the workspace;
- modifying the deployed broker, IAM, or authorization policy;
- inventing new RC extensions or PADE protocol concepts?

## Dependency pins

### Released / published

| Component | Pin | Notes |
|---|---|---|
| PADE Registry module | `registry.coder.com/after-certainty/pade/coder` `1.0.0` | No mandatory RC deps |
| PADE Consumer | **`v0.4.2`** | Template override; live authorize/deny proved 2026-12-06 |
| rc-cli | `v0.6.3` | Always-on via `development.sh` |
| rc-pade | `v0.1.0` | Always-on checksum-pinned sync unit |
| Published extension | source-control `0.2.0` | Digest `4171f812…` from Exp016 |

### Commit-pinned / experimental orchestration

| Component | Pin | Notes |
|---|---|---|
| rc-demos handoff verifier | tag `v0.1.0` / `8d1231b73a471e2d2b5fa272719aac235bef95f6` | No release binary |
| Signed handoff format | `rc-demos-handoff-experiment-1` | Experimental evidence format |
| `modules/rc-pade-bindings` | git `c40ba8c49c987f7b2ea9c1e42eb40fd6c36630a5` | Not in Registry |
| Durable delivery | template-embedded `rc-inputs/` | Not a released distribution channel |
| Verifier Go toolchain | `1.27.4` | Matches rc-demos `go 1.27.0` requirement |

### PADE v0.4.2 compatibility decision

Experiment 016 live-proved PADE **`v0.4.1`**. PADE **`v0.4.2`** exists as a
security-only Go 1.26.11 / `net/http` MaxBytesReader bump and is the **preferred**
Consumer pin for this experiment.

**Decision:** override `templates/gcp-development` `pade_version = "v0.4.2"`
while keeping Registry module `1.0.0` (whose published default remains
`v0.4.1`). Live `github.repo.read` authorize / `github.repo.write` deny with
`v0.4.2` was demonstrated on 2026-12-06 (see [Live result](#live-result-2026-12-06)).

## Canonical provenance

| Item | Location |
|---|---|
| Producer evidence trail | https://github.com/After-Certainty/rc-pade/tree/main/experiments/016-published-toolchain-handoff |
| Exp016 merged PR | After-Certainty/rc-pade#34 |
| Consumer template under test | [`templates/gcp-development/`](../../templates/gcp-development/) |
| Example handoff embeds | Exact Exp016 `producer-bundle/` + `operator-inputs/` bytes under `rc-inputs/` |
| Helper module | [`modules/rc-pade-bindings`](../../modules/rc-pade-bindings/) @ `c40ba8c…` |
| Prior consumer mirror (Exp015) | [`experiments/002-rc-pade-bindings`](../002-rc-pade-bindings/) |

## Template vs Exp016 success path

| Area | Before (post #19–#21) | After Checkpoint A + live dogfood |
|---|---|---|
| Example handoff | Exp015 multi-extension shape | Exp016 published `rc.source_control` / 0.2.0 |
| Projection policy | `match.kind: source_control` | `match.kind: rc.source_control` |
| Trust key | Exp015 `trusted.pub` | Exp016 `trusted.pub` (`854f8767…`) |
| Verifier | rc-demos `853eab3…` + go-rc-profiler | rc-demos `8d1231b…`; no go-rc-profiler |
| Go for verifier | `1.26.10` | `1.27.4` |
| PADE Consumer | `v0.4.1` | `v0.4.2` (live authorize/deny proved) |
| Registry PADE / rc-cli / rc-pade | Already published / released | Unchanged |

## Workspace modes

Preserve three independently usable modes:

| Mode | Config | Expectation |
|---|---|---|
| General development | RC off, empty capabilities | Released tooling installed; empty PADE bindings; login works |
| Static PADE | RC off, non-empty capabilities | Operator-configured broker capabilities |
| Trusted RC | RC on | Verified Profile → rc-pade bind → module-managed bindings |

RC verification or binding failures must not prevent general-purpose workspace
access (fail-closed empty bindings; `start_blocks_login = false`).

## Acceptance matrix

| Gate | Kind | Status |
|---|---|---|
| Template static regressions (`./tests/run.sh`) | Automated | Passed (Checkpoint A) |
| Rendered `rc-verify` success + corrupted-signature fail-closed | Automated (`tests/rc_verify.sh`) | Passed (automated only) |
| Terraform fmt / validate / module tests | Automated | Passed |
| Registry module consumption in HCL | Automated (source pin) | Asserted |
| Checksum-verified rc-cli / rc-pade / PADE install | Automated + live | Live pins observed (`v0.6.3` / `v0.1.0` / `v0.4.2`; Go `1.27.4`) |
| General-purpose mode (empty bindings, validate/plan, unbound reject) | Live | **Passed** on dogfood `gcp-dev` |
| Static broker mode (read allow / write deny HTTP 403) | Live | **Passed** with PADE `v0.4.2` |
| Trusted RC: Exp016 handoff verify + exact-byte Profile → bind | Live | **Passed** — Profile digest `d7500e07…` |
| Trusted RC: DevelopmentSession validate + read/write fulfillment | Live | **Passed** — session digest `2e4d0b11…`; read exit 0; write exit 1 / HTTP 403 |
| Stop/start: new boot ID, preserved `$HOME`, identical artifacts, cached rc-pade | Live | **Passed** on dogfood `gcp-dev` |
| Non-blocking SSH during initialization | Live | **Passed** |
| Deliberate verify failure via empty `signer.key` placeholder + recovery | Live | **Passed** (input rejection / sync withheld / stale clear / restore — **not** live corrupted-signature crypto rejection) |
| Fresh workspace provisioning with trusted RC enabled from inception | Live | **Passed** (2026-12-07 harness; isolated `gcp-acceptance-*`) |
| Live corrupted-signature rejection | Live | **Passed** (2026-12-07; byte-flip of 64-byte `evidence.sig`; distinct from `signer.key` placeholder) |
| Unsupported demand vs operator allowlist rejection distinguishable | Live | **Passed** (2026-12-07; distinct `rc-pade` stderr classes after verify) |
| Full credential-safe broker probes (all Exp003 constraints) | Live | **Passed** (2026-12-07; Material-only, fixed origin, `curl -q` / HTTPS-only / no redirects / 0600 header file) |

### Credential-safe probe constraints (from Exp016 / PR #34)

Closed by the 2026-12-07 harness probes under `harness/probes/`:

- Use only Material injected by `pade exec` (`GITHUB_TOKEN`); unset `GH_TOKEN`; never call ambient `gh`
- Fixed allowlisted origin `https://api.github.com` only; refuse other API bases before sending credentials
- `curl -q`, `--proto '=https'`, `--max-redirs 0`
- Token via 0600 header file (`-H @file`), not curl argv
- Never print/persist tokens, JWTs, private keys, or Coder session tokens

Dogfood authorize/deny on 2026-12-06 used an Exp001-style read probe and is
retained as earlier evidence; the harness probes are the closing gate.

## Live result (2026-12-06)

Consumer-side dogfood against maintained template `gcp-development` and
workspace `gcp-dev` (template versions advanced through static and trusted-RC
configurations during the day; final trusted-RC dogfood used empty static
`pade_broker_capabilities` with `enable_trusted_rc_bindings=true`).

### Published pins observed

```text
PADE Registry module 1.0.0
pade version v0.4.2
rc v0.6.3
rc-pade v0.1.0
go version go1.27.4
```

### Mode results

| Mode | Result |
|---|---|
| General-purpose | Empty bindings; manifest validation; side-effect-free planning; unbound capability rejection |
| Static PADE | Local bindings for `github.repo.read` + `github.repo.write`; GitHub read succeeds; write denied HTTP 403 |
| Trusted RC | Canonical Exp016 producer bundle + published source-control extension `0.2.0`; independent signed-handoff verify; exact-byte Profile; projection via released `rc-pade`; DevelopmentSession validates |

### Recorded artifact digests

| Artifact | SHA-256 |
|---|---|
| Verified Profile | `d7500e073999c659779e5234edb48b16de4ceddf2ca8903fce88d95e0b6fb214` |
| DevelopmentSession | `2e4d0b1153f8075cf1f993d35de4dfcbe6acea9d69bf0004f4c56fc0bc0ab9df` |

### Lifecycle

- Stop/start changes the boot ID while preserving home-directory contents,
  regenerating identical artifacts, and reusing the cached `rc-pade` release.
- SSH remains available during initialization (`start_blocks_login = false`).

### Deliberate verify-path failure (empty `signer.key` placeholder)

An empty `signer.key` placeholder was introduced to force startup verify-path
failure. Observed:

- verification rejects the input;
- synchronization completion is withheld;
- stale bindings are cleared;
- generated Profile and DevelopmentSession are absent;
- previously authorized read becomes unbound;
- development tools and SSH remain available.

Removing the placeholder and restarting restores bindings, identical artifact
digests, and successful GitHub read fulfillment without manual repair.

This is **input / orchestration rejection**, not a demonstration of
cryptographic **corrupted-signature** rejection. Live corrupted-signature
rejection was closed separately on 2026-12-07 (see final acceptance below;
automated coverage remains in `templates/gcp-development/tests/rc_verify.sh`).

### Fulfillment outcomes (trusted RC)

- Generated DevelopmentSession validates.
- Read fulfillment exits 0.
- Write denial exits 1 with HTTP 403.

## Final live acceptance (2026-12-07)

Isolated harness under [`harness/`](harness/) (Mac, authenticated Coder CLI):

- Per-run unique `gacc-<stamp>-<rand>` template and workspace (Coder ≤32-char
  name limit; never modified active `gcp-development` / never targeted `gcp-dev`)
- Variants: baseline, corrupt-sig (byte-flip), allowlist-read-only, unsupported-demand (empty projection rules)
- ID-only ownership registry; cleanup fails closed and retains the manifest on
  unverified deletion; INT/TERM teardown
- Credential-free unit tests: `harness/tests/run_tests.sh`

| Gate | Result |
|---|---|
| 1 Fresh trusted-RC create | Passed — pins, digests `d7500e07…` / `2e4d0b11…`, broker bindings, non-blocking SSH |
| 4 Credential-safe probes | Passed — read OK; write deny HTTP 403 / child not run |
| 2 Corrupted-signature + recovery | Passed — verify fail-closed; restore identical digests + read |
| 3 Allowlist vs unsupported | Passed — distinct `rc-pade` stderr; verify completed; bind withheld |

Historical sanitized run log (pre-hardening harness revision):
[`evidence/RUN-2026-12-07-pre-hardening.md`](evidence/RUN-2026-12-07-pre-hardening.md).
Hardened re-run evidence (2026-12-07, all gates passed, verified cleanup):
[`evidence/RUN.md`](evidence/RUN.md) — per-run `gacc-*` names, server UUIDs,
strict PADE/signature probes.

## Execution checkpoints

1. **Checkpoint A:** docs + template pin/handoff reconciliation + automated regressions — **done** (merged).
2. **Checkpoint B:** publish/activate template; exercise general / static / trusted-RC modes — **done** on dogfood `gcp-dev`.
3. **Checkpoint C:** live broker authorize/deny with PADE `v0.4.2`; stop/start; deliberate verify-path failure + recovery — **done**.
4. **Checkpoint D:** final isolated harness closes remaining live gates — **done** (2026-12-07).

## Registry expansion (identify only; do not submit)

Reusable candidates for later independent Coder Registry modules:

- Runtime Conditions tooling installation (`rc-cli` always-on pattern)
- rc-pade installation and trusted binding orchestration (install sync + verify + git `rc-pade-bindings`)
- Existing PADE Consumer installation (already published)

Remaining gaps: no released handoff-verifier binary; no Registry entry for
`rc-pade-bindings`; durable operator input delivery still template-embedded;
PADE Registry default still `v0.4.1`; no normative signing PKI.

## Historical context

- Experiment 001: static PADE v0.3.0 GCE/Coder broker path
- Experiment 002 / rc-pade 015: verified-profile → `rc-pade bind` → module bindings
- pade-coder PRs #19–#21: maintained GCP template, Registry PADE, released rc-cli/rc-pade
- pade-coder PR #22: Experiment 003 Checkpoint A (docs + Exp016 handoff reconciliation)
- rc-pade Experiment 016 / PR #34: published-vocabulary composition evidence

## Boundary reminder

Coder owns workspace lifecycle. Runtime Conditions owns portable demand and
validation. Independent verification establishes trust in exact Profile bytes.
rc-pade owns downstream platform support and projection. PADE owns capability
consumption, authorization, and fulfillment. Preserve
`rc-pade bind --verified-profile`. Do not introduce mandatory RC dependencies
into the PADE Registry module.

## Success (full experiment)

Experiment 003 is satisfied: automated regressions, dogfood checkpoint evidence,
and the 2026-12-07 isolated harness live gates all passed without manual staging
or broker/IAM changes for a passing result.
