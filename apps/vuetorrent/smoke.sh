#!/usr/bin/env bash
# apps/vuetorrent/smoke.sh — 用 lpk 内嵌的实际镜像启动容器，验证 qBittorrent + VueTorrent WebUI。
# 参数：$1 上游镜像仓库（本应用无上游镜像，为空，忽略）、$2 包版本号
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${2:?缺少版本号}"
LPK="$(ls "$APP_DIR"/*-v"$VERSION".lpk 2>/dev/null | head -1)"
[ -n "$LPK" ] || { echo "smoke: 找不到 v$VERSION 的 lpk" >&2; exit 1; }

IMAGE="vuetorrent-smoke:$VERSION"
NAME="vuetorrent-smoke-$$"
WORK="$(mktemp -d)"
cleanup() {
  docker exec "$NAME" sh -c 'rm -rf /root/.config/qBittorrent/* /root/.local/share/data/qBittorrent/* /root/Downloads/* /root/.cache/qBittorrent/*' >/dev/null 2>&1 || true
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker rmi "$IMAGE" >/dev/null 2>&1 || true
  rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$WORK/appvar/config" "$WORK/appvar/data" "$WORK/document/下载" "$WORK/cache"
tar -xf "$LPK" -C "$WORK" images

python3 - "$WORK" <<'PY'
import json, os, pathlib, sys, tarfile

work = sys.argv[1]
index = json.load(open(f"{work}/images/index.json"))
manifest_digest = index["manifests"][0]["digest"].split(":", 1)[1]
manifest = json.load(open(f"{work}/images/blobs/sha256/{manifest_digest}"))
root = os.path.join(work, "rootfs")
os.makedirs(root)
for layer in manifest["layers"]:
    digest = layer["digest"].split(":", 1)[1]
    with tarfile.open(f"{work}/images/blobs/sha256/{digest}") as tar:
        for tar_filter in ("tar", "fully_trusted"):
            try:
                tar.extractall(root, filter=tar_filter)
                break
            except TypeError:  # 旧版 python3 无 filter 参数
                tar.extractall(root)
                break
            except tarfile.FilterError:  # tar 过滤器拒绝绝对路径符号链接等，换宽松重解
                continue
whiteouts = list(pathlib.Path(root).rglob("*.wh.*"))
if whiteouts:
    sys.exit(f"smoke: 镜像含 whiteout 层（{len(whiteouts)} 个），导入逻辑需扩展")
print("smoke: rootfs 解包完成")
PY

tar -C "$WORK/rootfs" -cf "$WORK/rootfs.tar" .
docker import "$WORK/rootfs.tar" "$IMAGE" >/dev/null

docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" --network host \
  -v "$WORK/appvar/config":/root/.config/qBittorrent \
  -v "$WORK/appvar/data":/root/.local/share/data/qBittorrent \
  -v "$WORK/document/下载":/root/Downloads \
  -v "$WORK/cache":/root/.cache/qBittorrent \
  "$IMAGE" /entrypoint.sh >/dev/null

ok=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 3 http://127.0.0.1:3044/ 2>/dev/null | grep -q '<title>VueTorrent</title>'; then
    ok=1
    break
  fi
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || echo false)" = true ] || break
  sleep 2
done
if [ "$ok" != 1 ]; then
  echo "smoke: VueTorrent WebUI 未就绪（127.0.0.1:3044）" >&2
  curl -s -i --max-time 3 http://127.0.0.1:3044/ 2>/dev/null | head -20 >&2 || true
  docker logs --tail 100 "$NAME" >&2 || true
  exit 1
fi

[ -s "$WORK/appvar/config/qBittorrent.conf" ] || {
  echo "smoke: 未生成默认 qBittorrent.conf" >&2
  exit 1
}
grep -qF 'WebUI\RootFolder=/vuetorrent' "$WORK/appvar/config/qBittorrent.conf" || {
  echo "smoke: 默认配置未启用 VueTorrent RootFolder" >&2
  exit 1
}
grep -qF 'WebUI\Password_PBKDF2=' "$WORK/appvar/config/qBittorrent.conf" || {
  echo "smoke: 默认配置缺少 WebUI\Password_PBKDF2（admin/adminadmin 哈希）" >&2
  exit 1
}
python3 - "$WORK/appvar/config/qBittorrent.conf" <<'PY'
import base64, hashlib, re, sys
text = open(sys.argv[1], encoding="utf-8", errors="replace").read()
m = re.search(r'^WebUI\\Password_PBKDF2="@ByteArray\(([^:]+):([^)]+)\)"$', text, re.M)
if not m:
    sys.exit("smoke: 无法解析 WebUI\\Password_PBKDF2")
salt = base64.b64decode(m.group(1))
expected = base64.b64decode(m.group(2))
got = hashlib.pbkdf2_hmac("sha512", b"adminadmin", salt, 100000, dklen=64)
if got != expected:
    sys.exit("smoke: 默认密码哈希不是 adminadmin")
PY
logs="$(docker logs "$NAME" 2>&1 || true)"
if grep -qiE '临时密码|temporary password' <<<"$logs"; then
  echo "smoke: 仍在使用随机临时密码（Password_PBKDF2 未生效）" >&2
  exit 1
fi

VUETORRENT_VERSION="$(docker exec "$NAME" cat /vuetorrent/version.txt 2>/dev/null | tr -d '\r\n' || true)"
case "$VUETORRENT_VERSION" in
  [0-9]*.[0-9]*.[0-9]*) ;;
  *) echo "smoke: /vuetorrent/version.txt 异常: '${VUETORRENT_VERSION}'" >&2; exit 1 ;;
esac

echo "smoke: qBittorrent + VueTorrent v$VUETORRENT_VERSION WebUI 就绪（包版本 $VERSION）"
