# Experiment 003 final acceptance harness

Mac-side Coder CLI harness that provisions an isolated `gcp-acceptance`
template and temporary `gcp-acceptance-*` workspace, closes the four remaining
Experiment 003 live gates, writes sanitized evidence under `../evidence/`, and
deletes only experiment-owned resources.

## Safety

- Never targets workspace `gcp-dev` or template `gcp-development`.
- Owned IDs are registered in `../owned-resources.env` (gitignored) and cleaned
  on success or failure.
- Acceptance template default TTL is set to 2h as a backstop.

## Run

Requires authenticated local Coder CLI (`coder whoami`) and the dogfood GCE
project/service-account/broker already used by `gcp-dev`.

```bash
./experiments/003-published-toolchain-integration/harness/run.sh
```

Evidence: `../evidence/RUN.md` (sanitized; no tokens or private keys).
