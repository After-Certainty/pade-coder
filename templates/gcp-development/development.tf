locals {
  user_script_header = "#!/bin/bash\nset -euo pipefail"
  download_script    = file("${path.module}/scripts/releases.sh")
  go_toolchain_script = templatefile("${path.module}/scripts/go-toolchain.sh.tftpl", {
    go_version = local.rc_go_version
    go_sha256  = local.rc_go_sha256
  })
}

resource "coder_script" "development" {
  count              = data.coder_workspace.me.start_count
  agent_id           = coder_agent.main.id
  display_name       = "Install development tools"
  run_on_start       = true
  start_blocks_login = false
  timeout            = 1800
  script = join("\n", [
    local.user_script_header,
    local.download_script,
    local.go_toolchain_script,
    file("${path.module}/scripts/development.sh"),
  ])
}

resource "coder_script" "auto_stop" {
  count              = data.coder_workspace.me.start_count
  agent_id           = coder_agent.main.id
  display_name       = "Schedule automatic shutdown"
  run_on_start       = true
  start_blocks_login = false
  timeout            = 60
  script = join("\n", [
    local.user_script_header,
    templatefile("${path.module}/scripts/auto-stop.sh.tftpl", {
      auto_stop_hours = data.coder_parameter.auto_stop_hours.value
    }),
  ])
}

module "code_server" {
  count           = data.coder_parameter.browser_ide.value == "code-server" ? data.coder_workspace.me.start_count : 0
  source          = "registry.coder.com/coder/code-server/coder"
  version         = "1.6.0"
  agent_id        = coder_agent.main.id
  install_version = "4.123.0"
  install_prefix  = "$HOME/.local/share/coder-development/code-server"
  use_cached      = true
}

module "vscode_web" {
  count          = data.coder_parameter.browser_ide.value == "vscode-web" ? data.coder_workspace.me.start_count : 0
  source         = "registry.coder.com/coder/vscode-web/coder"
  version        = "2.0.0"
  agent_id       = coder_agent.main.id
  commit_id      = "fd90a6deb021003d28f232fd2199a70348aa3d28"
  install_prefix = "$HOME/.local/share/coder-development/vscode-web"
  use_cached     = true
  accept_license = true
}
