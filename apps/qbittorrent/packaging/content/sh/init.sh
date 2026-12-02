#!/bin/bash
set -e


OLD_DATA_DIR="/lzcapp/var/data"
MIGRATION_SCRIPT="/lzcapp/pkg/content/sh/migration_data.sh"
MIGRATION_MARKER="/lzcapp/var/config/.lazycat-data-migration-done"

if [[ -e "$OLD_DATA_DIR" ]]; then
  if [[ -f "$MIGRATION_MARKER" ]]; then
    echo "跳过旧数据迁移: 已存在迁移标记 $MIGRATION_MARKER"
  elif [[ -x "$MIGRATION_SCRIPT" ]]; then
    "$MIGRATION_SCRIPT"
  else
    echo "错误: 迁移脚本 $MIGRATION_SCRIPT 没有执行权限或不存在"
    exit 1
  fi
fi


CONFIG_DIR=/config/qBittorrent
CONFIG_FILE="$CONFIG_DIR/qBittorrent.conf"
TEMPLATE_CONFIG=/lzcapp/pkg/content/qbConfig/qBittorrent.conf
INIT_MARKER="$CONFIG_DIR/.lazycat-init-done"
CONFIG_VERSION_FILE="$CONFIG_DIR/.lazycat-config-version"
# LPK V2 把版本放在 package.yml；V1 旧包和已安装实例仍可能只有 manifest.yml。
PACKAGE_FILE=/lzcapp/pkg/package.yml
MANIFEST_FILE=/lzcapp/pkg/manifest.yml
CONFIG_TARGET_VERSION="$(awk -F': *' '$1 == "version" { print $2; exit }' "$PACKAGE_FILE" 2>/dev/null | tr -d "\"'" || true)"
if [ -z "$CONFIG_TARGET_VERSION" ]; then
  CONFIG_TARGET_VERSION="$(awk -F': *' '$1 == "version" { print $2; exit }' "$MANIFEST_FILE" 2>/dev/null | tr -d "\"'" || true)"
fi
CONFIG_TARGET_VERSION="${CONFIG_TARGET_VERSION:-5.4.1-2}"
RUNTIME_PORT_FILE="$CONFIG_DIR/.lazycat-torrenting-port"
LOG_DIR="/config/qBittorrent/logs"
DOWNLOAD_DIR="/config/Downloads"
TEMP_DOWNLOAD_DIR="$DOWNLOAD_DIR/incomplete"

mkdir -p "$CONFIG_DIR"
mkdir -p "$LOG_DIR"
mkdir -p "$TEMP_DOWNLOAD_DIR"
chown -R 1000:1000 "$CONFIG_DIR" "$DOWNLOAD_DIR"
chmod -R u+rwX,g+rwX "$CONFIG_DIR" "$DOWNLOAD_DIR"

if [ ! -f "$CONFIG_FILE" ]; then
  cp "$TEMPLATE_CONFIG" "$CONFIG_FILE"
fi

FIRST_INIT=0
if [ ! -f "$INIT_MARKER" ]; then
  FIRST_INIT=1
  echo "Running qBittorrent first-time initialization..."
fi

SELECTED_PORT="$(LAZYCAT_QBT_LOG_DIR="$LOG_DIR" LAZYCAT_QBT_DOWNLOAD_DIR="$DOWNLOAD_DIR" LAZYCAT_QBT_TEMP_DOWNLOAD_DIR="$TEMP_DOWNLOAD_DIR" LAZYCAT_QBT_CONFIG_TARGET_VERSION="$CONFIG_TARGET_VERSION" python3 - "$CONFIG_FILE" "$FIRST_INIT" "$CONFIG_VERSION_FILE" "$RUNTIME_PORT_FILE" <<'PY'
import base64
import errno
import hashlib
import os
import random
import re
import shutil
import socket
import subprocess
import sys
from pathlib import Path

config_file = Path(sys.argv[1])
first_init = sys.argv[2] == "1"
config_version_file = Path(sys.argv[3])
runtime_port_file = Path(sys.argv[4])
config_target_version = os.environ["LAZYCAT_QBT_CONFIG_TARGET_VERSION"]
min_port = 49152
max_port = 65535


def read_init_value(name_b64: str, name_plain: str) -> str:
    value_b64 = os.environ.get(name_b64, "")
    if value_b64:
        try:
            return base64.b64decode(value_b64).decode("utf-8")
        except Exception:
            return ""
    return os.environ.get(name_plain, "")


init_locale = read_init_value("LAZYCAT_INIT_LOCALE_B64", "LAZYCAT_INIT_LOCALE")
webui_password = read_init_value("LAZYCAT_INIT_WEBUI_PASSWORD_B64", "LAZYCAT_INIT_WEBUI_PASSWORD")

