terraform {
  required_version = ">= 1.0"

  required_providers {
    coder = {
      source  = "coder/coder"
      version = ">= 2.13"
    }
  }
}

variable "agent_id" {
  type        = string
  description = "The ID of the Coder agent for the workspace that will install the Runtime Conditions CLI."
}

variable "rc_version" {
  type        = string
  description = "rc-cli release version to install."
  default     = "v0.6.3"

  validation {
    condition     = can(regex("^v?[0-9]+\\.[0-9]+\\.[0-9]+$", var.rc_version))
    error_message = "rc_version must be a semantic version such as v0.6.3 or 0.6.3."
  }
}

locals {
  rc_version     = startswith(var.rc_version, "v") ? var.rc_version : "v${var.rc_version}"
  rc_version_raw = trimprefix(local.rc_version, "v")

  install_script = templatefile("${path.module}/scripts/install.sh.tftpl", {
    RC_VERSION     = local.rc_version
    RC_VERSION_RAW = local.rc_version_raw
  })
}

module "coder_utils" {
  source  = "registry.coder.com/coder/coder-utils/coder"
  version = "0.0.2"

  agent_id            = var.agent_id
  module_directory    = "$HOME/.coder-modules/after-certainty/rc-cli"
  display_name_prefix = "RC CLI"
  install_script      = local.install_script
}

output "rc_version" {
  description = "rc-cli version installed by the module."
  value       = local.rc_version
}

output "executable_path" {
  description = "Workspace-local path to the installed rc executable."
  value       = "~/.local/bin/rc"
}

output "scripts" {
  description = "Ordered list of coder exp sync names produced by this module, in run order."
  value       = module.coder_utils.scripts
}
