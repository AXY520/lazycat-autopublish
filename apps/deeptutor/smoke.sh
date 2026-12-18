#!/usr/bin/env bash
# apps/deeptutor/smoke.sh — 用 lpk 里实际引用的镜像启动主服务，验证 Web 界面可达。
# 参数：$1 上游镜像仓库（本脚本改用 lpk manifest 里的镜像，可忽略）、$2 包版本号
# sandbox-runner 保留旧包镜像引用，CI 上可能无法匿名拉取；拉不到时跳过 runner，
# 只验证主服务（runner 本身未变更）。拉得到则一并启动并接上 runner URL。
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }

WORK="$(mktemp -d)"
NAME="deeptutor-smoke-$$"
RUNNER_NAME="deeptutor-runner-smoke-$$"
cleanup() {
  docker rm -f "$NAME" "$RUNNER_NAME" >/dev/null 2>&1 || true
  rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$WORK/pkg" "$WORK/var/data/user/workspace/outputs" "$WORK/var/data/cli-apps"
chmod -R 777 "$WORK/var"
tar -xf "$LPK" -C "$WORK/pkg"
# manifest 里第一处 image 是主服务；runner 的 image 是折行写法，单独解析
IMAGE="$(sed -n 's/^[[:space:]]*image:[[:space:]]*//p' "$WORK/pkg/manifest.yml" | head -1)"
[ -n "$IMAGE" ] || { echo "smoke: lpk manifest 里没有 image:" >&2; exit 1; }
RUNNER_IMAGE="$(grep -oE 'registry\.lazycat\.cloud/[^[:space:]]*deeptutor-runner:[A-Za-z0-9._-]+' "$WORK/pkg/manifest.yml" | head -1 || true)"

# 官方仓库引用在 CI 上匿名拉取会 pull access denied，回退到同内容的上游镜像
if ! docker pull -q "$IMAGE" >/dev/null 2>&1; then
  UPSTREAM="${1:-ghcr.io/hkuds/deeptutor}"
  TAG="${IMAGE_TAG:-$VERSION}"
  IMAGE="$UPSTREAM:$TAG"
  echo "smoke: 官方仓库引用不可匿名拉取，改用上游镜像 $IMAGE" >&2
  docker pull -q "$IMAGE" >/dev/null
fi

RUNNER_ENV=()
if [ -n "$RUNNER_IMAGE" ] && timeout 120 docker pull -q "$RUNNER_IMAGE" >/dev/null 2>&1; then
  docker rm -f "$RUNNER_NAME" >/dev/null 2>&1 || true
  docker run -d --name "$RUNNER_NAME" --network host \
    -v "$WORK/var/data/user/workspace":/workspace \
    -v "$WORK/var/data/user/workspace/outputs":/workspace/outputs \
    -v "$WORK/var/data/cli-apps":/app/data/cli-apps \
    -e DEEPTUTOR_RUNNER_ALLOWED_WORKDIRS=/workspace/outputs \
    "$RUNNER_IMAGE" >/dev/null
  RUNNER_ENV=(-e DEEPTUTOR_SANDBOX_RUNNER_URL=http://127.0.0.1:8900)
  echo "smoke: sandbox-runner 已启动"
else
  echo "smoke: runner 镜像不可拉取，跳过 runner（旧包引用未变更）" >&2
fi

docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" --network host \
  -v "$WORK/var/data":/app/data \
  -v "$WORK/var/data/user/workspace":/workspace \
  -v "$WORK/pkg":/lzcapp/pkg:ro \
  -e TZ=Asia/Shanghai \
  -e DEEPTUTOR_WORKSPACE_ROOT=/workspace \
  -e DEEPTUTOR_WORKSPACE_ALLOWED_ROOTS=/workspace \
  "${RUNNER_ENV[@]}" \
  "$IMAGE" >/dev/null

ok=0
for _ in $(seq 1 90); do
  # Next.js 根路径会重定向到 /chat（HTTP 307），跟随跳转验证实际页面。
  code="$(curl -sL --max-redirs 5 -o /dev/null -w '%{http_code}' --max-time 5 http://127.0.0.1:3782/ 2>/dev/null || true)"
  case "$code" in 200|401|403) ok=1; break ;; esac
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || echo false)" = true ] || break
  sleep 2
done
if [ "$ok" != 1 ]; then
  echo "smoke: Web 界面 3782 未就绪（HTTP $code）" >&2
  docker logs --tail 120 "$NAME" >&2 || true
  exit 1
fi

echo "smoke: DeepTutor Web 界面正常（$VERSION）"
