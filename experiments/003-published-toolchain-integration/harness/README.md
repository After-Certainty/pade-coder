# Experiment 003 final acceptance harness

Mac-side Coder CLI harness that provisions an isolated **per-run unique**
`gacc-<stamp>-<rand>` template and workspace (Coder template names must be
≤32 characters; abbreviated from the historical `gcp-acceptance` label), closes
the four remaining Experiment 003 live gates, writes sanitized evidence under
`../evidence/`, and deletes only experiment-owned resources (ID registry; no
name fallback).

## Safety

- Never targets workspace `gcp-dev` or template `gcp-development`.
- Per-run isolated paths under `../runs/<RUN_ID>/` (manifest, stage, tmp).
- Collision-checked unique names (stamp + random); first template allocation
  uses create-only `coder templates create` (not upsert `push`); ownership
  records server UUIDs + owner identity after proven create — not names alone.
- Mutations/deletes verify live server ID and owner against the manifest.
- Cleanup returns nonzero on delete/list/absence-check failure and retains the
  per-run manifest for safe retry; INT/TERM trigger fail-closed teardown.
- Bounded SSH uses GNU `timeout`/`gtimeout` with `"$CODER_BIN"` (not a Bash function).
- Acceptance template default TTL is set to 2h as a backstop.

## Run

Requires authenticated local Coder CLI (`coder whoami`) and the dogfood GCE
project/service-account/broker already used by `gcp-dev`.

```bash
./experiments/003-published-toolchain-integration/harness/run.sh
```

Evidence: `../evidence/RUN.md` (sanitized; no tokens or private keys).

The checked-in `evidence/RUN.md` from 2026-12-07 is the historical live-gate
record. Subsequent harness revisions strengthen ownership, cleanup, and probe
gates; re-running produces a new evidence file without erasing that distinction
in the experiment README.

## Unit tests (credential-free)

```bash
./experiments/003-published-toolchain-integration/harness/tests/run_tests.sh
```

Covers ownership/collision/cleanup with a mock Coder CLI, plus probe
classification for write-deny (403 vs 401/500/transport/unbound), credential-read
argv/temp cleanup, and verify-failure crypto markers.
