#!/usr/bin/env bash
# apps/searxng/smoke.sh — 用 lpk 里实际引用的镜像启动容器，验证 SearXNG WebUI 与默认配置生成。
# 参数：$1 上游镜像仓库（官方仓库引用不可匿名拉取时回退使用）、$2 包版本号
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }

WORK="$(mktemp -d)"
NAME="searxng-smoke-$$"
cleanup() {
  docker exec -u 0 "$NAME" sh -c 'rm -rf /etc/searxng/* /var/cache/searxng/*' >/dev/null 2>&1 || true
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$WORK/pkg" "$WORK/config" "$WORK/cache"
tar -xf "$LPK" -C "$WORK/pkg"
IMAGE="$(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$WORK/pkg/manifest.yml" | head -1)"
[ -n "$IMAGE" ] || { echo "smoke: lpk manifest 里没有 image:" >&2; exit 1; }

# 官方仓库引用在 CI 上匿名拉取会 pull access denied（需要平台鉴权），
# 回退到同内容的上游镜像；本地盒子上仍优先用已缓存的官方引用。
if ! docker pull -q "$IMAGE" >/dev/null 2>&1; then
  [ -n "${1:-}" ] || { echo "smoke: 官方仓库引用不可匿名拉取，且未传 IMAGE_REPO" >&2; exit 1; }
  IMAGE="${1}:${IMAGE_TAG:-$VERSION}"
  echo "smoke: 官方仓库引用不可匿名拉取，改用上游镜像 $IMAGE" >&2
  docker pull -q "$IMAGE" >/dev/null
fi

docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" --network host \
  -v "$WORK/config":/etc/searxng \
  -v "$WORK/cache":/var/cache/searxng \
  "$IMAGE" >/dev/null

ok=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 3 http://127.0.0.1:8080/ 2>/dev/null | grep -q '<title>SearXNG</title>'; then
    ok=1
    break
  fi
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || echo false)" = true ] || break
  sleep 2
done
if [ "$ok" != 1 ]; then
  echo "smoke: SearXNG WebUI 8080 未就绪" >&2
  curl -s -i --max-time 3 http://127.0.0.1:8080/ 2>/dev/null | head -20 >&2 || true
  docker logs --tail 120 "$NAME" >&2 || true
  exit 1
fi

[ -s "$WORK/config/settings.yml" ] || {
  echo "smoke: 未生成默认 /etc/searxng/settings.yml" >&2
  exit 1
}
if grep -q 'ultrasecretkey' "$WORK/config/settings.yml"; then
  echo "smoke: settings.yml 仍含未替换的 ultrasecretkey" >&2
  exit 1
fi

echo "smoke: SearXNG WebUI 正常，默认配置已生成（$VERSION）"
