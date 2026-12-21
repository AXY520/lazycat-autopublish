#!/usr/bin/env bash
# scripts/smoke_lib.sh — apps/*/smoke.sh 通用 HTTP 探针
#
# 用法（在 smoke.sh 里）：
#   ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
#   source "$ROOT/scripts/smoke_lib.sh"
#   HEALTH_URL="$(smoke_manifest_health_url "$WORK/pkg/manifest.yml")"
#   HEALTH_URL="${HEALTH_URL:-http://127.0.0.1:9000/api/health}"
#   smoke_wait_http_ok "$HEALTH_URL" 120 "$NAME" || { smoke_http_diagnose 9000 "$NAME"; exit 1; }
#
# 约定：
# - 健康检查地址以 LPK 内 manifest.yml 的 healthcheck 为唯一来源，避免 manifest 与 smoke 两处手写不一致。
# - 只把 200/302/401/403 当作就绪。404 = 服务已启动但路径不对，连续出现就立即失败并列出候选路径。
# - 连接失败（000/空）= 服务还没起来，继续等到超时。

# 从 manifest.yml 的 healthcheck 块里提取本地 URL（http://localhost|127.0.0.1:PORT/path）。
smoke_manifest_health_url() {
  local manifest="${1:-}"
  [ -n "$manifest" ] && [ -f "$manifest" ] || return 0
  python3 - "$manifest" <<'PY'
import re, sys
lines = open(sys.argv[1], encoding="utf-8", errors="ignore").read().splitlines()
for i, line in enumerate(lines):
    if "healthcheck:" not in line:
        continue
    for bl in lines[i:i+10]:
        m = re.search(r'http://(?:localhost|127\.0\.0\.1):\d+(?:/[^\s"\'\]]*)?', bl)
        if m:
            print(m.group(0))
            sys.exit(0)
PY
}

# 等待 URL 返回就绪状态（200/302/401/403）。
# 用法: smoke_wait_http_ok <url> [timeout_sec=120] [container_name]
smoke_wait_http_ok() {
  local url="${1:?用法: smoke_wait_http_ok <url> [timeout] [container]}"
  local timeout="${2:-120}" container="${3:-}"
  local deadline=$((SECONDS + timeout)) code="" last="" misses404=0
  while [ "$SECONDS" -lt "$deadline" ]; do
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "$url" 2>/dev/null || true)"
    case "$code" in
      200|302|401|403) return 0 ;;
      404)
        misses404=$((misses404 + 1))
        if [ "$misses404" -ge 3 ]; then
          echo "smoke: $url 连续返回 404（服务已启动，但健康检查路径可能写错）" >&2
          return 1
        fi
        ;;
      *) misses404=0 ;;
    esac
    last="$code"
    if [ -n "$container" ] && [ "$(docker inspect -f '{{.State.Running}}' "$container" 2>/dev/null || echo false)" != "true" ]; then
      echo "smoke: 容器已退出（$container）" >&2
      return 1
    fi
    sleep 2
  done
  echo "smoke: 等待 $url 超时（${timeout}s，最后 HTTP ${last:-无响应}）" >&2
  return 1
}

# 失败时探测常见健康路径，帮助定位正确端点（只打印，不改变退出码）。
# 用法: smoke_http_diagnose <port> [container_name]
smoke_http_diagnose() {
  local port="${1:?用法: smoke_http_diagnose <port> [container]}" container="${2:-}"
  local path code
  for path in /api/health /health /healthz /ping /; do
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "http://127.0.0.1:${port}${path}" 2>/dev/null || true)"
    printf 'smoke: 候选 %s -> HTTP %s\n' "$path" "${code:-无响应}" >&2
  done
  if [ -n "$container" ]; then
    docker logs --tail 40 "$container" >&2 2>/dev/null || true
  fi
}