if init_locale and not re.fullmatch(r"[A-Za-z0-9_-]+", init_locale):
    init_locale = ""

lines = config_file.read_text(encoding="utf-8").splitlines()


def read_config_version() -> str:
    if not config_version_file.is_file():
        return ""

    return config_version_file.read_text(encoding="utf-8").strip()


def migration_index(version: str) -> int:
    migration_versions = [migration_version for migration_version, _ in CONFIG_MIGRATIONS]

    if version in migration_versions:
        return migration_versions.index(version) + 1

    # Previous builds briefly wrote numeric migration versions. Treat "3" as
    # equivalent to the current manifest-linked migration set.
    if version == "3":
        return len(CONFIG_MIGRATIONS)

    if version == "" or version.isdigit():
        return 0

    # Unknown non-numeric versions are likely from a newer package. Avoid
    # downgrading or reapplying old migrations over user-edited settings.
    return len(CONFIG_MIGRATIONS)


def should_preserve_unknown_version(version: str) -> bool:
    migration_versions = [migration_version for migration_version, _ in CONFIG_MIGRATIONS]
    return version not in migration_versions and version != "" and not version.isdigit()


config_version = read_config_version()


def set_key(section: str, key: str, value: str) -> None:
    header = f"[{section}]"
    prefix = f"{key}="
    replacement = f"{prefix}{value}"

    try:
        section_index = lines.index(header)
    except ValueError:
        if lines and lines[-1] != "":
            lines.append("")
        lines.append(header)
        lines.append(replacement)
        return

    section_end = len(lines)
    for index in range(section_index + 1, len(lines)):
        if lines[index].startswith("[") and lines[index].endswith("]"):
            section_end = index
            break

    found = False
    section_lines = []
    for line in lines[section_index + 1 : section_end]:
        if line.startswith(prefix):
            if not found:
                section_lines.append(replacement)
                found = True
            continue
        section_lines.append(line)

    if not found:
        section_lines.append(replacement)

    lines[:] = lines[: section_index + 1] + section_lines + lines[section_end:]


def port_is_available(port: int) -> bool:
    sockets = []
    bind_targets = (
        (socket.AF_INET, socket.SOCK_STREAM, ("0.0.0.0", port)),
        (socket.AF_INET6, socket.SOCK_STREAM, ("::", port)),
        (socket.AF_INET, socket.SOCK_DGRAM, ("0.0.0.0", port)),
        (socket.AF_INET6, socket.SOCK_DGRAM, ("::", port)),
    )

    try:
        for family, sock_type, address in bind_targets:
            try:
                sock = socket.socket(family, sock_type)
            except OSError as exc:
                if family == socket.AF_INET6 and exc.errno in (
                    errno.EAFNOSUPPORT,
                    errno.EPROTONOSUPPORT,
                    errno.ENODEV,
                ):
                    continue
                return False

            sockets.append(sock)
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            if family == socket.AF_INET6:
                try:
                    sock.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
                except OSError:
                    pass
            try:
                sock.bind(address)
            except OSError as exc:
                if family == socket.AF_INET6 and exc.errno in (
                    errno.EADDRNOTAVAIL,
                    errno.EAFNOSUPPORT,
                    errno.ENODEV,
                ):
                    sock.close()
                    sockets.pop()
                    continue
                return False
        return True
    except OSError:
        return False
    finally:
        for sock in sockets:
            sock.close()


def extract_port(field: str) -> int | None:
    match = re.search(r":(\d+)$", field)
    if not match:
        return None
    return int(match.group(1))


def get_used_ports_from_ss() -> set[int] | None:
    ss_binary = shutil.which("ss")
    if not ss_binary:
        return None

    used_ports = set()
    for args in ([ss_binary, "-Htanl"], [ss_binary, "-Huanl"]):
        result = subprocess.run(args, capture_output=True, text=True)
        if result.returncode not in (0, 1):
            return None

        for line in result.stdout.splitlines():
            fields = line.split()
            if len(fields) < 2:
                continue
            port = extract_port(fields[-2])
            if port is not None:
                used_ports.add(port)

    return used_ports


