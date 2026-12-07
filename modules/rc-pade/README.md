---
display_name: rc-pade
description: Install the released rc-pade CLI in a Coder workspace with checksum verification
icon: ../../../../.icons/rc-pade.svg
verified: false
tags: [helper, integration, cli, security]
---

# rc-pade

Installs the released [`rc-pade`](https://github.com/After-Certainty/rc-pade)
CLI in a Coder workspace. Installation is intentionally independent of PADE,
`rc-cli`, Go compilation, and signed-handoff verification.

```tf
module "rc_pade" {
  source   = "git::https://github.com/After-Certainty/pade-coder.git//modules/rc-pade"
  agent_id = coder_agent.main.id
}
```

Override the default pin when needed:

```tf
module "rc_pade" {
  source          = "git::https://github.com/After-Certainty/pade-coder.git//modules/rc-pade"
  agent_id        = coder_agent.main.id
  rc_pade_version = "v0.1.0"
}
```

## What it does

On workspace start, the module:

1. selects the Linux `amd64` or `arm64` release for the workspace architecture;
2. downloads the release `SHA256SUMS` and verifies the selected archive;
3. installs `rc-pade` under a restart-safe release cache and links
   `~/.local/bin/rc-pade`;
4. adds `~/.local/bin` to `PATH` in normal shell startup files;
5. runs `rc-pade --version` and probes `rc-pade bind --help`.

The module uses a non-blocking `coder_script` (login is not blocked) and
materializes the installer at
`~/.coder-modules/after-certainty/rc-pade/scripts/install.sh`, writing output to
`~/.coder-modules/after-certainty/rc-pade/logs/install.log`.

Unlike `coder-utils` installers, this module completes its Coder sync name
**only after** checksum verification and version checks succeed. A failed
install skips sync completion so dependents waiting on `module.rc_pade.scripts`
remain fail-closed. Dependent Coder scripts should wait with:

```bash
coder exp sync want <self> ${join(" ", module.rc_pade.scripts)}
```

Restart-safe installs skip re-download when the cached artifact digest still
matches and the cached binary still reports the expected version. Damaged or
wrong-version caches are reinstalled. Staged candidates are validated before
cache promotion so failed updates leave any previous working installation in
place.

## Outputs

- `rc_pade_version`: normalized release tag (for example `v0.1.0`)
- `executable_path`: `~/.local/bin/rc-pade`
- `rc_pade_command`: same path, named for
  [`modules/rc-pade-bindings`](../rc-pade-bindings/) consumers
- `scripts`: Coder synchronization names to pass as binding prerequisites

## Composition with bindings

Keep installation separate from handoff verification, capability projection, and
broker authorization:

```tf
module "rc_pade" {
  source   = "git::https://github.com/After-Certainty/pade-coder.git//modules/rc-pade"
  agent_id = coder_agent.main.id
}

module "rc_pade_bindings" {
  source   = "git::https://github.com/After-Certainty/pade-coder.git//modules/rc-pade-bindings"
  agent_id = coder_agent.main.id

  verified_profile_path = "~/.config/pade/rc-downstream/verified-profile.yaml"
  policy_path           = "~/.config/pade/rc-downstream/policy.yaml"
  allow_capabilities    = ["github.repo.read"]

  broker_binding = module.pade.broker_binding
  bindings_path  = module.pade.bindings_path
  pade_scripts   = module.pade.scripts

  prerequisite_scripts = concat(
    ["rc-handoff-verify"],
    module.rc_pade.scripts,
  )

  rc_pade_command = module.rc_pade.rc_pade_command
}
```

The caller still owns signed-handoff verification. This module only installs the
released `rc-pade` binary.

## Boundaries

- Default pin is released **`v0.1.0`**.
- Official Linux architectures only (`amd64`, `arm64`).
- Does not require `rc-cli`, Go, PADE installation, or a signed handoff merely
  to install.
- Does not write PADE bindings or authorize broker capabilities.
- Apache License 2.0 (repository root).

## Prerequisites

- A Linux workspace with `curl`, `tar`, `sha256sum`, `awk`, and `find`.
