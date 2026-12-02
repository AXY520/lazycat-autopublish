import os
import re
from pathlib import Path

# --- 配置部分 ---
backup_dir = Path("/lzcapp/var/config/BT_backup")
new_path = "/config/Downloads"
old_paths = (
    "/root/Downloads",
    "/downloads",
)

if not backup_dir.is_dir():
    print(f"BT_backup 目录不存在，跳过: {backup_dir}")
    raise SystemExit(0)

count = 0
failed_files = []

patterns = [
    re.compile(rb"(\d+):" + re.escape(old_path.encode("utf-8")) + rb"([^\s:]*)")
    for old_path in old_paths
]

for file_path in sorted(backup_dir.iterdir()):
    if file_path.name.endswith(".fastresume"):
        try:
            data = file_path.read_bytes()

            # 替换所有以 old_path 开头的路径
            def replacer(match):
                suffix = match.group(2) or b""
                new_full_path = new_path.encode("utf-8") + suffix
                return f"{len(new_full_path)}:".encode("utf-8") + new_full_path

            new_data = data
            n = 0
            for pattern in patterns:
                new_data, replaced = pattern.subn(replacer, new_data)
                n += replaced

            if n > 0:
                file_path.write_bytes(new_data)
                count += 1
        except Exception as exc:
            failed_files.append((file_path.name, str(exc)))
            print(f"警告: 跳过损坏的 fastresume 文件 {file_path.name}: {exc}")

print(f"修改了 {count} 个 fastresume 文件")

if failed_files:
    print(f"另有 {len(failed_files)} 个文件解析失败，已跳过")