def get_used_ports_from_netstat() -> set[int] | None:
    netstat_binary = shutil.which("netstat")
    if not netstat_binary:
        return None

    result = subprocess.run(
        [netstat_binary, "-tunl"],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        return None

    used_ports = set()
    for line in result.stdout.splitlines():
        fields = line.split()
        if len(fields) < 4 or fields[0] not in {"tcp", "tcp6", "udp", "udp6"}:
            continue
        port = extract_port(fields[3])
        if port is not None:
            used_ports.add(port)

    return used_ports


def choose_port() -> int:
    rng = random.SystemRandom()
    tried = set()
    used_ports = get_used_ports_from_ss()

    if used_ports is None:
        used_ports = get_used_ports_from_netstat()

    while len(tried) < 128:
        port = rng.randint(min_port, max_port)
        if port in tried:
            continue
        tried.add(port)
        if used_ports is not None:
            if port not in used_ports:
                return port
            continue
        if port_is_available(port):
            return port

    for port in range(min_port, max_port + 1):
        if port in tried:
            continue
        if used_ports is not None:
            if port not in used_ports:
                return port
            continue
        if port_is_available(port):
            return port

    raise RuntimeError(f"No available port found in range {min_port}-{max_port}")


def read_persisted_port() -> int | None:
    if not runtime_port_file.is_file():
        return None

    try:
        port = int(runtime_port_file.read_text(encoding="utf-8").strip())
    except ValueError:
        return None

    if min_port <= port <= max_port:
        return port
    return None


def read_config_port() -> int | None:
    port_keys = (
        ("BitTorrent", r"Session\Port"),
        ("Preferences", r"Connection\PortRangeMin"),
    )

    for section, key in port_keys:
        header = f"[{section}]"
        prefix = f"{key}="

        try:
            section_index = lines.index(header)
        except ValueError:
            continue

        for line in lines[section_index + 1 :]:
            if line.startswith("[") and line.endswith("]"):
                break
            if not line.startswith(prefix):
                continue

            try:
                port = int(line[len(prefix) :])
            except ValueError:
                return None

            if min_port <= port <= max_port:
                return port
            return None

    return None


config_port = read_config_port()
persisted_port = read_persisted_port()

if config_port is not None and config_port != 6881:
    selected_port = config_port
elif persisted_port is not None:
    selected_port = persisted_port
elif config_port is not None:
    selected_port = config_port
else:
    selected_port = choose_port()

def migrate_5_4_1_2() -> None:
    set_key("Application", r"FileLogger\Path", os.environ["LAZYCAT_QBT_LOG_DIR"])
    set_key("BitTorrent", r"Session\DefaultSavePath", os.environ["LAZYCAT_QBT_DOWNLOAD_DIR"] + "/")
    set_key("BitTorrent", r"Session\TempPath", os.environ["LAZYCAT_QBT_TEMP_DOWNLOAD_DIR"] + "/")
    set_key("Preferences", r"Downloads\SavePath", os.environ["LAZYCAT_QBT_DOWNLOAD_DIR"] + "/")
    set_key("Preferences", r"Downloads\TempPath", os.environ["LAZYCAT_QBT_TEMP_DOWNLOAD_DIR"] + "/")
    set_key("Preferences", r"WebUI\AuthSubnetWhitelist", "0.0.0.0/0")
    set_key("Preferences", r"WebUI\AuthSubnetWhitelistEnabled", "true")


CONFIG_MIGRATIONS = [
    ("5.4.1-2", migrate_5_4_1_2),
]


applied_migration_index = migration_index(config_version)
for migration_version, migrate in CONFIG_MIGRATIONS[applied_migration_index:]:
    migrate()

set_key("Application", r"FileLogger\Path", os.environ["LAZYCAT_QBT_LOG_DIR"])
set_key("BitTorrent", r"Session\Port", selected_port)
set_key("Preferences", r"Connection\PortRangeMin", selected_port)

if first_init and init_locale:
    set_key("Preferences", r"General\Locale", init_locale)
    set_key("Preferences", r"WebUI\CSRFProtection", False)

if first_init and webui_password:
    salt = os.urandom(16)
    password_hash = hashlib.pbkdf2_hmac(
        "sha512",
        webui_password.encode("utf-8"),
        salt,
        100000,
        dklen=64,
    )
    password_value = '@ByteArray({}:{})'.format(
        base64.b64encode(salt).decode("ascii"),
        base64.b64encode(password_hash).decode("ascii"),
    )
    set_key("Preferences", r"WebUI\Password_PBKDF2", f'"{password_value}"')

config_file.write_text("\n".join(lines) + "\n", encoding="utf-8")
if should_preserve_unknown_version(config_version):
    config_version_file.write_text(f"{config_version}\n", encoding="utf-8")
else:
    config_version_file.write_text(f"{config_target_version}\n", encoding="utf-8")
runtime_port_file.write_text(f"{selected_port}\n", encoding="utf-8")
print(selected_port)
PY
)"

if [ -n "$SELECTED_PORT" ]; then
  echo "Selected qBittorrent listen port: $SELECTED_PORT"

  for env_dir in /run/s6/container_environment /var/run/s6/container_environment; do
    if [ -d "$env_dir" ]; then
      printf '%s' "$SELECTED_PORT" > "$env_dir/TORRENTING_PORT" || true
    fi
  done
fi

if [ "$FIRST_INIT" -eq 1 ]; then
  touch "$INIT_MARKER"
fi
