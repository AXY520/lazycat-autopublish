#!/usr/bin/env bash
# apps/danmu-api/smoke.sh — 用 lpk 里实际引用的镜像验证 LogVar 弹幕 API 启动与配置持久化。
# 参数：$1 上游镜像仓库（官方仓库引用不可匿名拉取时回退使用）、$2 包版本号
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }

WORK="$(mktemp -d)"
NAME="danmu-api-smoke-$$"
cleanup() {
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker run --rm -v "$WORK":/w alpine:3 sh -c 'rm -rf /w/* /w/.[!.]*' >/dev/null 2>&1 || true
  rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$WORK/pkg" "$WORK/var/config" "$WORK/var/cache"
tar -xf "$LPK" -C "$WORK/pkg"
IMAGE="$(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$WORK/pkg/manifest.yml" | head -1)"
[ -n "$IMAGE" ] || { echo "smoke: lpk manifest 里没有 image:" >&2; exit 1; }

# 官方仓库引用在 CI 上匿名拉取会 pull access denied（需要平台鉴权），
# 回退到同内容的上游镜像；本地盒子上仍优先用已缓存的官方引用。
if ! docker pull -q "$IMAGE" >/dev/null 2>&1; then
  UPSTREAM="${1:-logvar/danmu-api}"
  TAG="${IMAGE_TAG:-$VERSION}"
  IMAGE="$UPSTREAM:$TAG"
  echo "smoke: 官方仓库引用不可匿名拉取，改用上游镜像 $IMAGE" >&2
  docker pull -q "$IMAGE" >/dev/null
fi

docker run -d --name "$NAME" --network host \
  -v "$WORK/var/config":/app/config \
  -v "$WORK/var/cache":/app/.cache \
  -e TZ=Asia/Shanghai \
  "$IMAGE" >/dev/null

ok=0
for _ in $(seq 1 60); do
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 http://127.0.0.1:9321/ 2>/dev/null || true)"
  case "$code" in 200|302|401|403) ok=1; break ;; esac
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || echo false)" = true ] || break
  sleep 2
done
if [ "$ok" != 1 ]; then
  echo "smoke: WebUI 未就绪（最后 HTTP $code）" >&2
  docker logs --tail 120 "$NAME" >&2 || true
  exit 1
fi

# 首次启动会把 config_example/.env 复制到 /app/config/.env（持久化挂载点）
if [ ! -s "$WORK/var/config/.env" ]; then
  echo "smoke: /app/config 下没有生成 .env" >&2
  ls -la "$WORK/var/config" >&2 || true
  docker logs --tail 120 "$NAME" >&2 || true
  exit 1
fi

echo "smoke: LogVar 弹幕 API 就绪（HTTP $code，配置已写入 /app/config，版本 $VERSION）"
