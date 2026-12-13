# pade-coder

Coder integration for [PADE](https://github.com/After-Certainty/pade).

The repository explores a narrow integration boundary:

> How should a Coder workspace acquire the PADE Consumer, connect to a PADE broker, and use runtime-native workload identity without making Coder-specific behavior part of PADE core?

## Status

Early integration work. The reusable PADE module lives under
[`modules/pade`](modules/pade). Independently reusable install modules for
Runtime Conditions tooling ([`modules/rc-cli`](modules/rc-cli)) and
[`modules/rc-pade`](modules/rc-pade) prepare Registry distribution of the
released CLIs. An optional
[`modules/rc-pade-bindings`](modules/rc-pade-bindings) helper serializes
already-verified Runtime Conditions demand behind PADE installation and invokes
the validator-independent `rc-pade bind` boundary.

The maintained reference Coder template is
[`templates/gcp-development`](templates/gcp-development): a terminal-first
Debian 12 GCE workspace that consumes the published Registry PADE module and
keeps trusted RC bindings optional for everyday development. The template's
example trusted-RC path reuses
[`rc-pade` Experiment 016](https://github.com/After-Certainty/rc-pade/tree/main/experiments/016-published-toolchain-handoff)
published-vocabulary producer evidence; see
[Experiment 003](experiments/003-published-toolchain-integration/README.md)
(complete as of the 2026-12-07 final live acceptance harness).

The original module dogfood remains the historical Experiment 001 result:
GCE identity, Linux amd64, PADE v0.3.0, and broker-authorized
`github.repo.read`. Later cross-repository
[`rc-pade` Experiments 013–016](https://github.com/After-Certainty/rc-pade/tree/main/experiments)
exercised the same pade-coder dynamic bindings contract with released PADE
Consumers, module-managed bindings, GCE identity, signed RC handoff
verification, authorized `github.repo.read`, and broker-denied
`github.repo.write`.

The PADE module is published in the public Coder Registry as
`registry.coder.com/after-certainty/pade/coder` version `1.0.0`
([coder/registry#1166](https://github.com/coder/registry/pull/1166)).
The in-repo PADE module default is now Consumer **`v0.4.3`**. Live GCE/broker
authorize/deny with this pin was observed on `gcp-dev` on 2026-12-12. Historical
Experiment 003 live acceptance remains recorded against **`v0.4.2`**. Published
Registry package `1.0.0` still ships default `v0.4.1` until a subsequent
Registry republish.
`rc-cli` and `rc-pade` install modules are prepared in-repo but not yet
submitted upstream.

## Architecture

```text
Coder template / workspace
        |
        | workspace lifecycle
        v
pade-coder
        |
        | install + trusted local broker binding
        v
PADE Consumer ---------------> PADE broker
        ^                          |
        |                          | authorization + fulfillment
runtime workload identity          v
(GCE in Experiment 001)       provider systems
```

For dynamic Runtime Conditions demand, the optional path is:

```text
trusted RC handoff
      ↓
verification
      ↓
verified Profile bytes
      ↓
modules/rc-pade-bindings
      ↓
rc-pade bind
      ↓
module.pade.bindings_path
      ↓
PADE Consumer → broker
```

Coder owns workspace lifecycle. Runtime Conditions validation/trust remains
upstream. `rc-pade` owns platform support/mapping. The underlying runtime owns
workload identity. PADE consumes that identity and mediates authorized
capabilities.

## Reference template

[`templates/gcp-development`](templates/gcp-development) is the maintained
GCP development environment. It demonstrates Registry-based PADE installation,
optional static or trusted-RC bindings, pinned development tooling, and the
published-toolchain handoff shape from Experiment 016 without making that
handoff bundle mandatory for everyday development.

See the [template README](templates/gcp-development/README.md) for
prerequisites, parameters, lifecycle, and verification.

## Modules

### PADE

A Coder template can add PADE from the Registry (published package default is
still `v0.4.1` until republish):

```tf
module "pade" {
  source  = "registry.coder.com/after-certainty/pade/coder"
  version = "1.0.0"

  agent_id            = coder_agent.main.id
  pade_version        = "v0.4.3"
  broker_endpoint     = var.pade_broker_endpoint
  broker_identity     = "gce"
  broker_capabilities = ["github.repo.read"]
}
```

Direct Git installation uses the in-repo default Consumer `v0.4.3`:

```tf
module "pade" {
  source = "git::https://github.com/After-Certainty/pade-coder.git//modules/pade"

  agent_id            = coder_agent.main.id
  broker_endpoint     = var.pade_broker_endpoint
  broker_identity     = "gce"
  broker_capabilities = ["github.repo.read"]
}
```

The module installs the released PADE CLI, verifies its release checksum, and
writes a separate module-managed binding at
`~/.config/pade/coder-bindings.yaml`. Runtime Conditions remain optional and
outside this module.

See [modules/pade/README.md](modules/pade/README.md) for the current contract.

### Runtime Conditions CLI (`rc-cli`)

Standalone checksum-verified installer for released `rc` (`v0.6.3` default).
Independent of PADE and `rc-pade`:

```tf
module "rc_cli" {
  source   = "git::https://github.com/After-Certainty/pade-coder.git//modules/rc-cli"
  agent_id = coder_agent.main.id
}
```

See [modules/rc-cli/README.md](modules/rc-cli/README.md).

### rc-pade installer

Standalone checksum-verified installer for released `rc-pade` (`v0.1.0`
default). Does not require `rc-cli`, Go, PADE, or a signed handoff merely to
install:

```tf
module "rc_pade" {
  source   = "git::https://github.com/After-Certainty/pade-coder.git//modules/rc-pade"
  agent_id = coder_agent.main.id
}
```

See [modules/rc-pade/README.md](modules/rc-pade/README.md).

### Optional verified RC → PADE bindings

Templates using dynamic bindings can keep `broker_capabilities = []`, install
`rc-pade` via the reusable module, and bind after an upstream verifier has
produced exact verified Profile bytes:

```tf
module "pade" {
  source              = "git::https://github.com/After-Certainty/pade-coder.git//modules/pade"
  agent_id            = coder_agent.main.id
  broker_endpoint     = var.pade_broker_endpoint
  broker_capabilities = []
}

module "rc_pade" {
  source   = "git::https://github.com/After-Certainty/pade-coder.git//modules/rc-pade"
  agent_id = coder_agent.main.id
}

module "rc_cli" {
  source   = "git::https://github.com/After-Certainty/pade-coder.git//modules/rc-cli"
  agent_id = coder_agent.main.id
}

module "rc_pade_bindings" {
  source   = "git::https://github.com/After-Certainty/pade-coder.git//modules/rc-pade-bindings"
  agent_id = coder_agent.main.id

  verified_profile_path = "~/.config/pade/rc-downstream/verified-profile.yaml"
  policy_path           = "~/.config/pade/rc-downstream/policy.yaml"
  allow_capabilities    = ["github.repo.read", "github.repo.write"]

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

`rc-cli` is optional in composed layouts. The verifier sync name remains
caller-owned. The bindings helper does not validate Runtime Conditions or adopt
a signing format.

See
[modules/rc-pade-bindings/README.md](modules/rc-pade-bindings/README.md).

### Registry publication (deferred)

Do **not** submit upstream Registry PRs from this workstream yet. Remaining
steps after merge and Experiment 003 acceptance findings:

1. Republish PADE to the Coder Registry with a new module version whose default
   Consumer is `v0.4.3`.
2. Submit `modules/rc-cli` and `modules/rc-pade` as new Registry modules
   (frontmatter, icons, Apache-2.0, tests green).
3. Hold `modules/rc-pade-bindings` Registry publication and any substantive
   binding-orchestration changes until Experiment 003 remaining gates close
   (fresh trusted-RC create, live corrupted-signature rejection,
   allowlist/unsupported-demand distinction, full credential-safe probes).
4. Optionally migrate `templates/gcp-development` to consume the published
   install modules later; that template is intentionally untouched here.

## Experiments

### Experiment 001 — GCE-backed Coder → PADE broker

[Experiment 001](experiments/001-gce-broker/README.md) builds on the earlier
`rc-pade` identity work:

- Docker-backed Coder did not expose a suitable PADE workload identity.
- GCE-backed Coder exposed Google/GCE metadata identity.
- PADE v0.3.0 used that identity against the deployed multi-issuer broker to
  obtain scoped `github.repo.read` material without durable provider
  credentials in the workspace.

The live run with the module succeeded; see the
[recorded result](experiments/001-gce-broker/README.md#live-result-2026-10-06).

### Experiment 002 — verified RC → rc-pade bind

[Experiment 002](experiments/002-rc-pade-bindings/README.md) is the consumer-
side mirror of `rc-pade` Experiment 015 for the optional helper. It replaces
the historical Experiment 011 adapter/report dependency from the Coder startup
path with the current `rc-pade bind --verified-profile` interface while
preserving the signed handoff, dynamic empty bindings, and broker
authorization boundaries.

### Experiment 003 — published toolchain and Registry integration

[Experiment 003](experiments/003-published-toolchain-integration/README.md)
composes independently released RC / rc-pade / PADE tooling on the maintained
GCP development template, consuming Registry PADE module `1.0.0` and Experiment
016 producer evidence. Consumer-side dogfood (2026-12-06) plus an isolated
final harness (2026-12-07) closed all live acceptance gates — including fresh
trusted-RC create, corrupted-signature rejection, allowlist vs unsupported
demand distinction, and full credential-safe probes — without modifying
`gcp-dev` or the active `gcp-development` template.

## Responsibility boundary

This repository owns:

- reusable Terraform for adding PADE to Coder workspaces;
- Coder-specific PADE installation and bootstrap;
- reusable checksum-verified installers for released `rc-cli` and `rc-pade`;
- trusted local broker binding configuration;
- optional Coder lifecycle orchestration from **already verified** RC demand to
  `rc-pade bind`;
- the maintained GCP development reference template;
- integration tests and examples that prove the Coder/PADE contract;
- the published Coder Registry PADE module contribution and prepared follow-on
  Registry module contributions for `rc-cli` / `rc-pade`.

It does not own:

- Runtime Conditions semantics, validation, or signed-handoff standards;
- RC → PADE projection semantics;
- PADE protocol or portable intent changes;
- PADE broker implementation;
- broker deployment infrastructure or authorization policy;
- Cursor-, Claude-, Codex-, or other agent-specific permission models;
- durable provider authority inside the workspace.

Related projects:

- [PADE](https://github.com/After-Certainty/pade) — portable development-session capability intent and Consumer/Broker contracts.
- [pade-broker-deployment](https://github.com/After-Certainty/pade-broker-deployment) — concrete broker deployment and operator policy.
- [rc-pade](https://github.com/After-Certainty/rc-pade) — Runtime Conditions → PADE support/mapping and signed-handoff integration evidence.

## Design rule

Keep the dependency direction simple:

```text
Coder integration --> PADE contracts
Coder integration --> optional rc-pade CLI boundary
PADE core          -X-> Coder integration
RC core            -X-> PADE/Coder integration
```

Integration evidence may reveal missing generic seams, but Coder-specific
concepts should not leak into PADE core and PADE-specific concepts should not
leak into Runtime Conditions.

## License

Apache License 2.0.
