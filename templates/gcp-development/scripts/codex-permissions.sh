# Idempotent Codex 0.174.0 workspace-user permission provisioning.
# Concatenated into the Coder development startup script. Safe to source or run.
# Does not read or write auth.json, and does not relax managed restrictions.
# shellcheck shell=bash

provision_codex_permissions() {
  local python_bin=/usr/bin/python3
  if [[ ! -x "$python_bin" ]]; then
    echo "codex permissions: /usr/bin/python3 is required" >&2
    return 1
  fi
  "$python_bin" - "$HOME" <<'PY'
import copy
import json
import os
import sys
import tomllib
from pathlib import Path

PROFILE = "gce-workspace"
home = Path(sys.argv[1]).expanduser()
codex_home = Path(os.environ.get("CODEX_HOME", str(home / ".codex"))).expanduser()
config_path = codex_home / "config.toml"
src_root = str(home / "src")
auth_path = codex_home / "auth.json"


def fail(message: str) -> None:
    print(f"codex permissions: {message}", file=sys.stderr)
    raise SystemExit(1)


def load_toml(path: Path) -> dict:
    if not path.is_file():
        return {}
    try:
        data = tomllib.loads(path.read_text(encoding="utf-8"))
    except tomllib.TOMLDecodeError as exc:
        fail(f"refusing to rewrite invalid TOML in {path}: {exc}")
    if not isinstance(data, dict):
        fail(f"{path} must contain a TOML table")
    return data


def deep_merge(base: dict, overlay: dict) -> dict:
    merged = copy.deepcopy(base)
    for key, value in overlay.items():
        if isinstance(value, dict) and isinstance(merged.get(key), dict):
            merged[key] = deep_merge(merged[key], value)
        else:
            merged[key] = copy.deepcopy(value)
    return merged


def fmt_key(key: str) -> str:
    if key and all(ch.isalnum() or ch in "_-" for ch in key):
        return key
    return json.dumps(key)


def dump_value(value) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, int) and not isinstance(value, bool):
        return str(value)
    if isinstance(value, float):
        return repr(value)
    if isinstance(value, str):
        return json.dumps(value)
    if isinstance(value, list):
        return "[" + ", ".join(dump_value(item) for item in value) + "]"
    fail(f"unsupported TOML value type: {type(value).__name__}")
    return ""


def dump_table(data: dict, prefix: str | None = None) -> list[str]:
    scalars = []
    tables = []
    for key, value in data.items():
        if isinstance(value, dict):
            tables.append((key, value))
        else:
            scalars.append((key, value))
    lines: list[str] = []
    if prefix is not None:
        lines.append(f"[{prefix}]")
    for key, value in scalars:
        lines.append(f"{fmt_key(key)} = {dump_value(value)}")
    for key, value in tables:
        child = fmt_key(key) if prefix is None else f"{prefix}.{fmt_key(key)}"
        if lines and lines[-1] != "":
            lines.append("")
        lines.extend(dump_table(value, child))
    return lines


def dump_toml(data: dict) -> str:
    lines = dump_table(data)
    text = "\n".join(lines).strip() + "\n"
    # Round-trip so a later idempotent run compares equal parsed documents.
    tomllib.loads(text)
    return text


def allowed_profiles(requirements: dict):
    table = requirements.get("allowed_permission_profiles")
    if not isinstance(table, dict):
        return None
    return {name for name, allowed in table.items() if allowed is True}


def allowed_sandbox_modes(requirements: dict):
    modes = requirements.get("allowed_sandbox_modes")
    if isinstance(modes, list):
        return {str(mode) for mode in modes}
    return None


def network_forbidden(managed: dict, requirements: dict) -> bool:
    for source in (requirements, managed):
        workspace = source.get("sandbox_workspace_write")
        if isinstance(workspace, dict) and workspace.get("network_access") is False:
            return True
        permissions = source.get("permissions")
        if isinstance(permissions, dict):
            for profile in permissions.values():
                if not isinstance(profile, dict):
                    continue
                network = profile.get("network")
                if isinstance(network, dict) and network.get("enabled") is False:
                    return True
    return False


