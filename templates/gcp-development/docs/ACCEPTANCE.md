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
- [ ] `go version` (shared checksummed toolchain)
- [ ] `codex --version`
- [ ] `cursor-agent --version` and `agent --version`
- [ ] `tmux -V` / `jq --version` / `rg --version` / `fd --version`
- [ ] With Docker enabled: `docker version` and `docker compose version`
- [ ] With Docker disabled: `docker` not required / not installed
- [ ] Interactive Bash has Mise on `PATH` (`type node`, `type python`)
- [ ] Cursor and Codex CLIs accept interactive login (no embedded credentials)

## Coder access

- [ ] Coder SSH session connects (`coder ssh <workspace>`)
- [ ] `coder config-ssh` works with a local OpenSSH client / cmux / tmux
- [ ] Agent metadata shows CPU, memory, and workspace disk via `coder stat`
- [ ] Browser IDE absent when `browser_ide=none`
- [ ] Selected browser IDE app appears when enabled
- [ ] With `enable_public_ip=false`, workspace still reachable via Coder tunnel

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
- [ ] Development tooling still available

## PADE — trusted RC mode

With `enable_trusted_rc_bindings=true` and operator-owned `rc-inputs/`:

- [ ] Signed handoff verifies → `verified-profile.yaml`
- [ ] Pinned `rc-pade` installs
- [ ] Bindings file is non-empty for allowlisted capabilities after bind
- [ ] Authorized capability (for example `github.repo.read`) works as broker policy allows
- [ ] Denied capability (for example write when broker returns 403) fails closed
- [ ] If verify/install fails, bindings remain empty and login still works for general tooling

## Restart and disk

- [ ] Stop workspace; GCE instance gone; boot disk retained
- [ ] Start again; same disk content under `$HOME` (tool caches, repos)
- [ ] Dev (and RC, when enabled) installers skip re-download when artifact SHA matches
- [ ] Auto-stop with `auto_stop_hours>0` schedules shutdown; after halt, disk still present
- [ ] `auto_stop_hours=0` leaves no pending shutdown (`sudo shutdown -c` is a no-op)
- [ ] Documented: deleting the workspace does not delete the persistent disk

## Logging / ops / consumption

- [ ] `/etc/systemd/journald.conf.d/60-coder-development.conf` has `SystemMaxUse=100M` and `RuntimeMaxUse=50M`
- [ ] `/etc/logrotate.d/rsyslog` uses daily, `maxsize 50M`, `rotate 3`, `compress`, `nodelaycompress`
- [ ] No `set -x` in active startup paths; agent not running with unnecessary debug logging
- [ ] Disk/CPU/memory metadata look sane (not stuck at empty/`0` from the old `df` awk path)
