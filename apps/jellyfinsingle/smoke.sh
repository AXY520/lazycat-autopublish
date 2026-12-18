#!/usr/bin/env bash
# apps/jellyfinsingle/smoke.sh — 校验 LPK 自动注入保留并用实际镜像启动容器，验证 Jellyfin 就绪。
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }

WORK="$(mktemp -d)"
NAME="jellyfinsingle-smoke-$$"
cleanup() {
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$WORK/pkg" "$WORK/config" "$WORK/cache" "$WORK/media"
chmod 755 "$WORK"
chmod -R 777 "$WORK/config" "$WORK/cache" "$WORK/media"
tar -xf "$LPK" -C "$WORK/pkg"

MANIFEST="$WORK/pkg/manifest.yml"
for id in \
  jellyfin-logout \
  jellyfin-capture-password \
  jellyfin-commit-password \
  jellyfin-login-autofill \
  jellyfin-userprofile-current-password; do
  grep -qE "^[[:space:]]*-[[:space:]]*id:[[:space:]]*${id}$" "$MANIFEST" \
    || { echo "smoke: manifest.yml 缺少 inject id: $id" >&2; exit 1; }
done
grep -qE "^[[:space:]]*gpu_accel:[[:space:]]*true$" "$MANIFEST" \
  || { echo "smoke: manifest.yml 缺少 gpu_accel: true" >&2; exit 1; }
grep -qE "^[[:space:]]*enable_media_access:[[:space:]]*true$" "$MANIFEST" \
  || { echo "smoke: manifest.yml 缺少 enable_media_access: true" >&2; exit 1; }

IMAGE="$(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$MANIFEST" | head -1)"
[ -n "$IMAGE" ] || { echo "smoke: lpk manifest 里没有 image:" >&2; exit 1; }

if ! docker pull -q "$IMAGE" >/dev/null 2>&1; then
  IMAGE="${1:-jellyfin/jellyfin}:${IMAGE_TAG:-$VERSION}"
  echo "smoke: 官方仓库引用不可匿名拉取，改用上游镜像 $IMAGE" >&2
  docker pull -q "$IMAGE" >/dev/null
fi

docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" --network host \
  -v "$WORK/config":/config \
  -v "$WORK/cache":/cache \
  -v "$WORK/media":/media \
  -v "$WORK/pkg":/lzcapp/pkg:ro \
  -e TZ=Asia/Shanghai \
  "$IMAGE" >/dev/null

ok=0
for _ in $(seq 1 90); do
  body="$(curl -fsS --max-time 3 http://127.0.0.1:8096/health 2>/dev/null || true)"
  if [ "$body" = "Healthy" ]; then
    ok=1
    break
  fi
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || echo false)" = true ] || break
  sleep 2
done
if [ "$ok" != 1 ]; then
  echo "smoke: Jellyfin /health (8096) 未就绪（最后状态：${body:-无响应}）" >&2
  docker logs --tail 120 "$NAME" >&2 || true
  exit 1
fi

web_ok=0
web_code=""
for _ in $(seq 1 30); do
  web_code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://127.0.0.1:8096/web/ 2>/dev/null || true)"
  case "$web_code" in
    200|302) web_ok=1; break ;;
  esac
  sleep 2
done
if [ "$web_ok" != 1 ]; then
  echo "smoke: Jellyfin /web/ 返回异常状态码 ${web_code:-无响应}" >&2
  docker logs --tail 80 "$NAME" >&2 || true
  exit 1
fi

echo "smoke: Jellyfin 正常（$VERSION，/health=200，/web/=$web_code，5 项自动注入均保留）"
