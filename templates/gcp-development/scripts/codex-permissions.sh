# Idempotent Codex 0.174.0 workspace-user permission provisioning.
# Function-only fragment for the concatenated Coder development startup script.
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
PERMISSION_KEYS = {
    "sandbox_mode",
    "default_permissions",
    "permissions",
    "sandbox_workspace_write",
}
home = Path(sys.argv[1]).expanduser()
codex_home = Path(os.environ.get("CODEX_HOME", str(home / ".codex"))).expanduser()
config_path = codex_home / "config.toml"
src_root = str(home / "src")
auth_path = codex_home / "auth.json"


def fail(message: str) -> None:
    print(f"codex permissions: {message}", file=sys.stderr)
    raise SystemExit(1)


def skip(message: str) -> None:
    print(f"codex permissions: skip: {message}", file=sys.stderr)
    raise SystemExit(0)


def load_toml(path: Path) -> dict:
    if not path.is_file():
        return {}
    try:
        data = tomllib.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, tomllib.TOMLDecodeError):
        skip("existing TOML is invalid or unreadable; left unchanged")
    if not isinstance(data, dict):
        skip("existing TOML is not a table; left unchanged")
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


def requirements_block_profile(requirements: dict) -> str | None:
    modes = allowed_sandbox_modes(requirements)
    if modes is not None and "workspace-write" not in modes:
        return "requirements do not allow workspace-write"
    allowlist = allowed_profiles(requirements)
    if allowlist is not None and PROFILE not in allowlist:
        return "requirements deny the template permission profile"
    permissions = requirements.get("permissions")
    if not isinstance(permissions, dict) or PROFILE not in permissions:
        return None
    profile = permissions[PROFILE]
    if not isinstance(profile, dict):
        return "requirements template profile is uncertain"
    extends = profile.get("extends")
    if extends not in {None, ":workspace"}:
        return "requirements template profile inherits a different profile"
    roots = profile.get("workspace_roots")
    if isinstance(roots, dict) and roots.get(src_root) is False:
        return "requirements disable the src workspace root"
    extra = set(profile) - {"description", "extends", "workspace_roots", "network"}
    if extra or (roots is not None and not isinstance(roots, dict)):
        return "requirements template profile is uncertain"
    return None


def network_allowed(managed: dict, requirements: dict) -> bool:
    for source in (requirements, managed):
        workspace = source.get("sandbox_workspace_write")
        if isinstance(workspace, dict) and workspace.get("network_access") is False:
            return False
        permissions = source.get("permissions")
        if isinstance(permissions, dict):
            profile = permissions.get(PROFILE)
            if isinstance(profile, dict):
                network = profile.get("network")
                if isinstance(network, dict) and network.get("enabled") is False:
                    return False
    return True


def has_permission_config(config: dict) -> bool:
    return any(key in config for key in PERMISSION_KEYS)


def recognized_template_profile(config: dict, network: bool) -> bool:
    if config.get("default_permissions") != PROFILE:
        return False
    if "sandbox_mode" in config or "sandbox_workspace_write" in config:
        return False
    permissions = config.get("permissions")
    if not isinstance(permissions, dict):
        return False
    profile = permissions.get(PROFILE)
    if not isinstance(profile, dict) or profile.get("extends") != ":workspace":
        return False
    roots = profile.get("workspace_roots")
    if not isinstance(roots, dict) or roots.get(src_root) is not True:
        return False
    net = profile.get("network")
    if not isinstance(net, dict) or net.get("enabled") is not network:
        return False
    return True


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
                skip("config.toml is not a regular file; left unchanged")
            current = path.read_text(encoding="utf-8")
            if original is None or current != original:
                skip("config.toml changed during provisioning; left unchanged")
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


def fresh_config(config: dict, managed: dict, network: bool) -> dict:
    updated = copy.deepcopy(config)
    if "approval_policy" not in updated and "approval_policy" not in managed:
        updated["approval_policy"] = "on-request"
    updated["default_permissions"] = PROFILE
    permissions = updated.setdefault("permissions", {})
    permissions[PROFILE] = {
        "extends": ":workspace",
        "workspace_roots": {src_root: True},
        "network": {"enabled": network},
    }
    return updated


if auth_path.exists() and (auth_path.is_symlink() or not auth_path.is_file()):
    skip("auth.json is not a regular file; left unchanged")

if config_path.exists() or config_path.is_symlink():
    if config_path.is_symlink() or not config_path.is_file():
        skip("config.toml is not a regular file; left unchanged")

managed = {}
for path in (Path("/etc/codex/managed_config.toml"), codex_home / "managed_config.toml"):
    if path.is_symlink():
        skip("managed config is not a regular file; left unchanged")
    managed = deep_merge(managed, load_toml(path))

requirements = {}
for path in (Path("/etc/codex/requirements.toml"), codex_home / "requirements.toml"):
    if path.is_symlink():
        skip("requirements are not a regular file; left unchanged")
    requirements = deep_merge(requirements, load_toml(path))

original = config_path.read_text(encoding="utf-8") if config_path.is_file() else None
existing = load_toml(config_path) if config_path.is_file() else {}
existing_mode = config_path.stat().st_mode if config_path.is_file() else None
network = network_allowed(managed, requirements)
blocked = requirements_block_profile(requirements)

if has_permission_config(managed):
    skip("managed permission configuration left unchanged")
if blocked:
    skip(f"{blocked}; left unchanged")

if has_permission_config(existing):
    if recognized_template_profile(existing, network):
        updated = existing
    else:
        skip("existing Codex permission configuration left unchanged")
else:
    updated = fresh_config(existing, managed, network)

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
