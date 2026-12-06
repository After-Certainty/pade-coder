locals {
  rc_enabled        = var.enable_trusted_rc_bindings
  pade_capabilities = local.rc_enabled ? toset([]) : var.pade_broker_capabilities

  # Shared checksummed Go toolchain for development tooling and optional RC verifier builds.
  # Go 1.27.4 matches rc-demos validated-profile-handoff @ 8d1231b (go 1.27.0).
  rc_go_version = "1.27.4"
  rc_go_sha256  = "7226736c2339719cda28fbf3a54d71aa63bcefe376e98cef00034268dab24840"

  # filebase64 for all embeds: evidence.sig and trusted.pub are raw binary.
  # Loaded as an example operator bundle; scripts run only when RC is enabled.
  # Exact Exp016 producer-bundle + operator-inputs bytes (published vocabulary).
  rc_input_handoff_profile_b64   = filebase64("${path.module}/rc-inputs/handoff/profile.yaml")
  rc_input_handoff_evidence_b64  = filebase64("${path.module}/rc-inputs/handoff/evidence.json")
  rc_input_handoff_signature_b64 = filebase64("${path.module}/rc-inputs/handoff/evidence.sig")
  rc_input_ext_sc_b64            = filebase64("${path.module}/rc-inputs/handoff/extensions/4171f8120792887d3088e30a7bcfb6bad58f887056cedd56416937e0c3842d1d.yaml")
  rc_input_trusted_pub_b64       = filebase64("${path.module}/rc-inputs/trusted.pub")
  rc_input_policy_b64            = filebase64("${path.module}/rc-inputs/policy.yaml")
  rc_input_allow_b64             = filebase64("${path.module}/rc-inputs/allow-capabilities.txt")
  rc_input_source_b64            = filebase64("${path.module}/rc-inputs/SOURCE.txt")
  rc_input_verify_main_b64       = filebase64("${path.module}/rc-inputs/verify-handoff/main.go")

  # Commit-pinned experimental orchestration: no released handoff-verifier binary.
  rc_demos_commit = "8d1231b73a471e2d2b5fa272719aac235bef95f6"
  # Always-on checksum-pinned release installed by coder_script.rc_pade_install.
  rc_pade_version = "v0.1.0"
  rc_pade_sha256  = "ffe7d8ab8a7725855b13be656def5f013ff6c8ed93cc739ece98cfde9185598b"
}

# Single operator-owned allowlist source: rc-inputs/allow-capabilities.txt.
# Variable validation fails plan/apply when RC is enabled and the CSV is empty,
# contains empty segments, or includes invalid capability characters.
module "rc_allowlist" {
  source  = "./modules/rc-allowlist"
  enabled = local.rc_enabled
  csv     = file("${path.module}/rc-inputs/allow-capabilities.txt")
}

module "pade" {
  count   = data.coder_workspace.me.start_count
  source  = "registry.coder.com/after-certainty/pade/coder"
  version = "1.0.0"

  agent_id = coder_agent.main.id
  # v0.4.2: security-only Go 1.26.11 bump preferred over Exp016's live-proven v0.4.1.
  # Registry module default remains v0.4.1 until a later Registry republish.
  # Live GCE/broker re-proof with v0.4.2 is an Experiment 003 acceptance gate.
  pade_version        = "v0.4.2"
  broker_endpoint     = var.pade_broker_endpoint
  broker_identity     = "gce"
  broker_capabilities = local.pade_capabilities
}

# Optional trusted downstream path: verify signed handoff, then bind through
# modules/rc-pade-bindings. Disabled by default so general-purpose development
# does not require the Experiment 016 handoff. rc-pade itself is always installed.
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
      rc_input_allow_b64             = local.rc_input_allow_b64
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
  count              = data.coder_workspace.me.start_count
  agent_id           = coder_agent.main.id
  display_name       = "Install pinned rc-pade"
  run_on_start       = true
  start_blocks_login = false
  timeout            = 600
  script = join("\n", [
    local.user_script_header,
    local.download_script,
    templatefile("${path.module}/scripts/rc-install.sh.tftpl", {
      rc_pade_version = local.rc_pade_version
      rc_pade_sha256  = local.rc_pade_sha256
    }),
  ])
}

module "rc_pade_bindings" {
  count  = local.rc_enabled ? data.coder_workspace.me.start_count : 0
  source = "git::https://github.com/After-Certainty/pade-coder.git//modules/rc-pade-bindings?ref=c40ba8c49c987f7b2ea9c1e42eb40fd6c36630a5"

  agent_id = coder_agent.main.id

  verified_profile_path = "~/.config/pade/rc-downstream/verified-profile.yaml"
  policy_path           = "~/.config/pade/rc-downstream/policy.yaml"
  allow_capabilities    = module.rc_allowlist.allow_capabilities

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
