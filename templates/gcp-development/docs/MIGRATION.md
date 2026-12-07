# Migrating from `gcp-pade` / Experiment 015

This template replaces the external dogfood template commonly named `gcp-pade`
(and the Experiment 015 push artifact `exp015_rc_pade_bind_v2`) for everyday
development. The historical Experiment 015 snapshot remains upstream:

https://github.com/After-Certainty/rc-pade/tree/main/experiments/015-pade-coder-rc-pade-bind-dogfood/template-exp015_rc_pade_bind_v2

The optional trusted-RC example handoff now follows the published-vocabulary
path from Experiment 016 (not the Exp015 multi-extension demo):

https://github.com/After-Certainty/rc-pade/tree/main/experiments/016-published-toolchain-handoff

Do not rewrite those archives to match this operational template.

## What changed

| Area                | Previous dogfood                | This template                                                                                |
| ------------------- | ------------------------------- | -------------------------------------------------------------------------------------------- |
| PADE module source  | Git pin into `pade-coder`       | Registry `registry.coder.com/after-certainty/pade/coder` `1.0.0`                             |
| `rc-pade-bindings`  | Git pin                         | Same proven pin (`c40ba8c…`)                                                                 |
| Service account     | Hardcoded After-Certainty SA    | Required `workspace_service_account` variable                                                |
| Public IP           | Always on                       | Off by default (`enable_public_ip`); requires Cloud NAT/egress when private                  |
| Boot disk size      | Provider/image default          | Parameter default 30 GiB                                                                     |
| Autostop            | None / ad-hoc                   | Coder template TTL (`coder templates edit --default-ttl`); no guest `shutdown`               |
| Disk on delete      | Often misunderstood             | Retained across stop/start; **destroyed with workspace deletion**                            |
| RC handoff          | Always ran Exp015 bundle        | Optional Exp016 published-vocabulary example (`enable_trusted_rc_bindings=false` by default) |
| Static capabilities | Edit HCL only                   | `pade_broker_capabilities` when RC is off                                                    |
| RC allowlist        | Easy to drift from HCL          | Parsed from `rc-inputs/allow-capabilities.txt` into the bindings module                      |
| Projection policy   | `match.kind: source_control`    | `match.kind: rc.source_control` (Exp016)                                                     |
| Verifier pin        | Older rc-demos + go-rc-profiler | rc-demos `v0.1.0` / `8d1231b…` (no go-rc-profiler)                                           |
| rc-pade             | Source-built from git commit    | Always-on SHA-pinned GitHub Release `v0.1.0` via dedicated sync unit                         |
| rc-cli (`rc`)       | Not installed                   | Always-on SHA-pinned Runtime Conditions release `v0.6.3`                                     |
| Metrics             | Stock `top`/`free`/`df` awk     | `coder stat` against `$HOME`                                                                 |
| Browser IDEs        | code-server + JetBrains on      | Off by default; optional code-server / VS Code Web                                           |
| Tooling             | Minimal / research-only         | Terminal-first Mise + agent CLIs + RC CLIs                                                   |
| Ops                 | Unbounded journal/syslog        | journald + logrotate bounds                                                                  |

## Suggested cutover

1. Push this directory as a **new** Coder template version (do not overwrite the live Exp015 version in place during evaluation).
2. Set template variables for your project, workspace SA, and broker endpoint.
3. Confirm the target subnet has Cloud NAT (or enable a public IP deliberately).
4. Set Coder template default TTL (for example `--default-ttl 8h`).
5. Create a fresh workspace with RC disabled and confirm tooling + Coder SSH.
6. Optionally enable static capabilities or trusted RC with operator-owned `rc-inputs/`.
7. Retire `gcp-pade` only after live acceptance (see [`ACCEPTANCE.md`](ACCEPTANCE.md)).

## Compatibility notes

- PADE Consumer is pinned to **`v0.4.2`** in this template (security-only bump vs Exp016's live-proven `v0.4.1`). The published Registry module default remains `v0.4.1` until a later Registry republish. Consumer-side dogfood on 2026-12-06 proved authorize/deny with `v0.4.2`; Experiment 003 still has open gates (see below).
- `broker_identity = "gce"` is unchanged.
- Broker authorization and production broker deployment are out of scope; do not change them from this template.
- Persistent disks from old workspaces are not migrated automatically; clone data explicitly if needed.
- JetBrains modules are intentionally omitted; install locally or add a Registry module if required.
- Do not delete a workspace expecting the boot disk to remain; export first if you need the data.
- See [Experiment 003](../../../experiments/003-published-toolchain-integration/README.md) for the published-toolchain live acceptance checkpoint and remaining open gates (fresh trusted-RC create, live corrupted-signature rejection, allowlist/unsupported-demand distinction, full credential-safe probes).
