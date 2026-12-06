# Experiment 003 — published toolchain and Registry integration

## Status

**Initial checkpoint only — incomplete for live lifecycle and broker acceptance.**

This experiment records the pade-coder ownership claim for composing independently
released Runtime Conditions / rc-pade / PADE tooling on the maintained GCP
development template, consuming the published Coder Registry PADE module, and
reusing rc-pade Experiment 016 producer evidence.

Do **not** treat this directory as a second independent live provenance trail for
the published-vocabulary handoff. Canonical producer evidence (checkpoints,
digests, producer-bundle) lives in
[`rc-pade` Experiment 016](https://github.com/After-Certainty/rc-pade/tree/main/experiments/016-published-toolchain-handoff).
Do not copy rc-pade provenance YAML into this repository.

Live fresh-workspace provisioning, stop/start recovery, and GCE/broker
authorize/deny with PADE Consumer `v0.4.2` remain **deferred** until after this
checkpoint is reviewed. Do not declare Experiment 003 complete until those
criteria are demonstrated.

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
| PADE Consumer | **`v0.4.2`** | Template override; see compatibility decision below |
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

**Decision for the initial checkpoint:** override
`templates/gcp-development` `pade_version = "v0.4.2"` while keeping Registry
module `1.0.0` (whose published default remains `v0.4.1`). Do not silently treat
this as live-proven against the GCE broker path. Live
`github.repo.read` authorize / `github.repo.write` deny with `v0.4.2` is a
required Experiment 003 acceptance gate before completion.

## Canonical provenance

| Item | Location |
|---|---|
| Producer evidence trail | https://github.com/After-Certainty/rc-pade/tree/main/experiments/016-published-toolchain-handoff |
| Exp016 merged PR | After-Certainty/rc-pade#34 |
| Consumer template under test | [`templates/gcp-development/`](../../templates/gcp-development/) |
| Example handoff embeds | Exact Exp016 `producer-bundle/` + `operator-inputs/` bytes under `rc-inputs/` |
| Helper module | [`modules/rc-pade-bindings`](../../modules/rc-pade-bindings/) @ `c40ba8c…` |
| Prior consumer mirror (Exp015) | [`experiments/002-rc-pade-bindings`](../002-rc-pade-bindings/) |

## Template vs Exp016 success path (reconciled at this checkpoint)

| Area | Before (post #19–#21) | This checkpoint |
|---|---|---|
| Example handoff | Exp015 multi-extension shape | Exp016 published `rc.source_control` / 0.2.0 |
| Projection policy | `match.kind: source_control` | `match.kind: rc.source_control` |
| Trust key | Exp015 `trusted.pub` | Exp016 `trusted.pub` (`854f8767…`) |
| Verifier | rc-demos `853eab3…` + go-rc-profiler | rc-demos `8d1231b…`; no go-rc-profiler |
| Go for verifier | `1.26.10` | `1.27.4` |
| PADE Consumer | `v0.4.1` | `v0.4.2` (recorded preference; live re-proof deferred) |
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

Distinguish layers carefully:

| Gate | Kind | Status at this checkpoint |
|---|---|---|
| Template static regressions (`./tests/run.sh`) | Automated | Required for PR |
| Rendered `rc-verify` success + corrupted-signature fail-closed | Automated executable (`tests/rc_verify.sh`) | Required for PR; not live acceptance |
| Terraform fmt / validate / module tests | Automated | Required for PR |
| Registry module consumption in HCL | Automated (source pin) | Asserted |
| Checksum-verified rc-cli / rc-pade / PADE install scripts | Automated / simulated stubs | Asserted; live install deferred |
| Fresh workspace with no manual staging | Live Coder/GCE | **Not run** |
| Exp016 handoff durable delivery + independent verify | Live | **Not run** |
| Exact-byte Profile → released rc-pade bind | Live | **Not run** |
| Stale binding revocation before trust | Live (+ prior module tests) | Module-covered; live deferred |
| Corrupted/untrusted handoff blocks projection | Live | **Not run** |
| Unsupported demand vs allowlist rejection distinguishable | Live | **Not run** |
| `github.repo.read` authorize / `github.repo.write` deny | Live broker | **Not run** (v0.4.2 re-proof) |
| Credential-safe probes (Exp016 constraints) | Live | **Not run** |
| Stop/start + fresh recreation | Live | **Not run** |
| General-dev access when RC disabled or fails | Live | **Not run** |

### Credential-safe probe constraints (from Exp016 / PR #34)

When live probes run later:

- Use only Material injected by `pade exec` (`GITHUB_TOKEN`); unset `GH_TOKEN`; never call ambient `gh`
- Fixed allowlisted origin `https://api.github.com` only; refuse other API bases before sending credentials
- `curl -q`, `--proto '=https'`, `--max-redirs 0`
- Token via 0600 header file (`-H @file`), not curl argv
- Never print/persist tokens, JWTs, private keys, or Coder session tokens

## Execution checkpoints

1. **Checkpoint A (this PR):** docs + template pin/handoff reconciliation + automated regressions; stop for review before template publish/activate.
2. **Checkpoint B (later):** publish/activate template under operator control; provision fresh workspace; verify general / static / trusted-RC modes.
3. **Checkpoint C (later):** live broker authorize/deny with PADE `v0.4.2`; fail-closed untrusted handoff; stop/start and recreation.
4. **Checkpoint D (later):** record live results; only then mark Experiment 003 complete.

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
- rc-pade Experiment 016 / PR #34: published-vocabulary composition evidence

## Boundary reminder

Coder owns workspace lifecycle. Runtime Conditions owns portable demand and
validation. Independent verification establishes trust in exact Profile bytes.
rc-pade owns downstream platform support and projection. PADE owns capability
consumption, authorization, and fulfillment. Preserve
`rc-pade bind --verified-profile`. Do not introduce mandatory RC dependencies
into the PADE Registry module.

## Success (full experiment — not this checkpoint)

Experiment 003 is satisfied only when the live GCE-backed Coder path demonstrates
the published-toolchain chain above with Registry PADE module-managed bindings,
released tooling, Exp016 handoff evidence, fail-closed behavior, and credential-
safe broker authorize/deny — without manual staging or broker/IAM changes for a
passing result.
