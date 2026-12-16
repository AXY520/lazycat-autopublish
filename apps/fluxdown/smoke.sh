#!/usr/bin/env bash
# FluxDown 冒烟检查（由 scripts/sync.sh 调用）：
#   $1 = 上游镜像仓库（如 ghcr.io/zerx-lab/fluxdown-server，官方仓库引用不可用时回退）
#   $2 = 期望版本号
# 通过标准：二进制内含 access-key（Web 登录自动填充选择器哨兵）+ 容器探活 /ping 版本匹配。
set -euo pipefail
APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
WORK="$(mktemp -d)"

cleanup() {
  docker rm -f fluxdown-smoke >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

# 优先用 LPK 里实际引用的镜像；官方仓库引用在 CI 上匿名拉取会 pull access denied，
# 回退到同内容的上游镜像（$1:<IMAGE_TAG 或版本号>）。
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
IMAGE=""
if [ -n "$LPK" ] && tar -xf "$LPK" -C "$WORK" manifest.yml 2>/dev/null; then
  IMAGE="$(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$WORK/manifest.yml" | head -1)"
fi
if [ -z "$IMAGE" ] || ! docker pull -q "$IMAGE" >/dev/null 2>&1; then
  UPSTREAM="${1:?缺少上游镜像仓库}"
  TAG="${IMAGE_TAG:-$VERSION}"
  IMAGE="$UPSTREAM:$TAG"
  docker pull -q "$IMAGE" >/dev/null
fi

docker run --rm --entrypoint sh "$IMAGE" \
  -c 'grep -aq access-key /app/fluxdown-agent' \
  || { echo "二进制内找不到 access-key：Web 登录自动填充选择器可能已变，需人工核对 apps/fluxdown/packaging/lzc-manifest.yml 注入" >&2; exit 1; }

docker run -d --rm --name fluxdown-smoke -p 127.0.0.1:17899:17800 "$IMAGE" >/dev/null
for _ in $(seq 1 30); do
  if curl -fsS -m 3 http://127.0.0.1:17899/ping 2>/dev/null | grep -q "\"version\":\"$VERSION\""; then
    exit 0
  fi
  sleep 2
done
echo "/ping 30 次轮询后仍未返回版本 $VERSION" >&2
exit 1
