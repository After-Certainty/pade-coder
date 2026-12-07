# Experiment 003 Final Live Acceptance — Evidence

> Historical record of the 2026-12-07 live gate run. Subsequent harness
> hardening (unique per-run ownership, fail-closed cleanup, stricter probes)
> does not rewrite this evidence; see `harness/README.md`.

- UTC start: 2026-12-07T01:39:04Z
- Host: local Mac harness via authenticated Coder CLI
- Acceptance template: `gcp-acceptance` (isolated; `gcp-development` untouched)
- Protected workspace: `gcp-dev` must remain untouched

## Component pins (expected)

| Component | Pin |
|---|---|
| Registry PADE module | `1.0.0` |
| PADE Consumer | `v0.4.2` |
| rc-cli | `v0.6.3` |
| rc-pade | `v0.1.0` |
| Go (verifier) | `go1.27.4` |
| Profile digest | `d7500e073999c659779e5234edb48b16de4ceddf2ca8903fce88d95e0b6fb214` |
| DevelopmentSession digest | `2e4d0b1153f8075cf1f993d35de4dfcbe6acea9d69bf0004f4c56fc0bc0ab9df` |

## Gate results


### Preflight


```text
exp003-harness: coder preflight ok
[  Coder is running at http://127.0.0.1:3000, You're authenticated as ksteffe !
]
```


### Coder list (before)


```text
WORKSPACE          TEMPLATE         STATUS   HEALTHY  LAST BUILT  CURRENT VERSION  OUTDATED  STARTS AT  STOPS AFTER  
  ksteffe/gcp-dev  gcp-development  Started  true     1h40m       v8               false                8h           
```


### Gate 1 — non-blocking SSH

- Agent SSH reachable while startup scripts may still be running (`start_blocks_login = false`).

### Probe: pins


```text
pade: pade version v0.4.2 (41d0613, built 2026-11-15T05:34:56Z)
rc: rc v0.6.3 (c782bf7043638c839ac8cf8c4f46733a8f666cf2)
rc-pade: v0.1.0 (b06d429, built 2026-12-06T20:44:19Z)
go: go version go1.27.4 linux/amd64
PINS_OK
```


### Probe: handoff_success


```text
profile_sha256=d7500e073999c659779e5234edb48b16de4ceddf2ca8903fce88d95e0b6fb214
session_sha256=2e4d0b1153f8075cf1f993d35de4dfcbe6acea9d69bf0004f4c56fc0bc0ab9df
HANDOFF_SUCCESS_OK
```


### Probe: tools_available


```text
git=git version 2.39.5
tmux=tmux 3.3a
node=v24.21.0
python=Python 3.13.11
rc=rc v0.6.3 (c782bf7043638c839ac8cf8c4f46733a8f666cf2)
rc-pade=v0.1.0 (b06d429, built 2026-12-06T20:44:19Z)
pade=pade version v0.4.2 (41d0613, built 2026-11-15T05:34:56Z)
TOOLS_OK
```


### Gate 1 — result

- **Passed**: fresh workspace with trusted RC from inception; pins; Exact Profile/DevelopmentSession digests; projected broker bindings; SSH/tools available.

### Probe: credential_safe_read


```text
CREDENTIAL_SAFE_READ_OK
```


### Probe: credential_safe_write_deny


```text
WRITE_EXIT:1
WRITE_CHILD:not_run
DENY_CLASS:HTTP_403
CREDENTIAL_SAFE_WRITE_DENY_OK
```


### Gate 4 — result

- **Passed**: Material-only read fulfillment; write broker denial with child not run; curl -q / HTTPS-only / no redirects / 0600 header file constraints enforced by probes.

### Probe: verify_failure


```text
VERIFY_FAILURE_OK
--- run.log excerpt ---
rc-trusted-bindings: verifier: untrusted_handoff evidence_untrusted: signature does not match configured trusted public key
rc-trusted-bindings: STOP: untrusted_handoff verification_failed rc=1
rc-trusted-bindings: sync_complete_skipped_after_failure
```


### Probe: tools_available_after_crypto_reject


```text
git=git version 2.39.5
tmux=tmux 3.3a
node=v24.21.0
python=Python 3.13.11
rc=rc v0.6.3 (c782bf7043638c839ac8cf8c4f46733a8f666cf2)
rc-pade=v0.1.0 (b06d429, built 2026-12-06T20:44:19Z)
pade=pade version v0.4.2 (41d0613, built 2026-11-15T05:34:56Z)
TOOLS_OK
```


### Gate 2 — crypto rejection

- **Passed**: byte-flipped `evidence.sig` rejected; sync complete withheld; stale bindings cleared; verified Profile/DevelopmentSession absent; SSH/tools remain.

### Probe: handoff_success_after_recovery


```text
profile_sha256=d7500e073999c659779e5234edb48b16de4ceddf2ca8903fce88d95e0b6fb214
session_sha256=2e4d0b1153f8075cf1f993d35de4dfcbe6acea9d69bf0004f4c56fc0bc0ab9df
HANDOFF_SUCCESS_OK
```


### Probe: credential_safe_read_after_recovery


```text
CREDENTIAL_SAFE_READ_OK
```


### Gate 2 — recovery

- **Passed**: restored trusted inputs; identical digests; read fulfillment works.

### Probe: tools_available_allowlist


```text
git=git version 2.39.5
tmux=tmux 3.3a
node=v24.21.0
python=Python 3.13.11
rc=rc v0.6.3 (c782bf7043638c839ac8cf8c4f46733a8f666cf2)
rc-pade=v0.1.0 (b06d429, built 2026-12-06T20:44:19Z)
pade=pade version v0.4.2 (41d0613, built 2026-11-15T05:34:56Z)
TOOLS_OK
```


