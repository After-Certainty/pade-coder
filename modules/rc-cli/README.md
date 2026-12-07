---
display_name: Runtime Conditions CLI
description: Install the released Runtime Conditions CLI (rc) in a Coder workspace with checksum verification
icon: ../../../../.icons/rc-cli.svg
verified: false
tags: [helper, integration, cli, tooling]
---

# Runtime Conditions CLI

Installs the released [Runtime Conditions CLI](https://github.com/runtimeconditions/rc-cli)
(`rc`) in a Coder workspace. This module is intentionally independent of PADE,
`rc-pade`, Go toolchains, and signed-handoff verification.

```tf
module "rc_cli" {
  source   = "git::https://github.com/After-Certainty/pade-coder.git//modules/rc-cli"
  agent_id = coder_agent.main.id
}
```

Override the default pin when needed:

```tf
module "rc_cli" {
  source     = "git::https://github.com/After-Certainty/pade-coder.git//modules/rc-cli"
  agent_id   = coder_agent.main.id
  rc_version = "v0.6.3"
}
```

## What it does

On workspace start, the module:

1. selects the Linux `amd64` or `arm64` release for the workspace architecture;
2. downloads the release `SHA256SUMS` and verifies the selected archive;
3. installs `rc` under a restart-safe release cache and links `~/.local/bin/rc`;
4. adds `~/.local/bin` to `PATH` in normal shell startup files;
5. runs `rc --version` to confirm the install.

Coder script lifecycle, synchronization, and logs are handled by `coder-utils`.
It materializes the installer at
`~/.coder-modules/after-certainty/rc-cli/scripts/install.sh` and writes its
output to `~/.coder-modules/after-certainty/rc-cli/logs/install.log`.

`coder-utils` does not block login while installation runs. Dependent Coder
scripts can use `coder exp sync want <self> ${join(" ", module.rc_cli.scripts)}`
to wait for the install pipeline.

Restart-safe installs skip re-download when the cached artifact digest still
matches the release checksum for the selected architecture.

## Outputs

- `rc_version`: normalized release tag (for example `v0.6.3`)
- `executable_path`: `~/.local/bin/rc`
- `scripts`: Coder synchronization names from `coder-utils`

## Boundaries

- Default pin is released **`v0.6.3`**.
- Official Linux architectures only (`amd64`, `arm64`).
- `rc profile validate` is local Profile tooling and is **not** a signed-handoff
  trust root.
- This module does not install PADE, `rc-pade`, or bind PADE capabilities.
- Apache License 2.0 (repository root).

## Prerequisites

- A Linux workspace with `curl`, `tar`, `sha256sum`, `awk`, and `find`.
