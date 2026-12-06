# Migrating from `gcp-pade` / Experiment 015

This template replaces the external dogfood template commonly named `gcp-pade`
(and the Experiment 015 push artifact `exp015_rc_pade_bind_v2`) for everyday
development. The historical Experiment 015 snapshot remains upstream:

https://github.com/After-Certainty/rc-pade/tree/main/experiments/015-pade-coder-rc-pade-bind-dogfood/template-exp015_rc_pade_bind_v2

Do not rewrite that archive to match this operational template.

## What changed

| Area                | Previous dogfood             | This template                                                    |
| ------------------- | ---------------------------- | ---------------------------------------------------------------- |
| PADE module source  | Git pin into `pade-coder`    | Registry `registry.coder.com/after-certainty/pade/coder` `1.0.0` |
| `rc-pade-bindings`  | Git pin                      | Same proven pin (`c40ba8c…`)                                     |
| Service account     | Hardcoded After-Certainty SA | Required `workspace_service_account` variable                    |
| Public IP           | Always on                    | Off by default (`enable_public_ip`)                              |
| Boot disk size      | Provider/image default       | Parameter default 30 GiB                                         |
| Auto-stop           | None                         | `auto_stop_hours` (default 8)                                    |
| RC handoff          | Always ran Exp015 bundle     | Optional (`enable_trusted_rc_bindings=false` by default)         |
| Static capabilities | Edit HCL only                | `pade_broker_capabilities` when RC is off                        |
| Metrics             | Stock `top`/`free`/`df` awk  | `coder stat` against `$HOME`                                     |
| Browser IDEs        | code-server + JetBrains on   | Off by default; optional code-server / VS Code Web               |
| Tooling             | Minimal / research-only      | Terminal-first Mise + agent CLIs                                 |
| Ops                 | Unbounded journal/syslog     | journald + logrotate bounds                                      |

## Suggested cutover

1. Push this directory as a **new** Coder template version (do not overwrite the live Exp015 version in place during evaluation).
2. Set template variables for your project, workspace SA, and broker endpoint.
3. Create a fresh workspace with RC disabled and confirm tooling + Coder SSH.
4. Optionally enable static capabilities or trusted RC with operator-owned `rc-inputs/`.
5. Retire `gcp-pade` only after live acceptance (see [`ACCEPTANCE.md`](ACCEPTANCE.md)).

## Compatibility notes

- PADE remains `v0.4.1` with `broker_identity = "gce"`.
- Broker authorization and production broker deployment are out of scope; do not change them from this template.
- Persistent disks from old workspaces are not migrated automatically; clone data explicitly if needed.
- JetBrains modules are intentionally omitted; install locally or add a Registry module if required.
