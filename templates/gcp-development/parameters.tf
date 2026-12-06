data "coder_parameter" "machine_type" {
  name         = "machine_type"
  display_name = "GCE machine type"
  description  = "An x86-64 machine type available in the selected zone."
  type         = "string"
  default      = "e2-medium"
  mutable      = true

  validation {
    regex = "^[a-z][a-z0-9-]*$"
    error = "Enter a GCE machine type such as e2-medium."
  }
}

data "coder_parameter" "boot_disk_size" {
  name         = "boot_disk_size"
  display_name = "Boot disk size (GiB)"
  description  = "Persistent Debian boot disk. The disk can grow after creation."
  type         = "number"
  default      = "30"
  mutable      = true

  validation {
    min       = 10
    max       = 65536
    monotonic = "increasing"
  }
}

data "coder_parameter" "auto_stop_hours" {
  name         = "auto_stop_hours"
  display_name = "Auto-stop (hours)"
  description  = "Schedule a GCE shutdown after this many hours. 0 disables. The persistent boot disk is kept; start the workspace again to resume."
  type         = "number"
  default      = "8"
  mutable      = true

  validation {
    min = 0
    max = 168
  }
}

data "coder_parameter" "enable_docker" {
  name         = "enable_docker"
  display_name = "Docker and Compose"
  description  = "Install Docker Engine and Compose on the workspace VM."
  type         = "bool"
  default      = "false"
  mutable      = false
}

data "coder_parameter" "browser_ide" {
  name         = "browser_ide"
  display_name = "Browser IDE"
  description  = "Optional browser IDE. Choosing VS Code Web accepts the VS Code Server license (https://code.visualstudio.com/license/server)."
  type         = "string"
  default      = "none"
  mutable      = true

  option {
    name  = "None"
    value = "none"
  }

  option {
    name  = "code-server"
    value = "code-server"
  }

  option {
    name  = "VS Code Web"
    value = "vscode-web"
  }
}
