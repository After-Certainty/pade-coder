# Shared by development and RC startup scripts.
# shellcheck shell=bash

download_file() (
  set -euo pipefail
  local url="$1" destination="$2" limit_mib="$3"
  # The file-size limit also applies to responses without a Content-Length.
  ulimit -f "$((limit_mib * 1024))"
  curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location \
    --retry 2 --connect-timeout 10 --max-time 300 --max-filesize "$((limit_mib * 1024 * 1024))" \
    -o "$destination" "$url"
)

install_release() (
  set -euo pipefail
  local destination="$1" executable="$2" url="$3" sha256="$4" format="$5" limit_mib="$6"
  local stage="$destination.partial"
  if [[ ! "$sha256" =~ ^[a-f0-9]{64}$ ]]; then
    printf 'install_release: sha256 must be 64 lowercase hex characters, got %s\n' "$sha256" >&2
    return 1
  fi
  mkdir -p "$(dirname "$destination")"
  # Fixed FD keeps this portable across Bash 3.2 (local macOS) and Bash 5 (Debian).
  exec 9> "$destination.lock"
  flock 9
  # Recover scratch space after an interrupted boot, even if the install exists.
  rm -rf "$stage"
  if [[ -x "$destination/$executable" && -f "$destination/.artifact-sha256" ]] \
    && [[ "$(cat "$destination/.artifact-sha256")" == "$sha256" ]]; then
    return
  fi

  mkdir -p "$stage/payload"
  trap 'rm -rf "$stage"' EXIT
  download_file "$url" "$stage/artifact" "$limit_mib"
  # Explicit failure path: Bash 3.2 + EXIT traps can mask pipeline set -e status.
  if ! printf '%s  %s\n' "$sha256" "$stage/artifact" | sha256sum --check --status; then
    printf 'install_release: checksum mismatch for %s\n' "$url" >&2
    return 1
  fi
  if [[ "$format" == binary ]]; then
    install -m 0755 "$stage/artifact" "$stage/payload/$executable"
  else
    tar -xzf "$stage/artifact" --no-same-owner --strip-components="$format" -C "$stage/payload"
  fi
  test -x "$stage/payload/$executable"
  printf '%s\n' "$sha256" > "$stage/payload/.artifact-sha256"
  rm -rf "$destination"
  # Avoid GNU-only mv -T; destination was removed above.
  mv "$stage/payload" "$destination"
)
