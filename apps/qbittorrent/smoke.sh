#!/usr/bin/env bash
# apps/qbittorrent/smoke.sh — 用 lpk 里实际引用的官方镜像启动容器，验证 WebUI 与初始化脚本。
# 参数：$1 上游镜像仓库（本脚本改用 lpk manifest 里的官方镜像，可忽略）、$2 包版本号
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }

WORK="$(mktemp -d)"
NAME="qbt-smoke-$$"
PASS="smoke-$(date +%s)"
cleanup() {
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$WORK/pkg" "$WORK/appvar/config" "$WORK/appvar/log" "$WORK/document/下载"
tar -xf "$LPK" -C "$WORK/pkg"
mkdir -p "$WORK/pkg/content"
tar -xf "$WORK/pkg/content.tar" -C "$WORK/pkg/content"
IMAGE="$(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$WORK/pkg/manifest.yml" | head -1)"
[ -n "$IMAGE" ] || { echo "smoke: lpk manifest 里没有 image:" >&2; exit 1; }

# 官方仓库引用在 CI 上匿名拉取会 pull access denied（需要平台鉴权），
# 回退到同内容的上游镜像；本地盒子上仍优先用已缓存的官方引用。
if ! docker pull -q "$IMAGE" >/dev/null 2>&1; then
  UPSTREAM="${1:-lscr.io/linuxserver/qbittorrent}"
  TAG="${IMAGE_TAG:-$VERSION}"
  IMAGE="$UPSTREAM:$TAG"
  echo "smoke: 官方仓库引用不可匿名拉取，改用上游镜像 $IMAGE" >&2
  docker pull -q "$IMAGE" >/dev/null
fi

docker run -d --name "$NAME" --network host \
  -v "$WORK/appvar":/lzcapp/var \
  -v "$WORK/document":/lzcapp/run/mnt/home \
  -v "$WORK/appvar/config":/config/qBittorrent \
  -v "$WORK/appvar/log":/config/qBittorrent/logs \
  -v "$WORK/document/下载":/config/Downloads \
  -v "$WORK/pkg":/lzcapp/pkg:ro \
  -v "$WORK/pkg/content/sh":/custom-cont-init.d \
  -e PUID=1000 -e PGID=1000 -e TZ=Etc/UTC -e WEBUI_PORT=3044 \
  -e LAZYCAT_WEBUI_PASSWORD="$PASS" \
  -e LAZYCAT_INIT_WEBUI_PASSWORD_B64="$(printf %s "$PASS" | base64 -w0)" \
  -e LAZYCAT_INIT_LOCALE_B64="$(printf zh_CN | base64 -w0)" \
  "$IMAGE" >/dev/null

ok=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 3 http://127.0.0.1:3044/ 2>/dev/null | grep -q 'qBittorrent WebUI'; then
    ok=1
    break
  fi
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || echo false)" = true ] || break
  sleep 2
done
if [ "$ok" != 1 ]; then
  echo "smoke: WebUI 未就绪" >&2
  docker logs --tail 100 "$NAME" >&2 || true
  exit 1
fi

logs="$(docker logs "$NAME" 2>&1 || true)"
if ! grep -qF 'init.sh: exited 0' <<<"$logs"; then
  echo "smoke: init.sh 未正常退出" >&2
  printf '%s\n' "$logs" >&2
  exit 1
fi
if [ "$(cat "$WORK/appvar/config/.lazycat-config-version" 2>/dev/null)" != "$VERSION" ]; then
  echo "smoke: 配置版本不是 $VERSION" >&2
  exit 1
fi

echo "smoke: qBittorrent WebUI 就绪，init.sh 正常，配置版本 $VERSION"
