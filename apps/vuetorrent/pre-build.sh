#!/usr/bin/env bash
# apps/vuetorrent/pre-build.sh — 把 VueTorrent 上游版本/校验和写入 Dockerfile，并回写包版本。
#
# 输入环境变量（sync.sh 提供）：
#   UPSTREAM_TAG / UPSTREAM_VERSION / APP_DIR / RELEASE_JSON
set -euo pipefail

UPVER="${UPSTREAM_VERSION:?缺少 UPSTREAM_VERSION}"
: "${APP_DIR:?缺少 APP_DIR}"
: "${RELEASE_JSON:?缺少 RELEASE_JSON}"
PKG_DIR="$APP_DIR/packaging"

# 上游 release 资产 vuetorrent.zip 的 sha256（GitHub release API 的 digest 字段）
SHA256="$(python3 - "$RELEASE_JSON" <<'PY'
import json, re, sys
r = json.load(open(sys.argv[1]))
for a in r.get("assets") or []:
    if a.get("name") == "vuetorrent.zip":
        digest = str(a.get("digest") or "")
        if digest.startswith("sha256:") and re.fullmatch(r"[0-9a-f]{64}", digest[7:]):
            print(digest[7:])
        break
PY
)"

sed -i -E "s/^ARG VUETORRENT_VERSION=.*/ARG VUETORRENT_VERSION=$UPVER/" "$PKG_DIR/Dockerfile"
grep -q "^ARG VUETORRENT_VERSION=$UPVER" "$PKG_DIR/Dockerfile" \
  || { echo "pre-build: Dockerfile VUETORRENT_VERSION 写入失败" >&2; exit 1; }

if [ -n "$SHA256" ]; then
  sed -i -E "s/^ARG VUETORRENT_SHA256=.*/ARG VUETORRENT_SHA256=$SHA256/" "$PKG_DIR/Dockerfile"
  grep -q "^ARG VUETORRENT_SHA256=$SHA256" "$PKG_DIR/Dockerfile" \
    || { echo "pre-build: Dockerfile VUETORRENT_SHA256 写入失败" >&2; exit 1; }
else
  sed -i -E "s/^ARG VUETORRENT_SHA256=.*/ARG VUETORRENT_SHA256=/" "$PKG_DIR/Dockerfile"
  echo "pre-build: 上游未提供 vuetorrent.zip sha256，跳过校验" >&2
fi

# lzc-cli local builder 构建后会 docker image inspect 最终 stage 的基底镜像；
# 基底不在本地会直接失败，先拉到本地即可。
docker pull -q alpine:3.25 >/dev/null \
  || { echo "pre-build: 基底镜像 alpine:3.25 拉取失败" >&2; exit 1; }

PKG_VERSION="$(sed -n -E 's/^version:[[:space:]]*"?([^"[:space:]]+)"?.*/\1/p' "$PKG_DIR/package.yml" | head -1)"
[ -n "$PKG_VERSION" ] || { echo "pre-build: 读取 package.yml 版本失败" >&2; exit 1; }
printf '%s' "$PKG_VERSION" > "$APP_DIR/.version"
echo "pre-build: 包版本 $PKG_VERSION（VueTorrent v$UPVER）" >&2
