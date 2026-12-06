# Sourced by the GCE startup script.
# shellcheck shell=bash

install_packages() (
  set -euo pipefail
  local package
  local -a missing=()
  for package in "$@"; do
    if [[ "$(dpkg-query -W -f='${db:Status-Status}' "$package" 2> /dev/null || true)" != installed ]]; then
      missing+=("$package")
    fi
  done
  if ((${#missing[@]})); then
    trap 'apt-get clean' EXIT
    export DEBIAN_FRONTEND=noninteractive
    dpkg --configure -a
    local -a apt_options=(-o DPkg::Lock::Timeout=120 -o Acquire::Retries=3 -o Acquire::https::Timeout=30 -o Acquire::http::Timeout=30)
    apt-get "${apt_options[@]}" -o APT::Update::Error-Mode=any update
    apt-get "${apt_options[@]}" install -y --no-install-recommends "${missing[@]}"
  fi
)

install_base_tools() {
  install_packages git gh curl ca-certificates jq ripgrep fd-find build-essential \
    python3 rsyslog logrotate unzip xz-utils pkg-config tmux
  # Debian prefixes fd-find's executable to avoid a package-name collision.
  ln -sfn /usr/bin/fdfind /usr/local/bin/fd
}

install_docker() {
  local workspace_user="$1"
  local keyring=/etc/apt/keyrings/docker.asc
  local key_sha256=1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570
  local key_tmp=/run/coder-development/docker.asc

  install -d -m 0755 /etc/apt/keyrings
  if ! printf '%s  %s\n' "$key_sha256" "$keyring" | sha256sum --check --status; then
    curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --connect-timeout 10 \
      --max-time 60 --max-filesize 1048576 -o "$key_tmp" https://download.docker.com/linux/debian/gpg
    printf '%s  %s\n' "$key_sha256" "$key_tmp" | sha256sum --check
    install -m 0644 "$key_tmp" "$keyring"
    rm -f "$key_tmp"
  fi

  write_system_file /etc/apt/sources.list.d/docker.sources << 'DOCKER'
Types: deb
URIs: https://download.docker.com/linux/debian
Suites: bookworm
Components: stable
Architectures: amd64
Signed-By: /etc/apt/keyrings/docker.asc
DOCKER

  install_packages docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  usermod -aG docker "$workspace_user"
  systemctl enable --now docker.service
}
