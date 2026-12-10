#!/usr/bin/env bash
# apps/misakadanmu/smoke.sh — 用 lpk 里实际引用的官方镜像与自带 MySQL 验证端到端启动、建表与健康检查。
# 参数：$1 上游镜像仓库（可空，实际优先用 lpk manifest 里的镜像）、$2 包版本号
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }

WORK="$(mktemp -d)"
NET="misaka-smoke-net-$$"
DB_NAME="misaka-smoke-db-$$"
APP_NAME="misaka-smoke-app-$$"

cleanup() {
  docker rm -f "$APP_NAME" "$DB_NAME" >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
  rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$WORK/pkg" "$WORK/config" "$WORK/db-data"
tar -xf "$LPK" -C "$WORK/pkg"

# 从 LPK manifest 提取主服务与 mysql 镜像引用（按出现顺序）
readarray -t IMAGES < <(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$WORK/pkg/manifest.yml")
APP_IMAGE="${IMAGES[0]:-}"
DB_IMAGE="${IMAGES[1]:-}"
[ -n "$APP_IMAGE" ] || { echo "smoke: lpk manifest 里缺少 misakadanmu 镜像" >&2; exit 1; }
[ -n "$DB_IMAGE" ] || { echo "smoke: lpk manifest 里缺少 mysql 镜像" >&2; exit 1; }

# 校验 deploy_params.yml 存在且无重复 id
python3 - "$WORK/pkg/deploy_params.yml" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
ids = re.findall(r"^\s*-\s*id:\s*(\S+)", text, re.M)
required = {
    "MYSQL_ROOT_PASSWORD", "MYSQL_DATABASE", "MYSQL_USER", "MYSQL_PASSWORD",
    "DANMUAPI_DATABASE__TYPE", "DANMUAPI_DATABASE__HOST", "DANMUAPI_DATABASE__PORT",
    "DANMUAPI_DATABASE__NAME", "DANMUAPI_DATABASE__USER", "DANMUAPI_DATABASE__PASSWORD",
    "DANMUAPI_ADMIN__INITIAL_USER",
}
missing = required - set(ids)
if missing:
    raise SystemExit(f"smoke: deploy_params.yml 缺少参数: {sorted(missing)}")
if len(ids) != len(set(ids)):
    raise SystemExit(f"smoke: deploy_params.yml 存在重复 id: {ids}")
PY

# 官方仓库引用在 CI 上匿名拉取会 pull access denied（需要平台鉴权）。
# 主应用回退到同内容的上游镜像；MySQL 是发布者复制进官方仓库的公共镜像，
# 回退到官方 mysql:8（只用于冒烟，不写进 LPK）。
if ! docker pull -q "$APP_IMAGE" >/dev/null 2>&1; then
  UPSTREAM="${1:-l429609201/misaka_danmu_server}"
  TAG="${IMAGE_TAG:-v$VERSION}"
  APP_IMAGE="$UPSTREAM:$TAG"
  echo "smoke: 主应用官方引用不可匿名拉取，改用上游镜像 $APP_IMAGE" >&2
  docker pull -q "$APP_IMAGE" >/dev/null
fi
if ! docker pull -q "$DB_IMAGE" >/dev/null 2>&1; then
  DB_IMAGE="${SMOKE_MYSQL_IMAGE:-mysql:8.0}"
  echo "smoke: MySQL 官方引用不可匿名拉取，改用 $DB_IMAGE" >&2
  docker pull -q "$DB_IMAGE" >/dev/null
fi

docker network create "$NET" >/dev/null

# 启动与 manifest 一致的 MySQL 实例
docker run -d --name "$DB_NAME" --network "$NET" --network-alias mysql \
  -v "$WORK/db-data":/var/lib/mysql \
  -e MYSQL_ROOT_PASSWORD=smoke_root_pass \
  -e MYSQL_DATABASE=danmuapi \
  -e MYSQL_USER=danmuapi \
  -e MYSQL_PASSWORD=smoke_user_pass \
  -e TZ=Asia/Shanghai \
  "$DB_IMAGE" \
  --character-set-server=utf8mb4 \
  --collation-server=utf8mb4_unicode_ci \
  --binlog_expire_logs_seconds=259200 \
  --default-authentication-plugin=mysql_native_password >/dev/null

db_ok=0
for _ in $(seq 1 60); do
  if docker exec "$DB_NAME" mysqladmin ping -udanmuapi -psmoke_user_pass --silent >/dev/null 2>&1; then
    db_ok=1
    break
  fi
  [ "$(docker inspect -f '{{.State.Running}}' "$DB_NAME" 2>/dev/null || echo false)" = true ] || break
  sleep 2
done
if [ "$db_ok" != 1 ]; then
  echo "smoke: MySQL 未就绪" >&2
  docker logs --tail 100 "$DB_NAME" >&2 || true
  exit 1
fi

# 启动御坂网络弹幕服务（发布到随机本地端口，避免宿主机端口冲突）
docker run -d --name "$APP_NAME" --network "$NET" \
  -p 127.0.0.1::7768 \
  -v "$WORK/config":/app/config \
  -e TZ=Asia/Shanghai \
  -e DANMUAPI_DATABASE__TYPE=mysql \
  -e DANMUAPI_DATABASE__HOST=mysql \
  -e DANMUAPI_DATABASE__PORT=3306 \
  -e DANMUAPI_DATABASE__NAME=danmuapi \
  -e DANMUAPI_DATABASE__USER=danmuapi \
  -e DANMUAPI_DATABASE__PASSWORD=smoke_user_pass \
  -e DANMUAPI_ADMIN__INITIAL_USER=admin \
  "$APP_IMAGE" >/dev/null

HOST_PORT="$(docker port "$APP_NAME" 7768/tcp | head -1 | awk -F: '{print $NF}')"
[ -n "$HOST_PORT" ] || { echo "smoke: 无法获取容器映射端口" >&2; exit 1; }

ok=0
for _ in $(seq 1 90); do
  body="$(curl -fsS --max-time 3 "http://127.0.0.1:${HOST_PORT}/api/health" 2>/dev/null || true)"
  if printf '%s' "$body" | grep -q '"ok"'; then
    ok=1
    break
  fi
  [ "$(docker inspect -f '{{.State.Running}}' "$APP_NAME" 2>/dev/null || echo false)" = true ] || break
  sleep 2
done
if [ "$ok" != 1 ]; then
  echo "smoke: /api/health 未就绪" >&2
  docker logs --tail 100 "$APP_NAME" >&2 || true
  exit 1
fi

# 校验 WebUI 首页可访问
root_code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "http://127.0.0.1:${HOST_PORT}/" 2>/dev/null || true)"
case "$root_code" in
  200|302) ;;
  *)
    echo "smoke: WebUI 首页返回异常 HTTP $root_code" >&2
    docker logs --tail 100 "$APP_NAME" >&2 || true
    exit 1
    ;;
esac

# 校验 /app/config 持久化挂载已写入运行产物（环境变量模式下生成 config.example.yml 与 logs/）
if [ ! -d "$WORK/config/logs" ] || { [ ! -f "$WORK/config/config.yml" ] && [ ! -f "$WORK/config/config.example.yml" ]; }; then
  echo "smoke: /app/config 持久化目录未生成预期配置/日志产物" >&2
  ls -la "$WORK/config" >&2 || true
  exit 1
fi

# 校验 MySQL 中已初始化数据表
table_count="$(docker exec -e MYSQL_PWD=smoke_user_pass "$DB_NAME" mysql -N -udanmuapi \
  -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='danmuapi';" 2>/dev/null | tr -d '[:space:]' || echo 0)"
if [ "${table_count:-0}" -lt 1 ]; then
  echo "smoke: 数据库 danmuapi 未完成建表（表数量: ${table_count:-0}）" >&2
  docker logs --tail 100 "$APP_NAME" >&2 || true
  exit 1
fi

echo "smoke: 御坂网络弹幕服务 v$VERSION 就绪（/api/health=ok，WebUI HTTP $root_code，已建表 $table_count 张）"
