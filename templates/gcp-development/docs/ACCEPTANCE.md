# Fresh-workspace acceptance checklist

Distinguish **automated** checks (`terraform fmt` / `init` / `validate`,
`./tests/run.sh`, module CI) from this **live GCP** checklist.

Run against a newly created workspace from this template. Do not use these steps
to publish or destroy resources from the template checkout itself. Do not modify
production broker configuration.

Consumer-side dogfood evidence for Experiment 003 (2026-12-06) is recorded in
[`experiments/003-published-toolchain-integration/README.md`](../../../experiments/003-published-toolchain-integration/README.md).
That run used updates of the existing `gcp-dev` workspace and does **not** close
every gate below (notably fresh trusted-RC-from-inception create, live
corrupted-signature rejection, allowlist/unsupported-demand distinction, and
full credential-safe probe constraints).

## Tools

After startup scripts finish:

- [ ] `git --version`
- [ ] `gh --version`
- [ ] `mise --version`
- [ ] `node --version` / `npm --version` / `python --version` / `pnpm --version` / `uv --version`
- [ ] `go version` reports `go1.27.4` (shared checksummed toolchain)
- [ ] `codex --version`
- [ ] `cursor-agent --version` and `agent --version`
- [ ] `rc --version` reports `v0.6.3` (always-on, RC bindings off)
- [ ] `rc-pade --version` reports `v0.1.0` (always-on, RC bindings off)
- [ ] `pade --version` reports `v0.4.2` (Registry module with template override)
- [ ] `tmux -V` / `jq --version` / `rg --version` / `fd --version`
- [ ] With Docker enabled: `docker version` and `docker compose version`
- [ ] With Docker disabled: `docker` not required / not installed
- [ ] Interactive Bash has Mise on `PATH` (`type node`, `type python`)
- [ ] Cursor and Codex CLIs accept interactive login (no embedded credentials)

## Coder access and egress

- [ ] Coder SSH session connects (`coder ssh <workspace>`)
- [ ] `coder config-ssh` works with a local OpenSSH client / cmux / tmux
- [ ] Agent metadata shows CPU, memory, and workspace disk via `coder stat`
- [ ] Browser IDE absent when `browser_ide=none`
- [ ] Selected browser IDE app appears when enabled
- [ ] With `enable_public_ip=false`, workspace still reachable via Coder tunnel **and** the VM can reach apt/GitHub/broker via Cloud NAT (or equivalent egress)
- [ ] Template default TTL configured via Coder (`coder templates edit … --default-ttl`); guest `shutdown` is not used
- [ ] SSH remains usable while startup scripts are still running (`start_blocks_login = false`)

## GCE identity

- [ ] Instance uses the configured `workspace_service_account` (not a hardcoded personal SA)
- [ ] Agent auth is Google instance identity
- [ ] Metadata / identity token available to the PADE broker path

## PADE — static mode

With `enable_trusted_rc_bindings=false` and non-empty `pade_broker_capabilities`
(for example both `github.repo.read` and `github.repo.write`):

- [ ] `~/.config/pade/coder-bindings.yaml` / `$PADE_BINDINGS` lists only the configured capabilities
- [ ] Authorized capability resolves as broker policy allows
- [ ] Unauthorized capability fails closed at the broker (for example write → HTTP 403; child must not run)
- [ ] Local binding presence is independent of broker authorization (configured ≠ allowed)

## PADE — general-purpose (no RC)

With RC off and empty capabilities:

- [ ] PADE CLI installs (`pade --version`)
- [ ] Bindings remain empty (`capabilities: {}`)
- [ ] Manifest validation and side-effect-free planning succeed
- [ ] Unbound capability requests are rejected
- [ ] Development tooling still available, including `rc` and `rc-pade`
- [ ] `rc profile validate` is available for local profile work and is **not** used as the signed-handoff trust root

## PADE — trusted RC mode

With `enable_trusted_rc_bindings=true`, empty static `pade_broker_capabilities`,
and operator-owned `rc-inputs/` (including `allow-capabilities.txt` as the
binding allowlist source). The template example bundle is the Exp016
published-vocabulary handoff (`rc.source_control` / source-control `0.2.0`);
replace for your domain before production use.

- [ ] No private `signer.key` present under `rc-inputs/` or materialized handoff in the success path
- [ ] Signed handoff verifies → `verified-profile.yaml` with profile digest `d7500e07…` for the example Exp016 bundle (handoff.Verify; not `rc profile validate`)
- [ ] DevelopmentSession digest `2e4d0b11…` for the example Exp016 dogfood path (when bind succeeds)
- [ ] Always-on `after-certainty-rc-pade-install` sync completes with pinned `rc-pade` `v0.1.0` before bind
- [ ] Stale bindings are revoked to `capabilities: {}` before trust evaluation
- [ ] Bindings file is non-empty for allowlisted capabilities after bind (static caps empty; bindings come from Profile + policy)
- [ ] Changing `allow-capabilities.txt` changes the capabilities passed into `rc-pade-bindings`
- [ ] Unsupported demand and allowlist rejection remain distinguishable from verification failures (**still an open Experiment 003 gate**)
- [ ] Authorized capability (`github.repo.read`) works as broker policy allows
- [ ] Denied capability (`github.repo.write` when broker returns 403) fails closed; write child must not run
- [ ] Full credential-safe probes follow Exp016/Exp003 constraints (Material-only token, fixed `api.github.com`, `curl -q`, `--proto '=https'`, `--max-redirs 0`, token via 0600 header file, no ambient `gh`). Exp001-style read probes and credential-presence checks alone are insufficient (**still an open Experiment 003 gate**)
- [ ] Live corrupted or untrusted handoff signature prevents projection and capability activation (**still an open Experiment 003 gate**; automated coverage exists in `tests/rc_verify.sh`)
- [ ] If verify/install fails, bindings remain empty and login still works for general tooling

### Verify-path failure note

An empty `signer.key` placeholder can force verify-path rejection, withheld sync
completion, cleared stale bindings, and absent Profile/DevelopmentSession while
SSH/tools remain available. That is **not** a substitute for live
**corrupted-signature** rejection testing.

## Restart and disk

- [ ] Coder stop (or TTL autostop): GCE instance gone; boot disk retained; Coder reports Stopped
- [ ] Start again: same disk content under `$HOME` (tool caches, repos); normal start flow; boot ID changes
- [ ] Dev (and RC, when enabled) installers skip re-download when artifact SHA matches (for example cached `rc-pade` release)
- [ ] Trusted-RC artifacts regenerate with identical digests after stop/start when inputs are unchanged
- [ ] Workspace **deletion** destroys `google_compute_disk.root` (data loss unless separately exported)
- [ ] Fresh workspace with trusted RC enabled from inception (**still an open Experiment 003 gate**; dogfood updates of an existing workspace are not sufficient)

## Logging / ops / consumption

- [ ] `/etc/systemd/journald.conf.d/60-coder-development.conf` has `SystemMaxUse=100M` and `RuntimeMaxUse=50M`
- [ ] `/etc/logrotate.d/rsyslog` uses daily, `maxsize 50M`, `rotate 3`, `compress`, `nodelaycompress`
- [ ] No `set -x` in active startup paths; agent not running with unnecessary debug logging
- [ ] Disk/CPU/memory metadata look sane (not stuck at empty/`0` from the old `df` awk path)
