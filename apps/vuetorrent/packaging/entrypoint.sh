#!/bin/sh
# 首次启动写入旧包默认配置（端口 3044 + VueTorrent 替代 WebUI），已有配置保持不变。
set -eu
export HOME="${HOME:-/root}"
export USER="${USER:-root}"

mkdir -p "$HOME/.config/qBittorrent" \
         "$HOME/.local/share/data/qBittorrent" \
         "$HOME/Downloads" \
         "$HOME/.cache/qBittorrent"

CONF="$HOME/.config/qBittorrent/qBittorrent.conf"
if [ ! -f "$CONF" ]; then
  cp /qBittorrent.conf "$CONF"
fi

# qBittorrent 4.5.x 未设置密码时默认 admin/adminadmin；5.x 改为每次启动生成临时随机密码。
# 旧实例升级后配置里没有 Password_PBKDF2，补上 4.5.4 的默认哈希，保持 admin/adminadmin 可用；
# 用户已自行设置过密码（配置里已有该键）时不做改动。
if ! grep -qF 'WebUI\Password_PBKDF2=' "$CONF"; then
  DEF_LINE='WebUI\Password_PBKDF2="@ByteArray(ARQ77eY1NUZaQsuDHbIMCA==:0WMRkYTUWVT9wVvdDtHAjU9b3b7uB8NR1Gur2hmQCvCDpm39Q+PsJRJPaCU51dEiz+dTzh8qbPsL8WkFljQYFQ==)"'
  if grep -q '^\[Preferences\]$' "$CONF"; then
    DEF_LINE="$DEF_LINE" awk '
      BEGIN { def = ENVIRON["DEF_LINE"]; done = 0 }
      { print }
      $0 == "[Preferences]" && !done { print def; done = 1 }
    ' "$CONF" > "$CONF.tmp" && mv "$CONF.tmp" "$CONF"
  else
    printf '\n[Preferences]\n%s\n' "$DEF_LINE" >> "$CONF"
  fi
fi

exec qbittorrent-nox "$@"
