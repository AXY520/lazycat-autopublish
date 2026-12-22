#!/usr/bin/env bash
# apps/newsnow/smoke.sh — 用 lpk 内嵌的实际镜像启动容器，验证 NewsNow WebUI 可达。
# 参数：$1 上游镜像仓库（本应用无上游镜像，为空，忽略）、$2 包版本号
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }

IMAGE="newsnow-smoke:$VERSION"
NAME="newsnow-smoke-$$"
WORK="$(mktemp -d)"
cleanup() {
  docker exec -u 0 "$NAME" sh -c 'rm -rf /usr/app/.data/*' >/dev/null 2>&1 || true
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker rmi "$IMAGE" >/dev/null 2>&1 || true
  rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$WORK/data"
tar -xf "$LPK" -C "$WORK" images

python3 - "$WORK" <<'PY'
import json, os, shutil, sys, tarfile

work = sys.argv[1]
index = json.load(open(f"{work}/images/index.json"))
manifest_digest = index["manifests"][0]["digest"].split(":", 1)[1]
manifest = json.load(open(f"{work}/images/blobs/sha256/{manifest_digest}"))
root = os.path.join(work, "rootfs")
os.makedirs(root)

def remove_path(path):
    if os.path.isdir(path) and not os.path.islink(path):
        shutil.rmtree(path)
    elif os.path.exists(path) or os.path.islink(path):
        os.unlink(path)

for layer in manifest["layers"]:
    digest = layer["digest"].split(":", 1)[1]
    with tarfile.open(f"{work}/images/blobs/sha256/{digest}") as tar:
        members = tar.getmembers()
        regular = []
        for member in members:
            base = os.path.basename(member.name)
            parent = os.path.join(root, os.path.dirname(member.name))
            if base == ".wh..wh..opq":
                if os.path.isdir(parent):
                    for name in os.listdir(parent):
                        remove_path(os.path.join(parent, name))
            elif base.startswith(".wh."):
                remove_path(os.path.join(parent, base[4:]))
            else:
                regular.append(member)
        for tar_filter in ("tar", "fully_trusted"):
            try:
                tar.extractall(root, members=regular, filter=tar_filter)
                break
            except TypeError:  # 旧版 python3 无 filter 参数
                tar.extractall(root, members=regular)
                break
            except tarfile.FilterError:  # tar 过滤器拒绝绝对路径符号链接等，换宽松重解
                continue
print("smoke: rootfs 解包完成")
PY

tar -C "$WORK/rootfs" -cf "$WORK/rootfs.tar" .
docker import "$WORK/rootfs.tar" "$IMAGE" >/dev/null

docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" --network host \
  -w /usr/app \
  -v "$WORK/data":/usr/app/.data \
  -e HOST=0.0.0.0 -e PORT=4444 -e NODE_ENV=production \
  -e INIT_TABLE=true -e ENABLE_CACHE=true \
  "$IMAGE" node output/server/index.mjs >/dev/null

ok=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 3 http://127.0.0.1:4444/ 2>/dev/null | grep -qi 'newsnow'; then
    ok=1
    break
  fi
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || echo false)" = true ] || break
  sleep 2
done
if [ "$ok" != 1 ]; then
  echo "smoke: NewsNow WebUI 4444 未就绪" >&2
  curl -s -i --max-time 3 http://127.0.0.1:4444/ 2>/dev/null | head -20 >&2 || true
  docker logs --tail 120 "$NAME" >&2 || true
  exit 1
fi

api="$(curl -fsS --max-time 5 http://127.0.0.1:4444/api/latest 2>/dev/null || true)"
printf '%s' "$api" | grep -q '"v"' || {
  echo "smoke: NewsNow /api/latest 异常: '${api}'" >&2
  exit 1
}

echo "smoke: NewsNow WebUI 与 /api/latest 正常（$VERSION）"
