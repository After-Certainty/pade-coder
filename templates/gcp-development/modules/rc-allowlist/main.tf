terraform {
  required_version = ">= 1.9"
}

variable "enabled" {
  type        = bool
  description = "When true, csv must contain one or more valid capability names. When false, csv is accepted without enforcing content."
}

variable "csv" {
  type        = string
  description = "Comma-separated PADE capability allowlist from the operator-owned allow-capabilities.txt source."

  validation {
    condition = (
      !var.enabled || (
        trimspace(var.csv) != "" &&
        alltrue([
          for capability in split(",", trimspace(var.csv)) :
          trimspace(capability) != "" && can(regex("^[A-Za-z0-9._-]+$", trimspace(capability)))
        ])
      )
    )
    error_message = "When trusted RC bindings are enabled, the allowlist must be a comma-separated list of non-empty capability names (letters, digits, '.', '_', '-') with no empty segments."
  }
}

locals {
  allow_capabilities = toset([
    for capability in split(",", trimspace(var.csv)) : trimspace(capability)
    if trimspace(capability) != ""
  ])
}

output "allow_capabilities" {
  description = "Parsed capability allowlist for modules/rc-pade-bindings."
  value       = local.allow_capabilities
}
