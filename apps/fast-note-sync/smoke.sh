#!/usr/bin/env bash
# apps/fast-note-sync/smoke.sh — 用 lpk 里实际引用的镜像启动容器，验证 FastNoteSync WebUI 可达。
set -euo pipefail
APP_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$APP_DIR/../.." && pwd)"
# shellcheck source=../../scripts/smoke_lib.sh
source "$ROOT/scripts/smoke_lib.sh"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }
WORK="$(mktemp -d)"; NAME="fast-note-sync-smoke-$$"
cleanup() { docker rm -f "$NAME" >/dev/null 2>&1 || true; rm -rf "$WORK" 2>/dev/null || true; }
trap cleanup EXIT
mkdir -p "$WORK/pkg" "$WORK/config" "$WORK/downloads"
chmod 755 "$WORK"
chmod -R 777 "$WORK/config" "$WORK/downloads"
tar -xf "$LPK" -C "$WORK/pkg"
IMAGE="$(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$WORK/pkg/manifest.yml" | head -1)"
[ -n "$IMAGE" ] || { echo "smoke: lpk manifest 里没有 image:" >&2; exit 1; }
if ! docker pull -q "$IMAGE" >/dev/null 2>&1; then
  [ -n "${1:-}" ] || { echo "smoke: 官方仓库引用不可匿名拉取，且未传 IMAGE_REPO" >&2; exit 1; }
  IMAGE="${1}:${IMAGE_TAG:-$VERSION}"
  echo "smoke: 官方仓库引用不可匿名拉取，改用上游镜像 $IMAGE" >&2
  docker pull -q "$IMAGE" >/dev/null
fi
docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" --network host \
  -v "$WORK/config":/fast-note-sync/storage -v "$WORK/downloads":/fast-note-sync/config \
  -v "$WORK/pkg":/lzcapp/pkg:ro \
  -e PUID="$(id -u)" -e PGID="$(id -g)" -e TZ=Asia/Shanghai "$IMAGE" >/dev/null
HEALTH_URL="$(smoke_manifest_health_url "$WORK/pkg/manifest.yml")"
HEALTH_URL="${HEALTH_URL:-http://127.0.0.1:9000/api/health}"
HEALTH_URL="${HEALTH_URL/localhost/127.0.0.1}"
if ! smoke_wait_http_ok "$HEALTH_URL" 120 "$NAME"; then
  echo "smoke: FastNoteSync WebUI 9000 未就绪（健康检查 $HEALTH_URL）" >&2
  smoke_http_diagnose 9000 "$NAME"
  find "$WORK/config" -maxdepth 3 >&2 || true
  tail -50 "$WORK"/config/logs/*.log 2>/dev/null >&2 || true
  exit 1
fi
echo "smoke: FastNoteSync WebUI 正常（$VERSION，$HEALTH_URL）"
