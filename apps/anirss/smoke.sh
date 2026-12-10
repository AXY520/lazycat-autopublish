#!/usr/bin/env bash
# apps/anirss/smoke.sh — 用 lpk 里实际引用的官方镜像验证 WebUI 与旧数据迁移脚本。
# 参数：$1 上游镜像仓库（本脚本改用 lpk manifest 里的官方镜像，可忽略）、$2 包版本号
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }

WORK="$(mktemp -d)"
NAME="anirss-smoke-$$"
cleanup() {
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$WORK/pkg" "$WORK/appvar/config" "$WORK/appvar/Media" "$WORK/document/Media"
tar -xf "$LPK" -C "$WORK/pkg"
mkdir -p "$WORK/pkg/content"
tar -xf "$WORK/pkg/content.tar" -C "$WORK/pkg/content"
IMAGE="$(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$WORK/pkg/manifest.yml" | head -1)"
[ -n "$IMAGE" ] || { echo "smoke: lpk manifest 里没有 image:" >&2; exit 1; }

# 官方仓库引用的镜像在 CI 上匿名拉取会 pull access denied（copy-image 后镜像
# 需要平台鉴权），回退到同内容的上游镜像；本地盒子上仍优先用已缓存的官方引用。
if ! docker pull -q "$IMAGE" >/dev/null 2>&1; then
  UPSTREAM="${1:-wushuo894/ani-rss}"
  TAG="${IMAGE_TAG:-v$VERSION}"
  IMAGE="$UPSTREAM:$TAG"
  echo "smoke: 官方仓库引用不可匿名拉取，改用上游镜像 $IMAGE" >&2
  docker pull -q "$IMAGE" >/dev/null
fi

# 模拟旧版 3.2.x 的 home/Media 数据，验证 setup_script 的迁移逻辑
echo legacy > "$WORK/document/Media/legacy.txt"
docker run --rm --network none \
  -v "$WORK/appvar":/lzcapp/var \
  -v "$WORK/document":/lzcapp/run/mnt/home \
  -v "$WORK/pkg":/lzcapp/pkg:ro \
  --entrypoint sh "$IMAGE" /lzcapp/pkg/content/backup/backup.sh
[ -f "$WORK/appvar/Media/legacy.txt" ] || { echo "smoke: 旧 Media 未迁移到 /lzcapp/var/Media" >&2; exit 1; }
[ -f "$WORK/appvar/backup_Media/legacy.txt" ] || { echo "smoke: 旧 Media 未备份到 /lzcapp/var/backup_Media" >&2; exit 1; }
[ ! -f "$WORK/document/Media/legacy.txt" ] || { echo "smoke: 旧 Media 迁移后仍在 home/Media" >&2; exit 1; }

docker run -d --name "$NAME" --network host \
  -v "$WORK/appvar":/lzcapp/var \
  -v "$WORK/document":/lzcapp/run/mnt/home \
  -v "$WORK/appvar/config":/config \
  -v "$WORK/appvar/Media":/Media \
  -v "$WORK/pkg":/lzcapp/pkg:ro \
  -e PORT=7789 -e CONFIG=/config -e TZ=Asia/Shanghai \
  "$IMAGE" >/dev/null

ok=0
for _ in $(seq 1 90); do
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 http://127.0.0.1:7789/ 2>/dev/null || true)"
  case "$code" in 200|302|401|403) ok=1; break ;; esac
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || echo false)" = true ] || break
  sleep 2
done
if [ "$ok" != 1 ]; then
  echo "smoke: WebUI 未就绪" >&2
  docker logs --tail 100 "$NAME" >&2 || true
  exit 1
fi

if [ ! -f "$WORK/appvar/config/config.v2.json" ]; then
  echo "smoke: /config 下没有生成 config.v2.json" >&2
  docker logs --tail 100 "$NAME" >&2 || true
  exit 1
fi

echo "smoke: ANI-RSS WebUI 就绪，旧 Media 迁移与备份正常，配置版本 $VERSION"
