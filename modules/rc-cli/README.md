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
3. validates the staged executable before promoting the release cache;
4. installs `rc` under a restart-safe release cache and links `~/.local/bin/rc`;
5. adds `~/.local/bin` to `PATH` in normal shell startup files;
6. runs `rc --version` to confirm the install.

The module uses a non-blocking `coder_script` (login is not blocked) and
materializes the installer at
`~/.coder-modules/after-certainty/rc-cli/scripts/install.sh`, writing output to
`~/.coder-modules/after-certainty/rc-cli/logs/install.log`.

Installation sync completes **only after** checksum verification and version
checks succeed. A failed install skips sync completion so dependents waiting on
`module.rc_cli.scripts` remain fail-closed:

```bash
coder exp sync want <self> ${join(" ", module.rc_cli.scripts)}
```

Restart-safe installs skip re-download when the cached artifact digest still
matches and the cached binary still reports the expected version. Damaged or
wrong-version caches are reinstalled. Failed updates leave any previous working
installation in place.

## Outputs

- `rc_version`: normalized release tag (for example `v0.6.3`)
- `executable_path`: `~/.local/bin/rc`
- `scripts`: Coder synchronization names that complete only after successful install

## Boundaries

- Default pin is released **`v0.6.3`**.
- Official Linux architectures only (`amd64`, `arm64`).
- `rc profile validate` is local Profile tooling and is **not** a signed-handoff
  trust root.
- This module does not install PADE, `rc-pade`, or bind PADE capabilities.
- Apache License 2.0 (repository root).

## Prerequisites

- A Linux workspace with `curl`, `tar`, `sha256sum`, `awk`, and `find`.
