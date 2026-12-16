#!/usr/bin/env bash
# apps/jackett/smoke.sh — 用 lpk 里实际引用的镜像启动容器，验证 Jackett WebUI 可达。
set -euo pipefail
APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }
WORK="$(mktemp -d)"; NAME="jackett-smoke-$$"
cleanup() { docker rm -f "$NAME" >/dev/null 2>&1 || true; rm -rf "$WORK" 2>/dev/null || true; }
trap cleanup EXIT
mkdir -p "$WORK/pkg" "$WORK/config" "$WORK/downloads"
chmod 755 "$WORK"
chmod -R 777 "$WORK/config" "$WORK/downloads"
tar -xf "$LPK" -C "$WORK/pkg"
IMAGE="$(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$WORK/pkg/manifest.yml" | head -1)"
[ -n "$IMAGE" ] || { echo "smoke: lpk manifest 里没有 image:" >&2; exit 1; }
if ! docker pull -q "$IMAGE" >/dev/null 2>&1; then
  IMAGE="${1:-linuxserver/jackett}:${IMAGE_TAG:-$VERSION}"
  echo "smoke: 官方仓库引用不可匿名拉取，改用上游镜像 $IMAGE" >&2
  docker pull -q "$IMAGE" >/dev/null
fi
docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" --network host \
  -v "$WORK/config":/config -v "$WORK/downloads":/downloads \
  -v "$WORK/pkg":/lzcapp/pkg:ro \
  -e PUID="$(id -u)" -e PGID="$(id -g)" -e TZ=Asia/Shanghai "$IMAGE" >/dev/null
ok=0
for _ in $(seq 1 60); do
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 http://127.0.0.1:9117/UI/Dashboard 2>/dev/null || true)"
  case "$code" in 200|302|401|403) ok=1; break ;; esac
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || echo false)" = true ] || break
  sleep 2
done
if [ "$ok" != 1 ]; then
  echo "smoke: Jackett WebUI 9117 未就绪" >&2
  curl -s -i --max-time 3 http://127.0.0.1:9117/UI/Dashboard 2>/dev/null | head -20 >&2 || true
  find "$WORK/config" -maxdepth 3 >&2 || true
  tail -50 "$WORK"/config/Jackett/log.txt "$WORK"/config/.config/Jackett/log.txt 2>/dev/null >&2 || true
  docker logs --tail 120 "$NAME" >&2 || true
  exit 1
fi
echo "smoke: Jackett WebUI 正常（$VERSION）"
