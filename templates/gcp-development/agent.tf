resource "coder_agent" "main" {
  auth = "google-instance-identity"
  arch = "amd64"
  os   = "linux"

  metadata {
    key          = "cpu"
    display_name = "CPU Usage"
    interval     = 10
    timeout      = 5
    script       = "coder stat cpu"
  }

  metadata {
    key          = "memory"
    display_name = "Memory Usage"
    interval     = 10
    timeout      = 5
    script       = "coder stat mem --prefix Gi"
  }

  metadata {
    key          = "disk"
    display_name = "Workspace Disk Usage"
    interval     = 60
    timeout      = 10
    script       = "coder stat disk --path \"$HOME\" --prefix Gi"
  }
}