### Gate 3a bind script logs


```text
==> ⧗ Running workspace agent startup scripts (non-blocking)
=== ✘ Running workspace agent startup scripts (non-blocking) [16427ms]
Warning: A startup script exited with an error and your workspace may be incomplete.
For more information and troubleshooting, see https://coder.com/docs/@v2.39.4/admin/templates/troubleshooting#startup-script-exited-with-an-error and https://coder.com/docs/admin/templates/troubleshooting
bash: -c: option requires an argument
=== /tmp/coder-script-bc01d8ba-2ce1-40f9-99ae-6a8a2a207803.log ===
Unit "after-certainty-rc-pade-bindings" declared dependencies: [after-certainty-pade-install_script, after-certainty-rc-trusted-bindings, after-certainty-rc-pade-install]
Unit "after-certainty-rc-pade-bindings" is waiting for dependencies to be satisfied: [after-certainty-pade-install_script, after-certainty-rc-pade-install, after-certainty-rc-trusted-bindings]
Unit "after-certainty-rc-pade-bindings" finished waiting for dependencies: [after-certainty-pade-install_script, after-certainty-rc-pade-install, after-certainty-rc-trusted-bindings]
rc-pade: projected capability "github.repo.write" is not approved by the operator allowlist
```


### Gate 3a — result

- **Passed**: verify completed; bind withheld; allowlist stderr class matched; empty bindings; DevelopmentSession absent (wait_bind_failure_after_verify).

### Probe: tools_available_unsupported


```text
git=git version 2.39.5
tmux=tmux 3.3a
node=v24.21.0
python=Python 3.13.11
rc=rc v0.6.3 (c782bf7043638c839ac8cf8c4f46733a8f666cf2)
rc-pade=v0.1.0 (b06d429, built 2026-12-06T20:44:19Z)
pade=pade version v0.4.2 (41d0613, built 2026-11-15T05:34:56Z)
TOOLS_OK
```


### Gate 3b bind script logs


```text
==> ⧗ Running workspace agent startup scripts (non-blocking)
=== ✘ Running workspace agent startup scripts (non-blocking) [17398ms]
Warning: A startup script exited with an error and your workspace may be incomplete.
For more information and troubleshooting, see https://coder.com/docs/@v2.39.4/admin/templates/troubleshooting#startup-script-exited-with-an-error and https://coder.com/docs/admin/templates/troubleshooting
bash: -c: option requires an argument
=== /tmp/coder-script-88f46442-4398-4c02-b821-7a63c6b4684f.log ===
Unit "after-certainty-rc-pade-bindings" declared dependencies: [after-certainty-pade-install_script, after-certainty-rc-trusted-bindings, after-certainty-rc-pade-install]
Unit "after-certainty-rc-pade-bindings" is waiting for dependencies to be satisfied: [after-certainty-pade-install_script, after-certainty-rc-pade-install, after-certainty-rc-trusted-bindings]
Unit "after-certainty-rc-pade-bindings" finished waiting for dependencies: [after-certainty-pade-install_script, after-certainty-rc-pade-install, after-certainty-rc-trusted-bindings]
rc-pade: unsupported Runtime Conditions demand: no projection rule matches condition[0] (rc.source_control/git)
```


### Gate 3b — result

- **Passed**: verify completed; bind withheld; unsupported-demand stderr class matched; distinguishable from allowlist and signature rejection.

### Probe: handoff_success_final


```text
profile_sha256=d7500e073999c659779e5234edb48b16de4ceddf2ca8903fce88d95e0b6fb214
session_sha256=2e4d0b1153f8075cf1f993d35de4dfcbe6acea9d69bf0004f4c56fc0bc0ab9df
HANDOFF_SUCCESS_OK
```


### Probe: credential_safe_write_deny_final


```text
WRITE_EXIT:1
WRITE_CHILD:not_run
DENY_CLASS:HTTP_403
CREDENTIAL_SAFE_WRITE_DENY_OK
```


### Gate 3 — overall

- **Passed**: unsupported required demand, allowlist exclusion, valid allowlisted demand (Gate 1), and broker denial after successful projection (Gate 4 / final restore) are independently distinguishable.

### Overall

- All four remaining Experiment 003 live acceptance gates **passed**.
- Automated coverage (template `tests/rc_verify.sh`, `tests/run.sh`) remains distinct from this live evidence.

### Coder list (before owned cleanup)


```text
WORKSPACE                                TEMPLATE         STATUS   HEALTHY  LAST BUILT  CURRENT VERSION  OUTDATED  STARTS AT  STOPS AFTER  
  ksteffe/gcp-acceptance-20261207013903  gcp-acceptance   Started  true     1m          baseline-final   false                2h           
  ksteffe/gcp-dev                        gcp-development  Started  true     1h59m       v8               false                8h           
```


### Coder list (after cleanup)


```text
WORKSPACE          TEMPLATE         STATUS   HEALTHY  LAST BUILT  CURRENT VERSION  OUTDATED  STARTS AT  STOPS AFTER  
  ksteffe/gcp-dev  gcp-development  Started  true     1h59m       v8               false                8h           
```


## Cleanup

- Harness status: **passed**
- UTC end: 2026-12-07T01:58:06Z
- Acceptance workspace under test: `gcp-acceptance-20261207013903`
- Protected resources: `gcp-dev` / `gcp-development` were never targeted by harness cleanup or mutation.
