import os
from pathlib import Path

backup_dir = Path("/lzcapp/var/config/BT_backup")
new_path = b"/config/Downloads"
old_paths = (
    b"/root/Downloads",
    b"/downloads",
)

# 只改这些字段
KEYS = [
    b"12:qBt-savePath",
    b"9:save_path",
]


def rewrite_value_after_key(data: bytes, key: bytes):
    changed = 0
    start = 0

    while True:
        pos = data.find(key, start)
        if pos == -1:
            break

        len_start = pos + len(key)
        colon = data.find(b":", len_start)
        if colon == -1:
            raise ValueError(f"Malformed bencode after {key!r}")

        strlen = int(data[len_start:colon])
        value_start = colon + 1
        value_end = value_start + strlen
        value = data[value_start:value_end]

        if len(value) != strlen:
            raise ValueError(f"Truncated value after {key!r}")

        # 兼容历史上的两种下载目录: /root/Downloads 和 /downloads
        for old_path in old_paths:
            if value == old_path or value.startswith(old_path + b"/"):
                new_value = new_path + value[len(old_path) :]
                replacement = key + str(len(new_value)).encode() + b":" + new_value
                data = data[:pos] + replacement + data[value_end:]
                start = pos + len(replacement)
                changed += 1
                break
        else:
            start = value_end

    return data, changed


if not backup_dir.is_dir():
    print(f"BT_backup 目录不存在，跳过: {backup_dir}")
    raise SystemExit(0)


scanned_files = 0
file_count = 0
change_count = 0
failed_files = []

for file_path in sorted(backup_dir.iterdir()):
    if not file_path.name.endswith(".fastresume"):
        continue

    scanned_files += 1

    try:
        data = file_path.read_bytes()

        original = data
        file_changes = 0

        for key in KEYS:
            data, n = rewrite_value_after_key(data, key)
            file_changes += n

        if data != original:
            file_path.write_bytes(data)
            file_count += 1
            change_count += file_changes
    except Exception as exc:
        failed_files.append((file_path.name, str(exc)))
        print(f"警告: 跳过损坏的 fastresume 文件 {file_path.name}: {exc}")

print(
    f"扫描了 {scanned_files} 个 fastresume 文件，修改了 {file_count} 个文件，共 {change_count} 处路径"
)

if failed_files:
    print(f"另有 {len(failed_files)} 个文件解析失败，已跳过")
