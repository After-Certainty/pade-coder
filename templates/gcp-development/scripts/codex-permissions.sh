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
  "$python_bin" - "$HOME" << 'PY'
import copy
import json
import os
import stat
import sys
import tempfile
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


def conflict(message: str) -> None:
    print(f"codex permissions: conflict: {message}", file=sys.stderr)
    raise SystemExit(1)


def load_toml(path: Path) -> dict:
    if not path.is_file():
        return {}
    try:
        data = tomllib.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, tomllib.TOMLDecodeError):
        fail("refusing to rewrite invalid or unreadable TOML")
    if not isinstance(data, dict):
        fail("TOML document must contain a table")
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
    fail("unsupported TOML value type")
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
    text = "\n".join(dump_table(data)).strip() + "\n"
    parsed = tomllib.loads(text)
    if parsed != data:
        fail("serialized config did not round-trip")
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
            profile = permissions.get(PROFILE)
            if isinstance(profile, dict):
                network = profile.get("network")
                if isinstance(network, dict) and network.get("enabled") is False:
                    return True
    return False


def legacy_restrictions(config: dict) -> bool:
    legacy = config.get("sandbox_workspace_write")
    if not isinstance(legacy, dict):
        return False
    return legacy.get("exclude_tmpdir_env_var") is True or legacy.get("exclude_slash_tmp") is True


def desired_mode(existing_mode: int | None) -> int:
    if existing_mode is None:
        return 0o600
    mode = stat.S_IMODE(existing_mode)
    if mode & ~0o600:
        return 0o600
    return mode


def atomic_write(path: Path, text: str, original: str | None, mode: int) -> None:
    fd = None
    tmp_name = None
    try:
        fd, tmp_name = tempfile.mkstemp(prefix=".config.toml.", suffix=".tmp", dir=path.parent)
        os.fchmod(fd, mode)
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            fd = None
            handle.write(text)
            handle.flush()
            os.fsync(handle.fileno())
        rendered = Path(tmp_name).read_text(encoding="utf-8")
        tomllib.loads(rendered)
        if path.exists() or path.is_symlink():
            if path.is_symlink() or not path.is_file():
                fail("config.toml must be a regular file")
            current = path.read_text(encoding="utf-8")
            if original is None or current != original:
                fail("config.toml changed during provisioning")
        os.replace(tmp_name, path)
        tmp_name = None
        os.chmod(path, mode)
        dir_fd = os.open(path.parent, os.O_RDONLY)
        try:
            os.fsync(dir_fd)
        finally:
            os.close(dir_fd)
    finally:
        if fd is not None:
            os.close(fd)
        if tmp_name is not None:
            try:
                os.unlink(tmp_name)
            except FileNotFoundError:
                pass


def ensure_template_profile(config: dict, network: bool) -> None:
    permissions = config.setdefault("permissions", {})
    if not isinstance(permissions, dict):
        fail("permissions must be a table")
    profile = permissions.setdefault(PROFILE, {})
    if not isinstance(profile, dict):
        fail("template permission profile must be a table")
    if "extends" not in profile:
        profile["extends"] = ":workspace"
    roots = profile.setdefault("workspace_roots", {})
    if not isinstance(roots, dict):
        fail("template workspace_roots must be a table")
    if src_root in roots and roots[src_root] is False:
        conflict("template profile explicitly disables the src workspace root")
    if src_root not in roots:
        roots[src_root] = True
    net = profile.setdefault("network", {})
    if not isinstance(net, dict):
        fail("template network table must be a table")
    if network:
        if "enabled" not in net:
            net["enabled"] = True
    elif net.get("enabled") is True:
        conflict("managed restrictions deny network access")
    elif "enabled" not in net:
        net["enabled"] = False


def apply(config: dict, managed: dict, requirements: dict) -> dict:
    updated = copy.deepcopy(config)
    allowlist = allowed_profiles(requirements)
    modes = allowed_sandbox_modes(requirements)
    managed_default = managed.get("default_permissions")
    managed_mode = managed.get("sandbox_mode")
    user_mode = updated.get("sandbox_mode")
    user_default = updated.get("default_permissions")

    if managed_mode == "read-only" or managed_default == ":read-only":
        conflict("managed configuration is read-only")
    if user_mode in {"read-only", "danger-full-access"}:
        return updated
    if user_default and user_default != PROFILE:
        conflict("existing permission profile left unchanged")
    if managed_default and managed_default != PROFILE and not user_default:
        conflict("managed permission profile left unchanged")
    if legacy_restrictions(updated) or legacy_restrictions(managed):
        conflict("legacy sandbox exclusions cannot be migrated safely")
    if isinstance(updated.get("permissions"), dict) and user_default != PROFILE:
        if updated["permissions"] and user_default != PROFILE:
            conflict("existing permission profiles left unchanged")

    if "approval_policy" not in updated and "approval_policy" not in managed:
        updated["approval_policy"] = "on-request"

    network = not network_forbidden(managed, requirements)
    legacy = updated.get("sandbox_workspace_write")
    extra_roots = []
    if isinstance(legacy, dict):
        if legacy.get("network_access") is False:
            network = False
        extra_roots = [root for root in (legacy.get("writable_roots") or []) if isinstance(root, str)]

    if allowlist is not None and PROFILE not in allowlist:
        conflict("managed restrictions deny the template permission profile")
    if modes is not None and user_default is None and user_mode in {None, "workspace-write"}:
        if "workspace-write" not in modes and allowlist is None:
            conflict("managed restrictions deny workspace-write")

    updated["default_permissions"] = PROFILE
    ensure_template_profile(updated, network)
    for root in extra_roots:
        roots = updated["permissions"][PROFILE].setdefault("workspace_roots", {})
        if root not in roots:
            roots[root] = True
        elif roots[root] is False:
            conflict("legacy writable root is explicitly disabled")
    if updated.get("sandbox_mode") in {None, "workspace-write"}:
        updated.pop("sandbox_mode", None)
        updated.pop("sandbox_workspace_write", None)
    return updated


if auth_path.exists() and (auth_path.is_symlink() or not auth_path.is_file()):
    fail("auth.json exists but is not a regular file")

if config_path.exists() or config_path.is_symlink():
    if config_path.is_symlink() or not config_path.is_file():
        fail("config.toml must be a regular file")

managed = {}
for path in (Path("/etc/codex/managed_config.toml"), codex_home / "managed_config.toml"):
    if path.is_symlink():
        fail("managed config must be a regular file")
    managed = deep_merge(managed, load_toml(path))

requirements = {}
for path in (Path("/etc/codex/requirements.toml"), codex_home / "requirements.toml"):
    if path.is_symlink():
        fail("requirements must be a regular file")
    requirements = deep_merge(requirements, load_toml(path))

original = config_path.read_text(encoding="utf-8") if config_path.is_file() else None
existing = load_toml(config_path) if config_path.is_file() else {}
existing_mode = config_path.stat().st_mode if config_path.is_file() else None
updated = apply(existing, managed, requirements)
mode = desired_mode(existing_mode)

codex_home.mkdir(mode=0o700, parents=True, exist_ok=True)
if updated == existing and config_path.is_file():
    if desired_mode(existing_mode) != stat.S_IMODE(existing_mode):
        os.chmod(config_path, mode)
        print("codex permissions: mode tightened")
    else:
        print("codex permissions: unchanged")
else:
    rendered = dump_toml(updated)
    atomic_write(config_path, rendered, original, mode)
    print("codex permissions: updated")
PY
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
  provision_codex_permissions
fi
