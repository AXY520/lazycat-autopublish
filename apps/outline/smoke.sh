#!/usr/bin/env bash
# apps/outline/smoke.sh — 用 lpk 里的镜像启动 outline + postgres + redis，验证数据库迁移与 /_health。
# 参数：$1 上游镜像仓库（官方仓库引用不可匿名拉取时回退使用）、$2 包版本号
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }

WORK="$(mktemp -d)"
SUFFIX="$$"
OUTLINE_NAME="outline-smoke-$SUFFIX"
REDIS_NAME="outline-redis-smoke-$SUFFIX"
PG_NAME="outline-pg-smoke-$SUFFIX"
NETWORK="outline-smoke-net-$SUFFIX"
NET_MODE="bridge"
HOST_PORT=3000
OUTLINE_IMAGE=""
REDIS_IMAGE=""
POSTGRES_IMAGE=""

cleanup() {
  docker exec -u 0 "$PG_NAME" sh -c 'rm -rf /var/lib/postgresql/data/*' >/dev/null 2>&1 || true
  docker exec -u 0 "$OUTLINE_NAME" sh -c 'rm -rf /data/outline-data/*' >/dev/null 2>&1 || true
  docker rm -f "$OUTLINE_NAME" "$REDIS_NAME" "$PG_NAME" >/dev/null 2>&1 || true
  [ -n "$NETWORK" ] && docker network rm "$NETWORK" >/dev/null 2>&1 || true
  if [ -n "$POSTGRES_IMAGE" ]; then
    docker run --rm -v "$WORK":/w --entrypoint /bin/sh "$POSTGRES_IMAGE" -c 'rm -rf /w/*' >/dev/null 2>&1 || true
  fi
  rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$WORK/pkg" "$WORK/content" "$WORK/data" "$WORK/pg" "$WORK/oldhome" "$WORK/var/data/smoke/outline"
chmod 777 "$WORK/data" "$WORK/oldhome" "$WORK/var"
tar -xf "$LPK" -C "$WORK/pkg"
[ -f "$WORK/pkg/content.tar" ] && tar -xf "$WORK/pkg/content.tar" -C "$WORK/content"

mapfile -t IMAGES < <(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$WORK/pkg/manifest.yml")
OUTLINE_IMAGE="${IMAGES[0]:?lpk manifest 缺少 outline image}"
REDIS_IMAGE="${IMAGES[1]:?lpk manifest 缺少 redis image}"
POSTGRES_IMAGE="${IMAGES[2]:?lpk manifest 缺少 postgres image}"

resolve_image() { # $1=manifest 引用 $2=上游回退镜像
  local img="$1" fallback="$2"
  if docker pull -q "$img" >/dev/null 2>&1; then
    printf '%s\n' "$img"
    return 0
  fi
  echo "smoke: 官方仓库引用不可匿名拉取，改用上游镜像 $fallback" >&2
  docker pull -q "$fallback" >/dev/null
  printf '%s\n' "$fallback"
}
OUTLINE_IMAGE="$(resolve_image "$OUTLINE_IMAGE" "${1:-outlinewiki/outline}:${IMAGE_TAG:-$VERSION}")"
REDIS_IMAGE="$(resolve_image "$REDIS_IMAGE" "redis:7.4.2")"
POSTGRES_IMAGE="$(resolve_image "$POSTGRES_IMAGE" "postgres:17.4")"

# postgres setup_script：旧数据迁移脚本存在且可幂等执行（旧 home 不存在时跳过）
docker run --rm --network none --entrypoint /bin/sh \
  -v "$WORK/content":/lzcapp/pkg/content:ro \
  -v "$WORK/oldhome":/lzcapp/run/mnt/home \
  -v "$WORK/var":/lzcapp/var \
  -e LAZYCAT_BOX_NAME=smoke \
  "$POSTGRES_IMAGE" -c 'sh /lzcapp/pkg/content/backup/backup.sh'

# CI 用自定义 bridge 网络做服务名解析；无 docker0 的盒子退回 host 网络 + 127.0.0.1
if ! docker network create "$NETWORK" >/dev/null 2>&1; then
  NETWORK=""
  NET_MODE="host"
  echo "smoke: 无法创建 docker 网络，退回 host 网络 + 127.0.0.1" >&2
else
  # bridge 模式下把 outline 3000 映射到本机随机端口，避免与 runner 上的服务冲突
  HOST_PORT=$((20000 + RANDOM % 20000))
fi

if [ "$NET_MODE" = "bridge" ]; then
  docker run -d --name "$PG_NAME" --network "$NETWORK" --network-alias postgres \
    -v "$WORK/pg":/var/lib/postgresql/data \
    -e POSTGRES_USER=user -e POSTGRES_PASSWORD=L4xGsya8oy -e POSTGRES_DB=outline \
    "$POSTGRES_IMAGE" >/dev/null
  docker run -d --name "$REDIS_NAME" --network "$NETWORK" --network-alias redis \
    "$REDIS_IMAGE" >/dev/null
else
  docker run -d --name "$PG_NAME" --network host \
    -v "$WORK/pg":/var/lib/postgresql/data \
    -e POSTGRES_USER=user -e POSTGRES_PASSWORD=L4xGsya8oy -e POSTGRES_DB=outline \
    "$POSTGRES_IMAGE" >/dev/null
  docker run -d --name "$REDIS_NAME" --network host \
    "$REDIS_IMAGE" >/dev/null
fi

pg_ok=0
for _ in $(seq 1 60); do
  if docker exec "$PG_NAME" pg_isready -d outline -U user >/dev/null 2>&1; then
    pg_ok=1
    break
  fi
  sleep 2
done
[ "$pg_ok" = 1 ] || { echo "smoke: postgres 未就绪" >&2; docker logs --tail 80 "$PG_NAME" >&2 || true; exit 1; }

redis_ok=0
for _ in $(seq 1 30); do
  if [ "$(docker exec "$REDIS_NAME" redis-cli ping 2>/dev/null || true)" = "PONG" ]; then
    redis_ok=1
    break
  fi
  sleep 1
done
[ "$redis_ok" = 1 ] || { echo "smoke: redis 未就绪" >&2; docker logs --tail 80 "$REDIS_NAME" >&2 || true; exit 1; }

# 从 lpk manifest 读取 outline 环境变量并替换平台模板变量/本地地址
python3 - "$WORK/pkg/manifest.yml" "$WORK/outline.env" "$NET_MODE" "$HOST_PORT" <<'PY'
import re
import sys

lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
host_mode = sys.argv[3] == "host"
host_port = sys.argv[4]
env = []
in_outline = False
in_env = False
i = 0
while i < len(lines):
    line = lines[i]
    if line == "  outline:":
        in_outline = True
        i += 1
        continue
    if in_outline and line.startswith("  ") and not line.startswith("    "):
        break
    if in_outline and line == "    environment:":
        in_env = True
        i += 1
        continue
    if in_env:
        m = re.match(r"^      - (.*)$", line)
        if m:
            val = m.group(1).strip()
            i += 1
            if val in (">-", "|", ">", "|-"):
                parts = []
                while i < len(lines) and (not lines[i].strip() or lines[i].startswith("        ")):
                    if lines[i].strip():
                        parts.append(lines[i].strip())
                    i += 1
                env.append(" ".join(parts))
                continue
            env.append(val)
            continue
        if not line.strip():
            i += 1
            continue
        break
    i += 1
if not env:
    raise SystemExit("smoke: 无法从 manifest.yml 解析 outline 环境变量")

subs = {
    "${LAZYCAT_AUTH_OIDC_CLIENT_ID}": "smoke-client",
    "${LAZYCAT_AUTH_OIDC_CLIENT_SECRET}": "smoke-secret",
    "${LAZYCAT_AUTH_OIDC_AUTH_URI}": "http://127.0.0.1:1/auth",
    "${LAZYCAT_AUTH_OIDC_TOKEN_URI}": "http://127.0.0.1:1/token",
    "${LAZYCAT_AUTH_OIDC_USERINFO_URI}": "http://127.0.0.1:1/userinfo",
}
out = []
for item in env:
    key, _, val = item.partition("=")
    for k, v in subs.items():
        val = val.replace(k, v)
    if key == "URL":
        val = f"http://127.0.0.1:{host_port}"
    elif key == "FORCE_HTTPS":
        val = "false"
    elif key == "ENABLE_UPDATES":
        val = "false"
    elif key == "WEB_CONCURRENCY":
        val = "2"
    elif key == "DATABASE_URL" and host_mode:
        val = "postgres://user:L4xGsya8oy@127.0.0.1:5432/outline"
    elif key == "REDIS_URL" and host_mode:
        val = "redis://127.0.0.1:6379"
    if "${" in val:
        raise SystemExit(f"smoke: 未渲染的模板变量: {key}={val}")
    out.append(f"{key}={val}")
open(sys.argv[2], "w", encoding="utf-8").write("\n".join(out) + "\n")
PY

docker rm -f "$OUTLINE_NAME" >/dev/null 2>&1 || true
if [ "$NET_MODE" = "bridge" ]; then
  docker run -d --name "$OUTLINE_NAME" --network "$NETWORK" \
    -p "127.0.0.1:${HOST_PORT}:3000" \
    -v "$WORK/data":/data/outline-data \
    --env-file "$WORK/outline.env" \
    "$OUTLINE_IMAGE" >/dev/null
else
  docker run -d --name "$OUTLINE_NAME" --network host \
    -v "$WORK/data":/data/outline-data \
    --env-file "$WORK/outline.env" \
    "$OUTLINE_IMAGE" >/dev/null
fi

ok=0
body=""
for _ in $(seq 1 90); do
  body="$(curl -s --max-time 3 "http://127.0.0.1:${HOST_PORT}/_health" 2>/dev/null || true)"
  if [ "$body" = "OK" ]; then
    ok=1
    break
  fi
  [ "$(docker inspect -f '{{.State.Running}}' "$OUTLINE_NAME" 2>/dev/null || echo false)" = true ] || break
  sleep 2
done
if [ "$ok" != 1 ]; then
  echo "smoke: Outline /_health 未就绪（返回 '${body}'）" >&2
  curl -s -i --max-time 3 "http://127.0.0.1:${HOST_PORT}/_health" 2>/dev/null | head -20 >&2 || true
  docker logs --tail 150 "$OUTLINE_NAME" >&2 || true
  exit 1
fi

code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "http://127.0.0.1:${HOST_PORT}/" 2>/dev/null || true)"
case "$code" in
  200|302|401|403) ;;
  *) echo "smoke: Outline 首页返回异常 HTTP $code" >&2; exit 1 ;;
esac

tables="$(docker exec "$PG_NAME" psql -U user -d outline -tAc \
  "select count(*) from information_schema.tables where table_schema='public'" 2>/dev/null | tr -d '[:space:]' || true)"
[ "${tables:-0}" -gt 0 ] || {
  echo "smoke: Outline 未完成数据库迁移（public 表数量 ${tables:-0}）" >&2
  exit 1
}

echo "smoke: Outline /_health OK，数据库迁移完成（$tables 张表，$VERSION）"
