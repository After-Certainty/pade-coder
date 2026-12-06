terraform {
  required_version = ">= 1.9"

  required_providers {
    coder = {
      source  = "coder/coder"
      version = "2.20.0"
    }
    google = {
      source  = "hashicorp/google"
      version = "8.12.0"
    }
  }
}

provider "coder" {}

variable "project_id" {
  description = "GCP project for the workspace."
  type        = string
}

variable "workspace_service_account" {
  description = "GCE service account email attached to the workspace VM for PADE workload identity."
  type        = string

  validation {
    condition     = can(regex("^.+@.+\\.iam\\.gserviceaccount\\.com$", var.workspace_service_account))
    error_message = "workspace_service_account must be a GCP service account email ending in .iam.gserviceaccount.com."
  }
}

variable "pade_broker_endpoint" {
  description = "HTTPS endpoint of the PADE broker that authorizes this workspace's GCE service account."
  type        = string

  validation {
    condition     = can(regex("^https://", var.pade_broker_endpoint))
    error_message = "pade_broker_endpoint must be an HTTPS URL."
  }
}

variable "pade_broker_capabilities" {
  description = "Static PADE capability names written when trusted RC bindings are disabled. Ignored when enable_trusted_rc_bindings is true."
  type        = set(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for capability in var.pade_broker_capabilities : trimspace(capability) != ""])
    error_message = "pade_broker_capabilities must contain only non-empty capability names."
  }
}

variable "enable_trusted_rc_bindings" {
  description = "When true, run the optional trusted RC signed-handoff verify → rc-pade sync gate → bind path. RC CLIs (rc, rc-pade) are always installed for general development; this flag only enables the Experiment 015 handoff/bind scripts."
  type        = bool
  default     = false
}

variable "enable_public_ip" {
  description = "Attach an ephemeral public IP to the GCE instance. Leave false when Coder SSH / config-ssh / cmux via the agent tunnel is enough."
  type        = bool
  default     = false
}

# See https://registry.coder.com/modules/coder/gcp-region
module "gcp_region" {
  source = "registry.coder.com/coder/gcp-region/coder"

  version = "1.0.18"

  regions = ["us", "europe"]
  default = "us-central1-a"
}

provider "google" {
  zone    = module.gcp_region.value
  project = var.project_id
}

data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

resource "google_compute_disk" "root" {
  name  = "coder-${data.coder_workspace.me.id}-root"
  type  = "pd-ssd"
  zone  = module.gcp_region.value
  image = "debian-cloud/debian-12"
  size  = tonumber(data.coder_parameter.boot_disk_size.value)
  lifecycle {
    ignore_changes = [name, image]
  }
}

resource "google_compute_instance" "dev" {
  zone                      = module.gcp_region.value
  count                     = data.coder_workspace.me.start_count
  name                      = "coder-${lower(data.coder_workspace_owner.me.name)}-${lower(data.coder_workspace.me.name)}-root"
  machine_type              = data.coder_parameter.machine_type.value
  allow_stopping_for_update = true
  network_interface {
    network = "default"
    dynamic "access_config" {
      for_each = var.enable_public_ip ? [1] : []
      content {
        // Ephemeral public IP when explicitly enabled.
      }
    }
  }
  boot_disk {
    auto_delete = false
    source      = google_compute_disk.root.name
  }
  service_account {
    email  = var.workspace_service_account
    scopes = ["cloud-platform"]
  }
  metadata_startup_script = join("\n", [
    "#!/bin/bash\nset -euo pipefail",
    file("${path.module}/scripts/operations.sh"),
    file("${path.module}/scripts/system-tools.sh"),
    templatefile("${path.module}/scripts/gce-startup.sh.tftpl", {
      linux_user_b64  = base64encode(local.linux_user)
      agent_init_b64  = base64encode(coder_agent.main.init_script)
      enable_docker   = data.coder_parameter.enable_docker.value
      mise_config_b64 = filebase64("${path.module}/scripts/mise.toml")
      mise_lock_b64   = filebase64("${path.module}/scripts/mise.lock")
    }),
  ])
}

locals {
  # Ensure Coder username is a valid Linux username
  linux_user = lower(substr(data.coder_workspace_owner.me.name, 0, 32))
}

resource "coder_metadata" "workspace_info" {
  count       = data.coder_workspace.me.start_count
  resource_id = google_compute_instance.dev[count.index].id

  item {
    key   = "type"
    value = google_compute_instance.dev[count.index].machine_type
  }
}

resource "coder_metadata" "home_info" {
  resource_id = google_compute_disk.root.id

  item {
    key   = "size"
    value = "${google_compute_disk.root.size} GiB"
  }
}
