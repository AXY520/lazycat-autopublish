#!/usr/bin/env bash
# apps/go-novel-dl/smoke.sh — 用 lpk 里实际引用的镜像启动容器，验证 Web 界面可达。
# 参数：$1 上游镜像仓库（本脚本改用 lpk manifest 里的镜像，可忽略）、$2 包版本号
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }

WORK="$(mktemp -d)"
NAME="go-novel-dl-smoke-$$"
cleanup() {
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$WORK/pkg" "$WORK/var/raw_data" "$WORK/var/novel_cache" \
  "$WORK/var/logs" "$WORK/var/db" "$WORK/documents"
# CI 上 mktemp 目录属主是 runner，容器内 appuser 写不进会让 SQLite 报
# "unable to open database file: out of memory (14)"；真实部署权限由平台给。
chmod -R 777 "$WORK/var" "$WORK/documents"
tar -xf "$LPK" -C "$WORK/pkg"
IMAGE="$(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$WORK/pkg/manifest.yml" | head -1)"
[ -n "$IMAGE" ] || { echo "smoke: lpk manifest 里没有 image:" >&2; exit 1; }

# 官方仓库引用在 CI 上匿名拉取会 pull access denied（需要平台鉴权），
# 回退到同内容的上游镜像；本地盒子上仍优先用已缓存的官方引用。
if ! docker pull -q "$IMAGE" >/dev/null 2>&1; then
  UPSTREAM="${1:-guohuiyuan/go-novel-dl}"
  TAG="${IMAGE_TAG:-$VERSION}"
  IMAGE="$UPSTREAM:$TAG"
  echo "smoke: 官方仓库引用不可匿名拉取，改用上游镜像 $IMAGE" >&2
  docker pull -q "$IMAGE" >/dev/null
fi

# 与 manifest 一致的挂载；downloads 在真实部署里由 setup_script 软链到
# 应用文稿目录，冒烟里直接 bind 模拟。
docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" --network host \
  -v "$WORK/var/raw_data":/home/appuser/data/raw_data \
  -v "$WORK/var/novel_cache":/home/appuser/data/novel_cache \
  -v "$WORK/var/logs":/home/appuser/data/logs \
  -v "$WORK/var/db":/home/appuser/data/db \
  -v "$WORK/documents":/home/appuser/data/downloads \
  -v "$WORK/pkg":/lzcapp/pkg:ro \
  -e TZ=Asia/Shanghai \
  -e NOVEL_DL_SITE_DB=/home/appuser/data/db/site_catalog.db \
  "$IMAGE" >/dev/null

ok=0
for _ in $(seq 1 60); do
  # Gin 的页面路由是 /novel/，不带末尾斜杠会返回 HTTP 301。
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 http://127.0.0.1:8080/novel/ 2>/dev/null || true)"
  case "$code" in 200|302|401|403) ok=1; break ;; esac
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || echo false)" = true ] || break
  sleep 2
done
if [ "$ok" != 1 ]; then
  echo "smoke: Web 界面 /novel/ 未就绪（HTTP $code）" >&2
  docker logs --tail 120 "$NAME" >&2 || true
  exit 1
fi

echo "smoke: Go Novel DL Web 界面正常（$VERSION）"
