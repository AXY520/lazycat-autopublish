#!/usr/bin/env bash
# apps/myip/smoke.sh — 用 lpk 里实际引用的镜像验证 MyIP 前端与后端 API 可达。
# 参数：$1 上游镜像仓库（官方仓库引用不可匿名拉取时回退使用）、$2 包版本号
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }

WORK="$(mktemp -d)"
NAME="myip-smoke-$$"
cleanup() {
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$WORK/pkg"
tar -xf "$LPK" -C "$WORK/pkg"
IMAGE="$(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$WORK/pkg/manifest.yml" | head -1)"
[ -n "$IMAGE" ] || { echo "smoke: lpk manifest 里没有 image:" >&2; exit 1; }

# 官方仓库引用在 CI 上匿名拉取会 pull access denied，回退到同内容的上游镜像。
if ! docker pull -q "$IMAGE" >/dev/null 2>&1; then
  UPSTREAM="${1:-jason5ng32/myip}"
  TAG="${IMAGE_TAG:-v$VERSION}"
  IMAGE="$UPSTREAM:$TAG"
  echo "smoke: 官方仓库引用不可匿名拉取，改用上游镜像 $IMAGE" >&2
  docker pull -q "$IMAGE" >/dev/null
fi

docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" --network host \
  -e TZ=Asia/Shanghai \
  "$IMAGE" >/dev/null

ok=0
for _ in $(seq 1 90); do
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 http://localhost:18966/ 2>/dev/null || true)"
  case "$code" in 200|302|401|403) ok=1; break ;; esac
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || echo false)" = true ] || break
  sleep 2
done
if [ "$ok" != 1 ]; then
  echo "smoke: MyIP 前端 18966 未就绪（最后 HTTP $code）" >&2
  docker logs --tail 120 "$NAME" >&2 || true
  exit 1
fi

api_code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 \
  -H 'Referer: http://localhost:18966/' http://localhost:18966/api/configs 2>/dev/null || true)"
case "$api_code" in 200) ;;
  *)
    echo "smoke: MyIP 后端 /api/configs 未就绪（HTTP $api_code）" >&2
    docker logs --tail 120 "$NAME" >&2 || true
    exit 1
    ;;
esac

echo "smoke: MyIP 前端与后端 API 正常（$VERSION）"
