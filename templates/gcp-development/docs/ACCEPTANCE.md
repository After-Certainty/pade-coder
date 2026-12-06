# Fresh-workspace acceptance checklist

Distinguish **automated** checks (`terraform fmt` / `init` / `validate`,
`./tests/run.sh`, module CI) from this **live GCP** checklist.

Run against a newly created workspace from this template. Do not use these steps
to publish or destroy resources from the template checkout itself. Do not modify
production broker configuration.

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

## GCE identity

- [ ] Instance uses the configured `workspace_service_account` (not a hardcoded personal SA)
- [ ] Agent auth is Google instance identity
- [ ] Metadata / identity token available to the PADE broker path

## PADE — static mode

With `enable_trusted_rc_bindings=false` and non-empty `pade_broker_capabilities`:

- [ ] `~/.config/pade/coder-bindings.yaml` lists only the configured capabilities
- [ ] Authorized capability resolves as broker policy allows
- [ ] Unauthorized capability fails closed at the broker

## PADE — general-purpose (no RC)

With RC off and empty capabilities:

- [ ] PADE CLI installs (`pade --version`)
- [ ] Bindings remain empty (`capabilities: {}`)
- [ ] Development tooling still available, including `rc` and `rc-pade`
- [ ] `rc profile validate` is available for local profile work and is **not** used as the signed-handoff trust root

## PADE — trusted RC mode

With `enable_trusted_rc_bindings=true` and operator-owned `rc-inputs/` (including
`allow-capabilities.txt` as the binding allowlist source). The template example
bundle is the Exp016 published-vocabulary handoff (`rc.source_control` /
source-control `0.2.0`); replace for your domain before production use.

- [ ] No private `signer.key` present under `rc-inputs/` or materialized handoff
- [ ] Signed handoff verifies → `verified-profile.yaml` with profile digest `d7500e07…` for the example Exp016 bundle (handoff.Verify; not `rc profile validate`)
- [ ] Always-on `after-certainty-rc-pade-install` sync completes with pinned `rc-pade` `v0.1.0` before bind
- [ ] Stale bindings are revoked to `capabilities: {}` before trust evaluation
- [ ] Bindings file is non-empty for allowlisted capabilities after bind
- [ ] Changing `allow-capabilities.txt` changes the capabilities passed into `rc-pade-bindings`
- [ ] Unsupported demand and allowlist rejection remain distinguishable from verification failures
- [ ] Authorized capability (`github.repo.read`) works as broker policy allows
- [ ] Denied capability (`github.repo.write` when broker returns 403) fails closed; write child must not run
- [ ] Credential-safe probes follow Exp016 constraints (Material-only token, fixed `api.github.com`, `curl -q`, no token on argv, no ambient `gh`)
- [ ] Corrupted or untrusted handoff prevents projection and capability activation
- [ ] If verify/install fails, bindings remain empty and login still works for general tooling

## Restart and disk

- [ ] Coder stop (or TTL autostop): GCE instance gone; boot disk retained; Coder reports Stopped
- [ ] Start again: same disk content under `$HOME` (tool caches, repos); normal start flow
- [ ] Dev (and RC, when enabled) installers skip re-download when artifact SHA matches
- [ ] Workspace **deletion** destroys `google_compute_disk.root` (data loss unless separately exported)

## Logging / ops / consumption

- [ ] `/etc/systemd/journald.conf.d/60-coder-development.conf` has `SystemMaxUse=100M` and `RuntimeMaxUse=50M`
- [ ] `/etc/logrotate.d/rsyslog` uses daily, `maxsize 50M`, `rotate 3`, `compress`, `nodelaycompress`
- [ ] No `set -x` in active startup paths; agent not running with unnecessary debug logging
- [ ] Disk/CPU/memory metadata look sane (not stuck at empty/`0` from the old `df` awk path)