def ensure_profile(config: dict, name: str, network: bool) -> None:
    permissions = config.setdefault("permissions", {})
    if not isinstance(permissions, dict):
        fail("permissions must be a table")
    profile = permissions.setdefault(name, {})
    if not isinstance(profile, dict):
        fail(f"permissions.{name} must be a table")
    if name == PROFILE and "extends" not in profile:
        profile["extends"] = ":workspace"
    roots = profile.setdefault("workspace_roots", {})
    if not isinstance(roots, dict):
        fail(f"permissions.{name}.workspace_roots must be a table")
    roots[src_root] = True
    net = profile.setdefault("network", {})
    if not isinstance(net, dict):
        fail(f"permissions.{name}.network must be a table")
    if network:
        if "enabled" not in net:
            net["enabled"] = True
    elif net.get("enabled") is not False:
        # Keep an explicit denial from the user config or a managed restriction.
        net["enabled"] = False


def apply(config: dict, managed: dict, requirements: dict) -> dict:
    updated = copy.deepcopy(config)
    allowlist = allowed_profiles(requirements)
    modes = allowed_sandbox_modes(requirements)
    managed_default = managed.get("default_permissions")
    managed_mode = managed.get("sandbox_mode")
    user_mode = updated.get("sandbox_mode")
    user_default = updated.get("default_permissions")

    if "approval_policy" not in updated and "approval_policy" not in managed:
        updated["approval_policy"] = "on-request"

    # Preserve an explicit narrower or already-unrestricted user sandbox choice.
    if user_mode in {"read-only", "danger-full-access"} and allowlist is None:
        return updated
    if managed_mode in {"read-only", "danger-full-access"} and allowlist is None:
        return updated

    network = not network_forbidden(managed, requirements)
    legacy = updated.get("sandbox_workspace_write")
    if isinstance(legacy, dict):
        if legacy.get("network_access") is False:
            network = False
        extra_roots = legacy.get("writable_roots") or []
    else:
        extra_roots = []

    selected = user_default or managed_default
    if selected:
        if allowlist is not None and selected not in allowlist and selected not in {":workspace", ":read-only"}:
            fail(f"managed restrictions disallow the existing default permissions profile {selected}")
        if selected not in {":read-only", ":danger-full-access"}:
            if selected == PROFILE or selected in (updated.get("permissions") or {}):
                ensure_profile(updated, selected, network and selected != ":read-only")
            elif selected == ":workspace":
                ensure_profile(updated, ":workspace", network)
            for root in extra_roots:
                if isinstance(root, str) and selected not in {":read-only"}:
                    permissions = updated.setdefault("permissions", {})
                    profile = permissions.setdefault(selected if selected != ":workspace" else ":workspace", {})
                    roots = profile.setdefault("workspace_roots", {})
                    roots[root] = True
        if selected == PROFILE and updated.get("sandbox_mode") == "workspace-write":
            updated.pop("sandbox_mode", None)
            updated.pop("sandbox_workspace_write", None)
        return updated

    if allowlist is not None:
        if PROFILE in allowlist:
            chosen = PROFILE
        elif ":workspace" in allowlist:
            chosen = ":workspace"
        else:
            fail("managed allowed_permission_profiles deny a workspace Codex profile")
    else:
        if modes is not None and "workspace-write" not in modes:
            fail("managed allowed_sandbox_modes deny workspace-write")
        chosen = PROFILE

    updated["default_permissions"] = chosen
    ensure_profile(updated, chosen, network)
    for root in extra_roots:
        if isinstance(root, str):
            updated["permissions"][chosen].setdefault("workspace_roots", {})[root] = True
    # Codex 0.174.0 prefers sandbox_mode over default_permissions when both exist.
    # Drop the legacy keys after copying their workspace-write preferences.
    if updated.get("sandbox_mode") in {None, "workspace-write"}:
        updated.pop("sandbox_mode", None)
        updated.pop("sandbox_workspace_write", None)
    return updated


if auth_path.exists() and not auth_path.is_file():
    fail("auth.json exists but is not a regular file")

managed = {}
for path in (Path("/etc/codex/managed_config.toml"), codex_home / "managed_config.toml"):
    managed = deep_merge(managed, load_toml(path))

requirements = {}
for path in (Path("/etc/codex/requirements.toml"), codex_home / "requirements.toml"):
    requirements = deep_merge(requirements, load_toml(path))

existing_text = config_path.read_text(encoding="utf-8") if config_path.is_file() else ""
existing = load_toml(config_path) if config_path.is_file() else {}
updated = apply(existing, managed, requirements)

codex_home.mkdir(parents=True, exist_ok=True)
if updated == existing and config_path.is_file():
    print("codex permissions: unchanged")
else:
    rendered = dump_toml(updated)
    tmp_path = config_path.with_suffix(".toml.tmp")
    tmp_path.write_text(rendered, encoding="utf-8")
    tmp_path.replace(config_path)
    print("codex permissions: updated")

PY
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
  provision_codex_permissions
fi
