#!/usr/bin/env bash
# apps/dbx/smoke.sh — 用 lpk 里实际引用的镜像验证 DBX Web：启动、密码登录、数据目录持久化。
# 参数：$1 上游镜像仓库（本脚本改用 lpk manifest 里的镜像，可忽略）、$2 包版本号
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }

WORK="$(mktemp -d)"
NAME="dbx-smoke-$$"
PORT="${DBX_SMOKE_PORT:-4224}"
PASSWORD="smoke-pass-$$"

cleanup() {
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  # 容器以 root 写入的数据目录，宿主机用户可能删不掉（CI runner）
  docker run --rm -v "$WORK":/w alpine:3 sh -c 'rm -rf /w/* /w/.[!.]*' >/dev/null 2>&1 || true
  rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$WORK/pkg" "$WORK/appvar/data"
tar -xf "$LPK" -C "$WORK/pkg"
IMAGE="$(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$WORK/pkg/manifest.yml" | head -1)"
[ -n "$IMAGE" ] || { echo "smoke: lpk manifest 里没有 image:" >&2; exit 1; }

# 官方仓库引用在首次发布前还不存在（DRY_RUN 不会 copy-image），回退到上游镜像
docker pull -q "$IMAGE" >/dev/null 2>&1 || {
  UPSTREAM="${1:-t8y2/dbx}"
  [ -n "$UPSTREAM" ] || { echo "smoke: 无法拉取 $IMAGE" >&2; exit 1; }
  IMAGE="$UPSTREAM:${IMAGE_TAG:-$VERSION}"
  echo "smoke: 官方仓库引用不可用，改用上游镜像 $IMAGE" >&2
  docker pull -q "$IMAGE" >/dev/null
}

start() {
  docker run -d --name "$NAME" --network host \
    -e DBX_DATA_DIR=/app/data \
    -e DBX_PORT="$PORT" \
    -e DBX_PASSWORD="$PASSWORD" \
    -v "$WORK/appvar/data":/app/data \
    "$IMAGE" >/dev/null
}

wait_ready() {
  local code=""
  for _ in $(seq 1 60); do
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "http://127.0.0.1:$PORT/" 2>/dev/null || true)"
    [ "$code" = "200" ] && return 0
    [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || echo false)" = true ] || return 1
    sleep 2
  done
  return 1
}

login_check() {
  # 未登录时 required=true；用 DBX_PASSWORD 登录后 cookie 生效
  local body
  body="$(curl -s --max-time 5 "http://127.0.0.1:$PORT/api/auth/check")"
  case "$body" in
    *'"required":true'*) ;;
    *) echo "smoke: 密码保护未启用：$body" >&2; return 1 ;;
  esac
  curl -s --max-time 5 -c "$WORK/cookies.txt" \
    -H 'Content-Type: application/json' \
    -d "{\"password\":\"$PASSWORD\"}" \
    "http://127.0.0.1:$PORT/api/auth/login" | grep -q '"ok":true' \
    || { echo "smoke: 密码登录失败" >&2; return 1; }
  curl -s --max-time 5 -b "$WORK/cookies.txt" "http://127.0.0.1:$PORT/api/auth/check" \
    | grep -q '"authenticated":true' \
    || { echo "smoke: 登录后会话无效" >&2; return 1; }
}

start
wait_ready || {
  echo "smoke: WebUI 未就绪" >&2
  docker logs --tail 100 "$NAME" >&2 || true
  exit 1
}
login_check

[ -f "$WORK/appvar/data/dbx.db" ] || {
  echo "smoke: 数据目录里没有生成 dbx.db" >&2
  ls -la "$WORK/appvar/data" >&2 || true
  exit 1
}

# 重启后必须还能用同一个密码登录（数据落在 $WORK/appvar/data，模拟 /lzcapp/var/data）
docker restart "$NAME" >/dev/null
wait_ready || { echo "smoke: 重启后 WebUI 未恢复" >&2; docker logs --tail 100 "$NAME" >&2 || true; exit 1; }
login_check || { echo "smoke: 重启后登录状态丢失" >&2; exit 1; }

echo "smoke: DBX Web v$VERSION 启动、密码登录与数据持久化正常（镜像 $IMAGE）"
