#!/usr/bin/env bash
# apps/autobangumi/smoke.sh — 用 lpk 里实际引用的镜像验证 setup_script 兼容脚本与 WebUI 可达。
# 参数：$1 上游镜像仓库（官方仓库引用不可匿名拉取时回退使用）、$2 包版本号
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }

WORK="$(mktemp -d)"
NAME="autobangumi-smoke-$$"
cleanup() {
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$WORK/pkg" "$WORK/pkg/content" "$WORK/var/config" "$WORK/var/data" \
  "$WORK/setup-var/config" "$WORK/setup-var/data"
tar -xf "$LPK" -C "$WORK/pkg"
[ -f "$WORK/pkg/content.tar" ] && tar -xf "$WORK/pkg/content.tar" -C "$WORK/pkg/content"
chmod 755 "$WORK"
chmod -R 777 "$WORK/var" "$WORK/setup-var"

IMAGE="$(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$WORK/pkg/manifest.yml" | head -1)"
[ -n "$IMAGE" ] || { echo "smoke: lpk manifest 里没有 image:" >&2; exit 1; }

# 官方仓库引用在 CI 上匿名拉取会 pull access denied，回退到同内容的上游镜像。
if ! docker pull -q "$IMAGE" >/dev/null 2>&1; then
  UPSTREAM="${1:-estrellaxd/auto_bangumi}"
  TAG="${IMAGE_TAG:-$VERSION}"
  IMAGE="$UPSTREAM:$TAG"
  echo "smoke: 官方仓库引用不可匿名拉取，改用上游镜像 $IMAGE" >&2
  docker pull -q "$IMAGE" >/dev/null
fi

# 1) 验证 setup_script：旧配置里的 qb 完整服务域名会被改写为短名
cat > "$WORK/setup-var/config/config.json" <<'JSON'
{"downloader": {"host": "http://qb.cloud.lazycat.app.autobangumi.lzcapp:8080"}}
JSON
docker run --rm --network none --entrypoint bash \
  -v "$WORK/setup-var":/lzcapp/var \
  -v "$WORK/setup-var/config":/app/config \
  -v "$WORK/setup-var/data":/app/data \
  -v "$WORK/pkg":/lzcapp/pkg:ro \
  "$IMAGE" -c '/lzcapp/pkg/content/run.sh'
grep -q 'qb:8080' "$WORK/setup-var/config/config.json" || {
  echo "smoke: setup_script 未改写 qb 主机名" >&2
  cat "$WORK/setup-var/config/config.json" >&2
  exit 1
}
! grep -q 'qb.cloud.lazycat.app.autobangumi.lzcapp' "$WORK/setup-var/config/config.json" || {
    echo "smoke: setup_script 后仍残留完整 qb 域名" >&2
    exit 1
  }

# 2) 启动 web 服务，验证 /health 与配置/数据库持久化
docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" --network host \
  -v "$WORK/var/config":/app/config \
  -v "$WORK/var/data":/app/data \
  -v "$WORK/pkg":/lzcapp/pkg:ro \
  -e TZ=Asia/Shanghai \
  -e PUID="$(id -u)" -e PGID="$(id -g)" \
  -e AB_DOWNLOADER_HOST=http://qb:8080 \
  -e PYTHON_QBITTORRENTAPI_DO_NOT_VERIFY_WEBUI_CERTIFICATE=1 \
  "$IMAGE" >/dev/null

ok=0
body=""
for _ in $(seq 1 90); do
  body="$(curl -fsS --max-time 3 http://127.0.0.1:7892/health 2>/dev/null || true)"
  if printf '%s' "$body" | grep -q '"status":"ok"'; then ok=1; break; fi
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || echo false)" = true ] || break
  sleep 2
done
if [ "$ok" != 1 ]; then
  echo "smoke: AutoBangumi /health 未就绪" >&2
  printf '%s\n' "$body" >&2 || true
  docker logs --tail 120 "$NAME" >&2 || true
  exit 1
fi

[ -f "$WORK/var/config/config.json" ] || {
  echo "smoke: /app/config 下没有生成 config.json" >&2
  find "$WORK/var" -maxdepth 3 >&2 || true
  docker logs --tail 120 "$NAME" >&2 || true
  exit 1
}
find "$WORK/var/data" -maxdepth 2 -type f | grep -q . || {
  echo "smoke: /app/data 下没有生成持久化文件" >&2
  find "$WORK/var" -maxdepth 3 >&2 || true
  docker logs --tail 120 "$NAME" >&2 || true
  exit 1
}

echo "smoke: AutoBangumi /health 正常，setup_script 与持久化验证通过（$VERSION）"
