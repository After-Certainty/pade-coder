---
display_name: GCP Development (PADE)
description: Terminal-first Debian 12 GCE workspaces with pinned development tooling and optional PADE/RC integration.
---

# GCP Development Workspace

Maintained Coder reference template for everyday agent-assisted coding on Google
Compute Engine, demonstrating the published PADE Registry module.

Debian 12 VM, GCE instance identity, persistent boot disk, and a
template-configured workspace service account. General development tooling
installs independently of RC verification success.

Infrastructure follows the maintained GCP development path established after
Experiment 015. The optional trusted-RC example handoff uses the published-
vocabulary producer evidence from
[rc-pade Experiment 016](https://github.com/After-Certainty/rc-pade/tree/main/experiments/016-published-toolchain-handoff)
(see also [pade-coder Experiment 003](../../experiments/003-published-toolchain-integration/README.md)).
The historical Experiment 015 archive remains upstream for reference:
[template-exp015_rc_pade_bind_v2](https://github.com/After-Certainty/rc-pade/tree/main/experiments/015-pade-coder-rc-pade-bind-dogfood/template-exp015_rc_pade_bind_v2).
Do not publish or activate this template from a PR checkout without an explicit
operator decision.

## Layout

| Path                                       | Ownership                                                       |
| ------------------------------------------ | --------------------------------------------------------------- |
| [`main.tf`](main.tf)                       | Providers, region, GCE disk/instance, template variables        |
| [`parameters.tf`](parameters.tf)           | Workspace parameters (machine, disk, Docker, IDE)               |
| [`agent.tf`](agent.tf)                     | Coder agent auth and resource metrics                           |
| [`development.tf`](development.tf)         | Dev-tool install script and optional browser IDEs               |
| [`pade.tf`](pade.tf)                       | Published PADE module and optional trusted RC path              |
| [`scripts/`](scripts/)                     | Startup, ops, releases, Mise lock, RC templates                 |
| [`rc-inputs/`](rc-inputs/)                 | Example operator trust/policy/handoff/allowlist for optional RC |
| [`docs/ACCEPTANCE.md`](docs/ACCEPTANCE.md) | Fresh-workspace acceptance checklist                            |
| [`docs/MIGRATION.md`](docs/MIGRATION.md)   | Migration from the external `gcp-pade` dogfood                  |
| [`tests/`](tests/)                         | Static regressions and credential-free installer checks         |

## Prerequisites

- Coder deployment that can provision GCE via the Google provider
- GCP project with Compute Engine and a workspace service account authorized by your PADE broker
- HTTPS PADE broker endpoint (do not change production broker config from this template)
- **Outbound egress from the workspace VPC/subnet** to:
  - the Coder deployment access URL (agent dial-out)
  - package mirrors (Debian / optional Docker)
  - release hosts used by installers (`github.com`, `go.dev`, `downloads.cursor.com`, Mise CDNs)
  - the PADE broker

With `enable_public_ip=false` (the default), the Coder SSH tunnel does **not**
provide VM egress. Place the instance on a subnet that already has Cloud NAT
(or equivalent egress) in the selected region, or set `enable_public_ip=true`
when that is acceptable for your environment.

Example Cloud NAT check (operator-owned network):

```bash
gcloud compute routers nats list --router=ROUTER --region=REGION --project=PROJECT
```

The NAT must cover the subnet used by the `default` network interface in this
template (or change the template network to one that already has egress).

## Template variables

Set when the template is configured (not per workspace):

| Variable                     | Required | Default | Notes                                                                |
| ---------------------------- | -------- | ------- | -------------------------------------------------------------------- |
| `project_id`                 | yes      | —       | GCP project                                                          |
| `workspace_service_account`  | yes      | —       | GCE SA email (`…@….iam.gserviceaccount.com`)                         |
| `pade_broker_endpoint`       | yes      | —       | HTTPS broker URL                                                     |
| `pade_broker_capabilities`   | no       | `[]`    | Static capabilities when RC is off                                   |
| `enable_trusted_rc_bindings` | no       | `false` | Optional signed-handoff → `rc-pade bind` path                        |
| `enable_public_ip`           | no       | `false` | Ephemeral public IP; leave off when private + Cloud NAT is available |

## Workspace parameters

| Parameter        | Default         | Notes                                 |
| ---------------- | --------------- | ------------------------------------- |
| Region (module)  | `us-central1-a` | Via `coder/gcp-region`                |
| `machine_type`   | `e2-medium`     | Mutable                               |
| `boot_disk_size` | `30` GiB        | Mutable; monotonic increase only      |
| `enable_docker`  | `false`         | Immutable after create                |
| `browser_ide`    | `none`          | `none` / `code-server` / `vscode-web` |

## Development tooling

Installed at start (non-blocking for login):

| Tool                                            | Mechanism                                                 | Pin                                          |
| ----------------------------------------------- | --------------------------------------------------------- | -------------------------------------------- |
| git, gh, jq, ripgrep, fd, tmux, build-essential | apt                                                       | Debian packages                              |
| curl, unzip, xz-utils, pkg-config               | apt                                                       | Debian packages                              |
| Mise                                            | SHA-pinned binary + Bash activation                       | `v2026.11.15` (self-update disabled)         |
| Node.js (+ npm), Python, pnpm, uv               | Mise lockfile                                             | see [`scripts/mise.toml`](scripts/mise.toml) |
| Go                                              | Shared SHA-pinned tarball                                 | `1.27.4`                                     |
| Codex CLI                                       | SHA-pinned release plus workspace-user permission profile | `0.174.0`                                    |
| Cursor Agent CLI                                | SHA-pinned release (`cursor-agent` / `agent`)             | `2026.12.04-3564be9`                         |
| rc-cli (`rc`)                                   | SHA-pinned Runtime Conditions release                     | `v0.6.3`                                     |
| rc-pade                                         | Always-on SHA-pinned release sync unit                    | `v0.1.0`                                     |
| PADE Consumer                                   | Registry module override                                  | `v0.4.3`                                     |
| Docker + Compose                                | Optional apt (official Docker repo)                       | when `enable_docker`                         |
| code-server                                     | Registry module `1.6.0`                                   | install `4.123.0`                            |
| VS Code Web                                     | Registry module `2.0.0`                                   | commit `fd90a6de…`                           |

Registry modules are used for region, published PADE, and optional browser IDEs.
Mise, language runtimes, Codex, Cursor Agent, `rc`, `rc-pade`, and host Docker
stay on custom checksummed/idempotent installers after reviewing Registry
alternatives (`droopy4096/mise-install`, `coder-labs/codex`,
`coder-labs/cursor-cli`) for pinning and credential-boundary fit. Project-level
Mise config under `/etc/mise` is respected; RC Go is not managed by Mise.
`rc` and `rc-pade` are always installed for general development; they are not
gated behind trusted RC bindings. `rc profile validate` is not signed-handoff
verification and is not treated as equivalent to the Exp016 handoff verifier
(commit-pinned `rc-demos` `8d1231b…`).

Personal tokens and provider credentials are not embedded. Authenticate
interactively for `gh`, Codex, and Cursor Agent as needed.

After the Codex binary is installed, the development startup script provisions
workspace-user Codex 0.174.0 permissions in `$CODEX_HOME/config.toml`
(`$HOME/.codex` by default). A fresh config selects the template-owned
`gce-workspace` permission profile, which extends `:workspace`, adds `$HOME/src`
as a workspace root, and enables command network access so GCE metadata and
PADE can run inside the sandbox. The provisioner keeps
`approval_policy = "on-request"` when unset, preserves existing model, login,
approval, and project preferences, and does not write `auth.json`. It does not
set `danger-full-access` or an approval bypass. Existing user or managed permission configurations that are not the recognized
template-owned profile are left unchanged, including managed same-name profiles
and read-only-only requirements. Startup prints a skip diagnostic and continues
installing the other development tools. Config writes use a unique same-directory temp file, mode
`0600` or a stricter existing mode, and an atomic replace. Managed
`requirements.toml` and `managed_config.toml` restrictions stay in force. This
configuration stays in the GCE template; the reusable Registry PADE module does
not install Codex or write Codex permissions.

## Operations

- journald: persistent storage, `SystemMaxUse=100M`, `RuntimeMaxUse=50M`
- rsyslog: daily rotation, `maxsize 50M`, three rotations, immediate compression; hourly size check via timer override
- Startup uses `set -euo pipefail` (no shell tracing)
- Release installs are flock-guarded, SHA-checked, and clear partial scratch dirs

### Autostop (Coder-managed)

This template does **not** schedule guest `shutdown`. Guest poweroff is not a
Coder stop build: the control plane can still report Started with a
disconnected agent, and a later start is not guaranteed to follow the normal
workspace start flow.

Configure autostop with Coder template settings when publishing:

```bash
# Recommended default: stop after 8h (activity bump policy is deployment-specific)
coder templates edit TEMPLATE --default-ttl 8h

# Disable template default TTL
coder templates edit TEMPLATE --default-ttl 0h
```

Users can still override workspace TTL when the template policy allows it.
Verify stop/start state and disk retention in live acceptance.

## PADE installation (Registry)

```hcl
module "pade" {
  source  = "registry.coder.com/after-certainty/pade/coder"
  version = "1.0.0"

  agent_id            = coder_agent.main.id
  pade_version        = "v0.4.3"
  broker_endpoint     = var.pade_broker_endpoint
  broker_identity     = "gce"
  broker_capabilities = var.pade_broker_capabilities # forced [] when RC enabled
}
```

`pade_version = "v0.4.3"` is an intentional override relative to the Registry
module's published default (`v0.4.1`). Historical Experiment 003 live acceptance
used `v0.4.2`. A separate 2026-12-12 `gcp-dev` dogfood proved GCE identity
detection and authorize/deny with `v0.4.3` against the currently deployed
broker. Codex and Cursor Agent on this template use the same GCE runtime
identity; neither agent is a PADE identity provider.

`modules/rc-pade-bindings` remains git-pinned (not published to the Registry):

```hcl
source = "git::https://github.com/After-Certainty/pade-coder.git//modules/rc-pade-bindings?ref=c40ba8c49c987f7b2ea9c1e42eb40fd6c36630a5"
```

### Binding modes

| Mode            | Configuration                                          | Behavior                                                   |
| --------------- | ------------------------------------------------------ | ---------------------------------------------------------- |
| General-purpose | `enable_trusted_rc_bindings=false`, empty capabilities | PADE empty bindings; `rc` / `rc-pade` CLIs still installed |
| Static          | RC off + non-empty `pade_broker_capabilities`          | Module writes static broker-only bindings                  |
| Trusted RC      | `enable_trusted_rc_bindings=true`                      | Dynamic empty map → verify → bind (waits on rc-pade sync)  |

When RC is enabled, replace [`rc-inputs/`](rc-inputs/) trust, policy,
[`allow-capabilities.txt`](rc-inputs/allow-capabilities.txt), and handoff
material for your domain. That allowlist file is the single source parsed into
`module.rc_pade_bindings.allow_capabilities` (comma-separated names). Empty
lists, empty CSV segments, or invalid characters fail Terraform **plan/apply**
via hard variable validation when RC is enabled (not an advisory `check`
block). The bundled files are the Exp016 published-vocabulary example; they are
not required for ordinary development.

Preserved RC behavior: GCE workload identity, signed-handoff verification,
operator-owned projection policy (`rc.source_control`) and capability allowlist,
commit-pinned verifier toolchain (built from rc-demos `8d1231b…`; no
go-rc-profiler), fail-closed bindings, sync ordering
(`after-certainty-rc-pade-install` is the sole always-on checksum-pinned rc-pade
installer that bindings wait on).

## Lifecycle

1. Create workspace → Terraform creates `google_compute_disk.root` and, on start, a GCE instance from Debian 12
2. Start → instance attaches the disk; root startup configures packages/logging/Mise; agent runs
3. User scripts install tools and optionally run PADE/RC independently of each other
4. Coder stop / TTL autostop → instance is destroyed via Terraform; **the same `google_compute_disk.root` is retained across ordinary stop/start** (`boot_disk.auto_delete = false` only protects the disk when the instance goes away)
5. Start again → new instance, same disk, restart-safe installers skip matching artifacts
6. Delete workspace → Terraform destroys `google_compute_disk.root` with the workspace. **Workspace deletion deletes the boot disk and its data.** Do not delete a workspace expecting home-directory contents to survive unless you have a separately implemented and tested retention or export policy.

## Remote access

- **Coder SSH:** `coder ssh <workspace>`
- **OpenSSH config:** `coder config-ssh`, then `ssh coder.<workspace>`
- **Local multiplexers:** use Coder SSH from tmux, cmux, or similar; keep sessions inside tmux on the workspace for reconnect resilience
- Direct public SSH to the VM is off by default (`enable_public_ip=false`)

## Authentication

- Coder agent: Google instance identity
- GCP: environment running Terraform/Coder must manage Compute in `project_id`
- PADE: broker must authorize `workspace_service_account`
- Developer CLIs: interactive login only
  - `gh auth login`
  - `codex login` (or set `OPENAI_API_KEY` in the session)
  - `cursor-agent login` (or set `CURSOR_API_KEY` in the session)

## Cost considerations

Defaults target a light research VM:

- Machine: `e2-medium` (2 vCPU / 4 GiB)
- Disk: 30 GiB `pd-ssd`, retained across **stops** (not across workspace deletion)
- Recommended Coder template TTL: 8h (configured at publish time)
- No public IP by default (requires Cloud NAT or equivalent egress)
- Optional Docker and browser IDEs add image pulls and CPU/memory load

Stopped workspaces still incur persistent disk charges until the workspace
(and therefore the disk) is deleted.

## Verification (local / CI)

```bash
terraform fmt -check -recursive
terraform init -backend=false
terraform validate
./tests/run.sh
```

Automated checks cover formatting, initialization, validation, static
regressions, SHA-256 pin shape, and credential-free `install_release` behavior.
Live GCE/broker acceptance is manual; see
[`docs/ACCEPTANCE.md`](docs/ACCEPTANCE.md).

Do not publish, activate, provision GCP resources, modify broker authorization,
or destroy existing workspaces from this change set.

## Migration

See [`docs/MIGRATION.md`](docs/MIGRATION.md) when moving from the external
`gcp-pade` / Experiment 015 dogfood template.
