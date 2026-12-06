locals {
  rc_enabled        = var.enable_trusted_rc_bindings
  pade_capabilities = local.rc_enabled ? toset([]) : var.pade_broker_capabilities

  # Shared checksummed Go toolchain for development tooling and optional RC builds.
  rc_go_version = "1.26.10"
  rc_go_sha256  = "ccfe7ae822d2c2f41f4fe7c956199967a4dac22d0ee0d2b2bfdb440aab3b20c5"

  # Single operator-owned allowlist for trusted RC bindings. Parsed from
  # rc-inputs/allow-capabilities.txt (comma-separated capability names).
  rc_allow_capabilities_raw = trimspace(file("${path.module}/rc-inputs/allow-capabilities.txt"))
  rc_allow_capabilities = toset(compact([
    for capability in split(",", local.rc_allow_capabilities_raw) : trimspace(capability)
  ]))

  # filebase64 for all embeds: evidence.sig and trusted.pub are raw binary.
  # Loaded as an example operator bundle; scripts run only when RC is enabled.
  rc_input_handoff_profile_b64   = filebase64("${path.module}/rc-inputs/handoff/profile.yaml")
  rc_input_handoff_evidence_b64  = filebase64("${path.module}/rc-inputs/handoff/evidence.json")
  rc_input_handoff_signature_b64 = filebase64("${path.module}/rc-inputs/handoff/evidence.sig")
  rc_input_ext_common_b64        = filebase64("${path.module}/rc-inputs/handoff/extensions/6f74ec92447e1997fadac6862f6dfc886bc42ea8ec73d1c4e2979d48d49bd157.yaml")
  rc_input_ext_env_b64           = filebase64("${path.module}/rc-inputs/handoff/extensions/36d3fb00f63f88f003e499153258522d6f8ea63677fb409a2cf3ffd5beb787dc.yaml")
  rc_input_ext_ga_b64            = filebase64("${path.module}/rc-inputs/handoff/extensions/db303fb46325eea8db4196ed83ad8ea6d91f5d49af3e226fea7cfaf1f8b5248d.yaml")
  rc_input_ext_sc_b64            = filebase64("${path.module}/rc-inputs/handoff/extensions/e6ab6b30b00cee3d345174a4aede0504f72013e5639b1aa23fc5e683995f704f.yaml")
  rc_input_trusted_pub_b64       = filebase64("${path.module}/rc-inputs/trusted.pub")
  rc_input_policy_b64            = filebase64("${path.module}/rc-inputs/policy.yaml")
  rc_input_allow_b64             = filebase64("${path.module}/rc-inputs/allow-capabilities.txt")
  rc_input_source_b64            = filebase64("${path.module}/rc-inputs/SOURCE.txt")
  rc_input_verify_main_b64       = filebase64("${path.module}/rc-inputs/verify-handoff/main.go")

  rc_demos_commit          = "853eab3c2c04f9d1059b2dbd64ea91996828a3a9"
  rc_go_rc_profiler_commit = "5d2e860e48842b89ec83414123a7e59228f61d36"
  rc_pade_bind_commit      = "43226ef96ae09419b6253a6eb364fd44a0ac1305"
}

check "rc_allow_capabilities_when_enabled" {
  assert {
    condition = !local.rc_enabled || (
      length(local.rc_allow_capabilities) > 0 &&
      alltrue([for capability in local.rc_allow_capabilities : can(regex("^[A-Za-z0-9._-]+$", capability))])
    )
    error_message = "When enable_trusted_rc_bindings is true, rc-inputs/allow-capabilities.txt must list one or more non-empty capability names (letters, digits, '.', '_', '-')."
  }
}

module "pade" {
  count   = data.coder_workspace.me.start_count
  source  = "registry.coder.com/after-certainty/pade/coder"
  version = "1.0.0"

  agent_id            = coder_agent.main.id
  pade_version        = "v0.4.1"
  broker_endpoint     = var.pade_broker_endpoint
  broker_identity     = "gce"
  broker_capabilities = local.pade_capabilities
}

# Optional trusted downstream path: verify signed handoff, install pinned
# rc-pade, then bind through modules/rc-pade-bindings. Disabled by default so
# general-purpose development does not require the Experiment 015 handoff.
resource "coder_script" "rc_handoff_verify" {
  count              = local.rc_enabled ? data.coder_workspace.me.start_count : 0
  agent_id           = coder_agent.main.id
  display_name       = "RC Signed Handoff Verify"
  run_on_start       = true
  start_blocks_login = false
  timeout            = 1800
  script = join("\n", [
    local.user_script_header,
    local.download_script,
    local.go_toolchain_script,
    templatefile("${path.module}/scripts/rc-verify.sh.tftpl", {
      bindings_path                  = module.pade[count.index].bindings_path
      pade_scripts                   = join(" ", module.pade[count.index].scripts)
      rc_demos_commit                = local.rc_demos_commit
      rc_go_rc_profiler_commit       = local.rc_go_rc_profiler_commit
      rc_input_allow_b64             = local.rc_input_allow_b64
      rc_input_ext_common_b64        = local.rc_input_ext_common_b64
      rc_input_ext_env_b64           = local.rc_input_ext_env_b64
      rc_input_ext_ga_b64            = local.rc_input_ext_ga_b64
      rc_input_ext_sc_b64            = local.rc_input_ext_sc_b64
      rc_input_handoff_evidence_b64  = local.rc_input_handoff_evidence_b64
      rc_input_handoff_profile_b64   = local.rc_input_handoff_profile_b64
      rc_input_handoff_signature_b64 = local.rc_input_handoff_signature_b64
      rc_input_policy_b64            = local.rc_input_policy_b64
      rc_input_source_b64            = local.rc_input_source_b64
      rc_input_trusted_pub_b64       = local.rc_input_trusted_pub_b64
      rc_input_verify_main_b64       = local.rc_input_verify_main_b64
    }),
  ])
}

resource "coder_script" "rc_pade_install" {
  count              = local.rc_enabled ? data.coder_workspace.me.start_count : 0
  agent_id           = coder_agent.main.id
  display_name       = "Install pinned rc-pade"
  run_on_start       = true
  start_blocks_login = false
  timeout            = 1800
  script = join("\n", [
    local.user_script_header,
    local.download_script,
    local.go_toolchain_script,
    templatefile("${path.module}/scripts/rc-install.sh.tftpl", {
      rc_pade_bind_commit = local.rc_pade_bind_commit
    }),
  ])
}

module "rc_pade_bindings" {
  count  = local.rc_enabled ? data.coder_workspace.me.start_count : 0
  source = "git::https://github.com/After-Certainty/pade-coder.git//modules/rc-pade-bindings?ref=c40ba8c49c987f7b2ea9c1e42eb40fd6c36630a5"

  agent_id = coder_agent.main.id

  verified_profile_path = "~/.config/pade/rc-downstream/verified-profile.yaml"
  policy_path           = "~/.config/pade/rc-downstream/policy.yaml"
  allow_capabilities    = local.rc_allow_capabilities

  broker_binding = module.pade[count.index].broker_binding
  bindings_path  = module.pade[count.index].bindings_path
  pade_scripts   = module.pade[count.index].scripts

  prerequisite_scripts = [
    "after-certainty-rc-trusted-bindings",
    "after-certainty-rc-pade-install",
  ]

  rc_pade_command = "~/.local/bin/rc-pade"
  session_out     = "~/.config/pade/rc-downstream/development-session.yaml"
}
