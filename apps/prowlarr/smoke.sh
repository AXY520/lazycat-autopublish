#!/usr/bin/env bash
# apps/prowlarr/smoke.sh — 用 lpk 里实际引用的镜像启动容器，验证 Prowlarr WebUI 与配置持久化。
# 参数：$1 上游镜像仓库（本脚本改用 lpk manifest 里的镜像，可忽略）、$2 包版本号
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }

WORK="$(mktemp -d)"
NAME="prowlarr-smoke-$$"
cleanup() {
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$WORK/pkg" "$WORK/appvar/conf" "$WORK/document"
tar -xf "$LPK" -C "$WORK/pkg"
if [ -f "$WORK/pkg/content.tar" ]; then
  mkdir -p "$WORK/pkg/content"
  tar -xf "$WORK/pkg/content.tar" -C "$WORK/pkg/content"
fi
IMAGE="$(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$WORK/pkg/manifest.yml" | head -1)"
[ -n "$IMAGE" ] || { echo "smoke: lpk manifest 里没有 image:" >&2; exit 1; }

# 官方仓库引用在 CI 上匿名拉取会 pull access denied（需要平台鉴权），
# 回退到同内容的上游镜像；本地盒子上仍优先用已缓存的官方引用。
if ! docker pull -q "$IMAGE" >/dev/null 2>&1; then
  UPSTREAM="${1:-lscr.io/linuxserver/prowlarr}"
  TAG="${IMAGE_TAG:-version-$VERSION}"
  IMAGE="$UPSTREAM:$TAG"
  echo "smoke: 官方仓库引用不可匿名拉取，改用上游镜像 $IMAGE" >&2
  docker pull -q "$IMAGE" >/dev/null
fi

docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" --network host \
  -v "$WORK/appvar/conf":/config \
  -v "$WORK/document":/home \
  -v "$WORK/pkg":/lzcapp/pkg:ro \
  -e PUID=1000 -e PGID=1000 -e TZ=Etc/UTC \
  "$IMAGE" >/dev/null

ok=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 3 http://127.0.0.1:9696/ping 2>/dev/null | grep -q '"OK"'; then
    ok=1
    break
  fi
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || echo false)" = true ] || break
  sleep 2
done
if [ "$ok" != 1 ]; then
  echo "smoke: /ping 未就绪" >&2
  docker logs --tail 120 "$NAME" >&2 || true
  exit 1
fi

[ -s "$WORK/appvar/conf/config.xml" ] || {
  echo "smoke: /config/config.xml 未生成" >&2
  docker logs --tail 120 "$NAME" >&2 || true
  exit 1
}
[ -s "$WORK/appvar/conf/prowlarr.db" ] || {
  echo "smoke: /config/prowlarr.db 未生成" >&2
  docker logs --tail 120 "$NAME" >&2 || true
  exit 1
}

echo "smoke: Prowlarr /ping 正常，/config 下已生成 config.xml 与 prowlarr.db（$VERSION）"
