#!/usr/bin/env bash
# apps/newsnow/pre-build.sh — 拉取上游 release 源码到构建上下文，并回写包版本。
#
# 输入环境变量（sync.sh 提供）：
#   UPSTREAM_TAG / UPSTREAM_VERSION / APP_DIR / RELEASE_JSON
set -euo pipefail

TAG="${UPSTREAM_TAG:?缺少 UPSTREAM_TAG}"
: "${APP_DIR:?缺少 APP_DIR}"
PKG_DIR="$APP_DIR/packaging"
SRC="$PKG_DIR/newsnow-src"

# 上游仓库 newsnext/newsnow（app.env 的 UPSTREAM_REPO）
rm -rf "$SRC"
mkdir -p "$SRC"
curl -fsSL --retry 5 --retry-all-errors --retry-delay 5 \
  "https://github.com/newsnext/newsnow/archive/refs/tags/${TAG}.tar.gz" \
  | tar -xz --strip-components=1 -C "$SRC"
[ -f "$SRC/package.json" ] || { echo "pre-build: 上游源码解包失败" >&2; exit 1; }

# lzc-cli local builder 构建后会 docker image inspect 最终 stage 的基底镜像；
# 基底不在本地会直接失败，先拉到本地即可。
docker pull -q node:20.12.2-alpine >/dev/null \
  || { echo "pre-build: 基底镜像 node:20.12.2-alpine 拉取失败" >&2; exit 1; }

PKG_VERSION="$(sed -n -E 's/^version:[[:space:]]*"?([^"[:space:]]+)"?.*/\1/p' "$PKG_DIR/package.yml" | head -1)"
[ -n "$PKG_VERSION" ] || { echo "pre-build: 读取 package.yml 版本失败" >&2; exit 1; }
printf '%s' "$PKG_VERSION" > "$APP_DIR/.version"
echo "pre-build: 包版本 $PKG_VERSION（NewsNow $TAG）" >&2
