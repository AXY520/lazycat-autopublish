#!/bin/bash
set -e

SOURCE_DIR="/lzcapp/var/data"
BACKUP_DIR="/lzcapp/var/config/BT_backup"
BACKUP_ROOT="/lzcapp/var/data_backup"
MIGRATION_MARKER="/lzcapp/var/config/.lazycat-data-migration-done"

choose_backup_dir() {
  local candidate="$BACKUP_ROOT"
  local suffix=1

  while [[ -e "$candidate" ]]; do
    candidate="${BACKUP_ROOT}.${suffix}"
    suffix=$((suffix + 1))
  done

  printf '%s\n' "$candidate"
}

# 1. 确保源目录存在
if [[ -d "$SOURCE_DIR" ]]; then
  OLD_DATA_DIR="$(choose_backup_dir)"

  # 2. 确保目标配置目录存在
  mkdir -p "$BACKUP_DIR"

  # 3. 拷贝 BT_backup 内容
  # 检查源 BT_backup 是否存在，避免通配符报错
  if [[ -d "$SOURCE_DIR/BT_backup" ]]; then
    # 迁移时保留当前配置目录里已存在的文件，避免重复触发时被旧文件覆盖
    cp -an "$SOURCE_DIR/BT_backup/." "$BACKUP_DIR/"
  fi

  python3 /lzcapp/pkg/content/sh/change_fastresume.py

  mv "$SOURCE_DIR" "$OLD_DATA_DIR"
  touch "$MIGRATION_MARKER"

  echo "操作完成。旧数据已迁移到 $OLD_DATA_DIR"
else
  echo "错误: 源目录 $SOURCE_DIR 不存在，跳过。 "
fi
