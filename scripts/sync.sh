#!/usr/bin/env bash
# 懒猫应用商店自动同步发布（多应用合集版，应用配置在 apps/<应用名>/app.env）。
#
#   scripts/sync.sh <应用名>            常规：检测上游 release → 构建 → 冒烟 → GitHub Release
#                                       → 发布商店 → 落状态 + 刷新 README
#   FORCE=1  scripts/sync.sh <应用名>    已见过最新版也强制重走发布流程（补发）
#   DRY_RUN=1 scripts/sync.sh <应用名>   到构建+lint+冒烟为止：不登录、不上传 Release、不发布、
#                                       不落状态，结束后还原工作区（本地演练用）
#
# 应用目录约定：
#   apps/<应用名>/app.env     bash 片段：UPSTREAM_REPO / PKG_ID 必填，IMAGE_REPO、
#                            MARKER_*、GATE_COMPONENT、LANG_MARKER_* 可选
#   apps/<应用名>/packaging/  lzc-build.yml / lzc-manifest.yml / package.yml / content / resources
#   apps/<应用名>/state.json  lastSeenTag / publishedVersion
#   apps/<应用名>/smoke.sh    可选冒烟脚本，参数：镜像引用（IMAGE_REPO 非空时才调用）、版本号
#
# 依赖: curl、python3、docker、git、lzc-cli（npm i -g @lazycatcloud/lzc-cli）、
#       gh（上传 GitHub Release；CI 自带，本地发布需 GH_TOKEN）
# 凭据: GITHUB_TOKEN（可选，API 限速兜底）、LAZYCAT_APPSTORE_USER / _PASS
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:-}"
APP_DIR="$ROOT/apps/$APP"

log() { printf '\033[1;34m[sync]\033[0m %s\n' "$*" >&2; }
# 对上游临时故障退避重试（指数间隔）。用法: retry_cmd <次数> <首次间隔秒> <命令...>
retry_cmd() {
  local attempts="$1" delay="$2"
  shift 2
  local i=1
  while :; do
    if "$@"; then return 0; fi
    if [ "$i" -ge "$attempts" ]; then return 1; fi
    log "失败（第 $i 次），${delay}s 后重试：$1"
    sleep "$delay"
    i=$((i + 1))
    delay=$((delay * 2))
  done
}
result() { log "RESULT: $*"; }
die() { log "失败: $*"; result "失败：$*"; exit 1; }

# 推送提交；远端被其他 workflow 更新时 rebase 后重试。
push_commits() {
  local i branch
  branch="$(git -C "$ROOT" rev-parse --abbrev-ref HEAD)"
  for i in 1 2 3; do
    if git -C "$ROOT" push -q; then return 0; fi
    if [ "$i" -lt 3 ]; then
      log "推送失败（第 $i 次），rebase 远端后重试"
      git -C "$ROOT" pull --rebase --autostash -q origin "$branch" || true
      sleep $((i * 3))
    fi
  done
  return 1
}

[ -n "$APP" ] || die "用法: scripts/sync.sh <应用名>"
[ -f "$APP_DIR/app.env" ] || die "apps/$APP/app.env 不存在"
# shellcheck source=/dev/null
source "$APP_DIR/app.env"
: "${UPSTREAM_REPO:?app.env 未定义 UPSTREAM_REPO}"
: "${PKG_ID:?app.env 未定义 PKG_ID}"
STATE="$APP_DIR/state.json"
[ -f "$STATE" ] || die "缺少 $STATE（参照 README 初始化）"
FORCE="${FORCE:-0}"
DRY_RUN="${DRY_RUN:-0}"
# IMAGE_MODE=registry（默认推荐）把镜像复制到懒猫官方仓库、lpk 只引用；
# IMAGE_MODE=embed 把镜像层内嵌进 lpk（体积大，且依赖构建机 docker 导出可靠）。
IMAGE_MODE="${IMAGE_MODE:-registry}"
# 版本来源：github（默认，读 releases/latest）或 dockerhub（读镜像仓库 tags，
# 适合上游不发 GitHub Release、只由 CI 构建 Docker 镜像的项目，如 danmu_api）。
RELEASE_SOURCE="${RELEASE_SOURCE:-github}"
DOCKERHUB_REPO="${DOCKERHUB_REPO:-${IMAGE_REPO:-}}"
REPO_SLUG="${GITHUB_REPOSITORY:-}"
if [ -z "$REPO_SLUG" ]; then
  REPO_SLUG="$(git -C "$ROOT" remote get-url origin 2>/dev/null \
    | sed -E 's#.*github\.com[:/]([^/]+/[^/.]+)(\.git)?$#\1#' || true)"
fi
REPO_SLUG="${REPO_SLUG:-AXY520/lazycat-autopublish}"
# 商店登录态：一次 workflow run 只显式登录一次，后续 app 复用 token 与 marker。
# GitHub runner 是临时的，但同一 job 内 RUNNER_TEMP/GITHUB_RUN_ID 固定，marker 可跨
# 多次 sync.sh 调用；本地运行落在 /tmp/lzc-store-login-local.ok。
STORE_LOGIN_MARKER="${STORE_LOGIN_MARKER:-${RUNNER_TEMP:-/tmp}/lzc-store-login-${GITHUB_RUN_ID:-local}.ok}"
LOGGED_IN=0
ensure_store_login() {
  [ "$LOGGED_IN" = 1 ] && return 0
  if [ "${LAZYCAT_LOGGED_IN:-0}" = 1 ] || [ -f "$STORE_LOGIN_MARKER" ]; then
    log "复用本轮商店登录态（$STORE_LOGIN_MARKER）"
    LOGGED_IN=1
    return 0
  fi
  # 跨轮复用：workflow 从加密缓存恢复 box-config.json 到 ~/.config/lazycat/，
  # 先用 my-images 校验 token 是否还有效，有效直接复用，失效才走账号密码登录。
  if [ -s "$HOME/.config/lazycat/box-config.json" ] && \
     timeout 30 lzc-cli appstore my-images >/dev/null 2>&1; then
    log "复用已保存的商店 token（校验有效）"
    LOGGED_IN=1
    : > "$STORE_LOGIN_MARKER" 2>/dev/null || true
    return 0
  fi
  if [ -z "${LAZYCAT_APPSTORE_USER:-}" ] || [ -z "${LAZYCAT_APPSTORE_PASS:-}" ]; then
    # 本地已手动 lzc-cli appstore login 时，直接用已有 token，不要求再传账号密码
    if [ -s "$HOME/.config/lazycat/box-config.json" ]; then
      log "未提供商店账号，复用 lzc-cli 已有登录态"
      LOGGED_IN=1
      : > "$STORE_LOGIN_MARKER" 2>/dev/null || true
      return 0
    fi
    log "缺少 LAZYCAT_APPSTORE_USER / LAZYCAT_APPSTORE_PASS，且本地没有 lzc-cli 登录态"
    return 1
  fi
  log "登录商店账号（本轮首次，后续应用复用）"
  retry_cmd 3 15 lzc-cli appstore login -u "$LAZYCAT_APPSTORE_USER" -p "$LAZYCAT_APPSTORE_PASS"     || return 1
  LOGGED_IN=1
  : > "$STORE_LOGIN_MARKER" 2>/dev/null || true
  return 0
}

# DRY_RUN：不论成功还是中途失败，退出时都还原脚本改动的文件。
# 用临时备份而不是 git checkout，未跟踪的新应用（如刚接入的 apps/<app>/）也能还原。
DRY_RUN_BACKUP=""
prepare_dry_run_backup() {
  [ "$DRY_RUN" = "1" ] || return 0
  DRY_RUN_BACKUP="$(mktemp -d)"
  cp -a "$STATE" "$DRY_RUN_BACKUP/state.json"
  if [ -d "$APP_DIR/packaging" ]; then
    cp -a "$APP_DIR/packaging" "$DRY_RUN_BACKUP/packaging"
  fi
}
restore_dry_run() {
  [ "$DRY_RUN" = "1" ] || return 0
  if [ -n "${DRY_RUN_BACKUP:-}" ] && [ -d "$DRY_RUN_BACKUP" ]; then
    cp -a "$DRY_RUN_BACKUP/state.json" "$STATE" 2>/dev/null || true
    if [ -d "$DRY_RUN_BACKUP/packaging" ]; then
      rm -rf "$APP_DIR/packaging"
      cp -a "$DRY_RUN_BACKUP/packaging" "$APP_DIR/packaging"
    fi
    rm -rf "$DRY_RUN_BACKUP"
  fi
  rm -f "$APP_DIR/.version"
}
trap restore_dry_run EXIT
prepare_dry_run_backup

# 导出给 plan.py 的 release 解析配置
export MARKER_BEGIN="${MARKER_BEGIN:-}"
export GATE_COMPONENT="${GATE_COMPONENT:-}"
export TAG_PREFIX="${TAG_PREFIX:-}"
export LANG_MARKER_ZH="${LANG_MARKER_ZH:-}"
export CHANGELOG_START="${CHANGELOG_START:-}"
export LANG_MARKER_EN="${LANG_MARKER_EN:-}"

RELEASE_JSON="$(mktemp)"

# ── 1. 上游最新稳定 release ──
if [ "$RELEASE_SOURCE" = "dockerhub" ]; then
  log "查询 Docker Hub $DOCKERHUB_REPO 最新版本 tag"
else
  log "查询 $UPSTREAM_REPO 最新 release"
fi
API_URL="https://api.github.com/repos/$UPSTREAM_REPO/releases/latest"
fetch_release() {
  local auth=()
  [ -n "${GITHUB_TOKEN:-}" ] && auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
  if curl -fsS --retry 2 --retry-all-errors --retry-delay 2 "${auth[@]}" \
    -H "Accept: application/vnd.github+json" -o "$RELEASE_JSON" "$API_URL"; then
    return 0
  fi
  # 本地网络兜底：部分路由器把 GitHub 域名改写到加速/假 IP，偶发黑洞；
  # 用公共 DNS 拿真实 IP 直连（CI 网络干净，不会走到这一步）。
  if command -v dig >/dev/null 2>&1; then
    local ip
    ip="$(dig +short +time=3 +tries=1 api.github.com @223.5.5.5 2>/dev/null | grep -E '^[0-9]+\.' | tail -1 || true)"
    if [ -n "$ip" ]; then
      curl -fsS --retry 3 --retry-all-errors --retry-delay 2 "${auth[@]}" \
        -H "Accept: application/vnd.github+json" \
        --resolve "api.github.com:443:$ip" -o "$RELEASE_JSON" "$API_URL" && return 0
    fi
  fi
  return 1
}

fetch_release_dockerhub() {
  local repo="$DOCKERHUB_REPO"
  [ -n "$repo" ] || die "RELEASE_SOURCE=dockerhub 但未配置 DOCKERHUB_REPO/IMAGE_REPO"
  python3 - "$repo" "${DOCKERHUB_TAG_REGEX:-}" > "$RELEASE_JSON" <<'PY'
import json, re, sys, urllib.request
repo = sys.argv[1]
custom_pattern = sys.argv[2] if len(sys.argv) > 2 else ""
pattern = custom_pattern or r"\d+\.\d+\.\d+"
url = f"https://hub.docker.com/v2/repositories/{repo}/tags?page_size=100&ordering=last_updated"
tags = [t["name"] for t in json.load(urllib.request.urlopen(url, timeout=20)).get("results", [])]
tags = [t for t in tags if re.fullmatch(pattern, t)]
if not tags:
    raise SystemExit(f"Docker Hub {repo} 没有匹配 {pattern} 的版本 tag")
if custom_pattern:
    # 自定义格式（如 SearXNG 日期+提交）按 Docker Hub API 的 last_updated 倒序取最新
    version = tags[0]
else:
    version = max(tags, key=lambda t: tuple(int(x) for x in t.split(".")))
json.dump({"tag_name": "v" + version, "body": "", "draft": False,
           "prerelease": False}, sys.stdout)
PY
}

if [ "$RELEASE_SOURCE" = "dockerhub" ]; then
  fetch_release_dockerhub || die "Docker Hub tags 请求失败"
else
  fetch_release || die "GitHub API 请求失败"
fi

# ── 2. 计划 ──
PLAN="$(python3 "$ROOT/scripts/plan.py" "$STATE" "$RELEASE_JSON" "$FORCE")" || die "计划解析失败"
plan_get() {
  printf '%s\n' "$PLAN" | awk -F= -v k="$1" '$1==k{sub(/^[^=]*=/,""); print; exit}'
}
ACTION="$(plan_get action)"
TAG="$(plan_get tag)"
VERSION="$(plan_get version)"
[ -n "$VERSION" ] || VERSION="${TAG#v}"

case "$ACTION" in
skip) result "无有效稳定 release"; exit 0 ;;
uptodate)
  log "商店已是最新（lastSeen=$TAG），无动作"
  result "已是最新（$TAG）"
  exit 0
  ;;
seen_only)
  log "$TAG 不含门控组件变更，只记录状态不发布"
  python3 - "$STATE" "$TAG" <<'PY'
import json, sys
p, t = sys.argv[1], sys.argv[2]
s = json.load(open(p))
s["lastSeenTag"] = t
s["lastAction"] = "seen-only"
json.dump(s, open(p, "w"), ensure_ascii=False, indent=2)
open(p, "a").write("\n")
PY
  result "$TAG 无组件变更，跳过"
  if [ "$DRY_RUN" = "1" ]; then exit 0; fi
  git -C "$ROOT" add "$STATE"
  git -C "$ROOT" -c user.name="github-actions[bot]" \
    -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
    commit -q -m "chore($APP): 跳过 $TAG（无门控组件变更）"
  push_commits || die "状态推送失败"
  exit 0
  ;;
publish) ;;
*) die "未知计划 $ACTION" ;;
esac

# 包版本默认跟上游版本一致；PKG_VERSION_FROM_STATE=1 时按已发布版本 patch+1，
# 用于上游版本号与商店包版本解耦的应用（如 qbittorrent 上游 5.3.x、商店已是 5.4.x）。
PKG_VERSION="$VERSION"
if [ "${PKG_VERSION_FROM_STATE:-0}" = "1" ]; then
  PKG_VERSION="$(python3 - "$STATE" <<'PY'
import json, re, sys
state = json.load(open(sys.argv[1]))
base = str(state.get("publishedVersion") or "")
m = re.match(r"(\d+)\.(\d+)\.(\d+)", base)
if not m:
    raise SystemExit(f"PKG_VERSION_FROM_STATE=1 但 state.json 的 publishedVersion 无法解析: {base!r}")
print(f"{m.group(1)}.{m.group(2)}.{int(m.group(3)) + 1}")
PY
)" || die "包版本计算失败"
  log "包版本 $PKG_VERSION（上游 $VERSION，已发布版本递增）"
fi

# 商店要求三段 semver；上游 tag 只有 x.y 时补 .0（如 ntopng 7.0 → 7.0.0）。
case "$PKG_VERSION" in
  *.*.*) ;;
  *.*) PKG_VERSION="$PKG_VERSION.0" ;;
esac

# 镜像 tag 默认等于上游版本；IMAGE_TAG_PREFIX=v 用于镜像 tag 带 v 前缀的应用。
# app.env 可用 IMAGE_TAG=latest 直接覆盖（上游只发布 latest、没有版本号 tag 时）。
IMAGE_TAG="${IMAGE_TAG:-${IMAGE_TAG_PREFIX:-}${VERSION}}"

# 发布前防降级：新包版本不得低于商店当前版本（查询失败时放行，不阻塞流水线）。
guard_store_version() {
  [ "${SKIP_STORE_PUBLISH:-0}" = "1" ] && return 0
  [ "$DRY_RUN" = "1" ] && return 0
  local msg rc=0
  msg="$(python3 - "$PKG_ID" "$PKG_VERSION" <<'PY'
import re, sys, urllib.request
pkg, new = sys.argv[1:3]
try:
    req = urllib.request.Request(
        f"https://lazycat.cloud/appstore/detail/{pkg}",
        headers={"User-Agent": "lazycat-autopublish sync"},
    )
    with urllib.request.urlopen(req, timeout=20) as resp:
        html = resp.read().decode("utf-8", "replace")
    m = re.search(r'最新版本</p><p class="value">([^<]+)</p>', html)
    if not m:
        raise SystemExit(0)
    store = m.group(1).strip()
    if store in ("", "-", "--"):
        raise SystemExit(0)
    def key(v):
        core = v.strip().lstrip("vV").split("-")[0].split("+")[0]
        return tuple(int(x) for x in re.findall(r"\d+", core)) or (0,)
    if key(new) < key(store):
        print(f"新包版本 {new} 低于商店当前版本 {store}")
        raise SystemExit(2)
except SystemExit:
    raise
except Exception:
    raise SystemExit(0)
PY
)" || rc=$?
  if [ "$rc" = 2 ]; then
    die "$msg（如确需降级，请先手动处理商店版本）"
  fi
  return 0
}
guard_store_version

# ── 3. 镜像：校验存在（并作为冒烟对象） ──
copy_registry_image() {
  local source="$1" output ref i cached
  cached="$(python3 -c 'import json,sys
try: print(json.load(open(sys.argv[1])).get("copiedImages",{}).get(sys.argv[2],""))
except Exception: print("")' "$STATE" "$source")"
  if [ -n "$cached" ]; then
    log "镜像已复制过，复用官方引用：$source -> $cached"
    printf '%s\n' "$cached"
    return 0
  fi
  log "复制镜像到懒猫官方仓库：$source"
  for i in 1 2 3 4; do
    if output="$(lzc-cli appstore copy-image "$source" --arch amd64 --trace-level quiet 2>&1)"; then
      ref="$(grep -xE 'registry\.lazycat\.cloud/[A-Za-z0-9._/-]+:[A-Za-z0-9._-]+' <<< "$output" | tail -1 || true)"
      if [ -n "$ref" ]; then
        log "官方镜像引用：$ref"
        python3 -c 'import json,sys
p,src,ref=sys.argv[1:4]
s=json.load(open(p)); s.setdefault("copiedImages",{})[src]=ref
json.dump(s,open(p,"w"),ensure_ascii=False,indent=2); open(p,"a").write("\n")' "$STATE" "$source" "$ref"
        printf '%s\n' "$ref"
        return 0
      fi
    fi
    printf '%s\n' "$output" | tail -5 >&2
    [ "$i" -lt 4 ] || break
    log "copy-image 未返回地址（第 $i 次），$((i * 20))s 后重试"
    sleep $((i * 20))
  done
  return 1
}

if [ -n "${REGISTRY_IMAGES[*]:-}" ]; then
  [ "$IMAGE_MODE" = registry ] && [ -z "${IMAGE_REPO:-}" ] \
    || die "REGISTRY_IMAGES 需要 registry 模式，且不能同时设置 IMAGE_REPO"
  if [ "$DRY_RUN" != 1 ]; then
    ensure_store_login || die "商店登录失败"
  fi
  declare -A copied_images=()
  service_refs=()
  for entry in "${REGISTRY_IMAGES[@]}"; do
    service="${entry%%=*}"
    source_image="${entry#*=}"
    source_image="${source_image//\{tag\}/$IMAGE_TAG}"
    if [ -z "${copied_images[$source_image]:-}" ]; then
      log "拉取 $source_image"
      docker pull -q --platform linux/amd64 "$source_image" >/dev/null \
        || die "镜像 $source_image 拉取失败"
      image_ref="$source_image"
      if [ "$DRY_RUN" != 1 ]; then
        digest_ref="$(docker image inspect --format '{{index .RepoDigests 0}}' "$source_image")" \
          || die "无法读取 $source_image 的镜像摘要"
        # Resolve a multi-platform index to its amd64 manifest before asking the store to copy it.
        amd64_digest="$(docker buildx imagetools inspect --raw "$digest_ref" | jq -er '
          if has("manifests") then
            [.manifests[] | select(.platform.os == "linux" and .platform.architecture == "amd64") | .digest]
            | select(length == 1) | .[0]
          else "" end
        ')" || die "无法确定 $source_image 的 amd64 镜像摘要"
        if [ -n "$amd64_digest" ]; then
          digest_ref="${digest_ref%@*}@$amd64_digest"
        fi
        image_ref="$(copy_registry_image "$digest_ref")" || die "镜像 $source_image 复制失败"
      fi
      copied_images["$source_image"]="$image_ref"
    fi
    service_refs+=("$service=${copied_images[$source_image]}")
  done
  if [ "$DRY_RUN" = 1 ]; then
    log "DRY_RUN：跳过 copy-image，沿用 manifest 里已有的镜像引用"
  else
    python3 - "$APP_DIR/packaging/lzc-manifest.yml" "${service_refs[@]}" <<'PY'
import pathlib, re, sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
for entry in sys.argv[2:]:
    service, ref = entry.split("=", 1)
    pattern = rf"(^  {re.escape(service)}:\n(?:^ {{4,}}[^\n]*\n)*?^    image:[ \t]*)\S+[ \t]*$"
    text, matches = re.subn(pattern, lambda match: match[1] + ref, text, flags=re.M)
    if matches != 1:
        raise SystemExit(f"lzc-manifest.yml 中应有一个 {service}.image，实际找到 {matches} 个")
path.write_text(text)
PY
  fi
fi

if [ -n "${IMAGE_REPO:-}" ]; then
  log "拉取 $IMAGE_REPO:$IMAGE_TAG"
  docker pull -q "$IMAGE_REPO:$IMAGE_TAG" >/dev/null \
    || die "镜像 $IMAGE_REPO:$IMAGE_TAG 拉取失败（上游 docker 构建未完成？）"
fi

# ── 3b. registry 模式：把镜像复制进懒猫官方仓库，lpk 只引用 ──
# 内嵌模式（embed）依赖构建机 `docker save` 的层完整性：GitHub runner 的
# docker 28 + BuildKit 曾稳定导出被截断的层，盒子上 `image load` 报
# `unexpected EOF`，安装失败。registry 模式完全绕开这条链路，且 lpk 从
# 62MB 降到 1MB（商店官方推荐做法）。
if [ -n "${IMAGE_REPO:-}" ] && [ "$IMAGE_MODE" = "registry" ]; then
  if [ "$DRY_RUN" = "1" ]; then
    log "DRY_RUN：跳过 copy-image，沿用 manifest 里已有的镜像引用"
  else
    ensure_store_login || die "商店登录失败"
    IMAGE_REF="$(copy_registry_image "$IMAGE_REPO:$IMAGE_TAG")" \
      || die "copy-image 未返回官方仓库地址（镜像是否公网可拉取 / 商店网关是否可用？）"
    python3 - "$APP_DIR/packaging/lzc-manifest.yml" "$IMAGE_REF" <<'PY'
import re, sys
path, ref = sys.argv[1], sys.argv[2]
text = open(path).read()
new, n = re.subn(r"^(\s*image:\s*)\S+\s*$", lambda m: m.group(1) + ref, text, count=1, flags=re.M)
if n != 1:
    raise SystemExit(f"lzc-manifest.yml 里找不到 image: 行，无法写入镜像引用")
open(path, "w").write(new)
PY
  fi
fi

# ── 3c. embed 模式：构建前预物化镜像层（降低 docker save 截断概率） ──
if [ -n "${IMAGE_REPO:-}" ] && [ "$IMAGE_MODE" = "embed" ]; then
  log "预物化镜像层（docker save → /dev/null）"
  docker image save "$IMAGE_REPO:$IMAGE_TAG" > /dev/null || die "镜像层读取失败（存储异常）"
fi

# ── 4. 版本落盘 ──
log "更新 apps/$APP/packaging 配置到 $PKG_VERSION（上游 $VERSION）"
sed -i -E "s/^version: .*/version: $PKG_VERSION/" "$APP_DIR/packaging/package.yml"
if [ -n "${IMAGE_REPO:-}" ] && [ "$IMAGE_MODE" = "embed" ]; then
  sed -i -E "s#FROM $IMAGE_REPO:[^[:space:]]*#FROM $IMAGE_REPO:$IMAGE_TAG#" "$APP_DIR/packaging/lzc-build.yml"
fi
grep -q "^version: $PKG_VERSION" "$APP_DIR/packaging/package.yml" || die "package.yml 版本写入失败"

# ── 4b. 应用自有发布前钩子（如 ipadown 跟随上游二进制 → 自身 patch 版本+1）──
if [ -f "$APP_DIR/pre-build.sh" ]; then
  log "执行 $APP/pre-build.sh（上游 $TAG）"
  UPSTREAM_TAG="$TAG" UPSTREAM_VERSION="$VERSION" IMAGE_TAG="$IMAGE_TAG" APP_DIR="$APP_DIR" RELEASE_JSON="$RELEASE_JSON" \
    bash "$APP_DIR/pre-build.sh" || die "pre-build 钩子失败"
  PKG_VERSION="$(cat "$APP_DIR/.version" 2>/dev/null || true)"
  [ -n "$PKG_VERSION" ] || die "pre-build 未写出 $APP_DIR/.version"
  log "应用版本 $PKG_VERSION（上游 $TAG）"
fi

# ── 5. 构建 + lint + 内嵌镜像完整性校验 ──
build_lpk() {
  cd "$APP_DIR/packaging"
  lzc-cli project build -o "$APP_DIR/$PKG_ID-v$PKG_VERSION.lpk"
}

log "lzc-cli 构建 lpk（builder: local）"
build_lpk || die "lpk 构建失败"
LPK="$APP_DIR/$PKG_ID-v$PKG_VERSION.lpk"
lzc-cli lpk lint "$LPK" || die "lpk lint 未通过（商店上架要求检查）"

# `lpk lint` 不检查内嵌镜像层是否完整；截断的层会让商店安装直接失败
# （盒子上 docker image load 报 unexpected EOF），必须自己把关。
if ! python3 "$ROOT/scripts/verify_lpk.py" "$LPK"; then
  log "内嵌镜像校验失败，重新构建一次（排除偶发截断）"
  build_lpk || die "lpk 重新构建失败"
  lzc-cli lpk lint "$LPK" >/dev/null || die "lpk lint 未通过（重试）"
  python3 "$ROOT/scripts/verify_lpk.py" "$LPK" || {
    log "诊断：docker $(docker version --format '{{.Server.Version}}' 2>/dev/null || echo '?')"
    docker info 2>/dev/null | grep -iE "storage driver|snapshotter" | head -3 >&2 || true
    die "内嵌镜像两次构建均损坏，已中止发布（不把坏包推给商店）"
  }
fi

# ── 6. 冒烟（apps/<应用名>/smoke.sh，可选；无上游镜像的应用传空镜像名） ──
if [ -f "$APP_DIR/smoke.sh" ]; then
  log "冒烟检查 $APP v$PKG_VERSION"
  DRY_RUN="$DRY_RUN" IMAGE_TAG="$IMAGE_TAG" bash "$APP_DIR/smoke.sh" "${IMAGE_REPO:-}" "$PKG_VERSION" || die "冒烟未通过"
  log "冒烟通过"
fi

# ── 7. DRY_RUN 到此为止 ──
if [ "$DRY_RUN" = "1" ]; then
  log "DRY_RUN：不发布"
  exit 0
fi

# ── 7b. 每个构建好的 LPK 都留档到 GitHub Release ──
# 商店审核可能延迟/失败，Release 是用户拿到 LPK 的另一条稳定通道；
# 先上传 Release 再提交商店，保证不会出现「商店有包、仓库没包」。
RELEASED_TAG=""
LPK_SHA256=""
LPK_SIZE=""
if [ -n "${GH_TOKEN:-${GITHUB_TOKEN:-}}" ] && command -v gh >/dev/null 2>&1; then
  CH_ZH="$(plan_get changelog_zh)"
  release_tag="$APP-v$PKG_VERSION"
  REL_NOTES="$(mktemp)"
  {
    cat "$CH_ZH" 2>/dev/null || true
    echo
    if [ "$RELEASE_SOURCE" = "dockerhub" ]; then
      echo "镜像：https://hub.docker.com/r/$DOCKERHUB_REPO"
    else
      echo "上游 release：https://github.com/$UPSTREAM_REPO/releases/tag/$TAG"
    fi
  } > "$REL_NOTES"
  log "上传 LPK 到 GitHub Release：$release_tag"
  if gh release view "$release_tag" --repo "$REPO_SLUG" >/dev/null 2>&1; then
    gh release upload "$release_tag" "$LPK" --repo "$REPO_SLUG" --clobber >/dev/null \
      || die "LPK 上传 GitHub Release 失败（$release_tag）"
    gh release edit "$release_tag" --repo "$REPO_SLUG" \
      --title "$APP $PKG_VERSION（上游 $TAG）" --notes-file "$REL_NOTES" >/dev/null \
      || die "GitHub Release 更新说明失败（$release_tag）"
  else
    gh release create "$release_tag" "$LPK" --repo "$REPO_SLUG" --latest=false \
      --title "$APP $PKG_VERSION（上游 $TAG）" --notes-file "$REL_NOTES" >/dev/null \
      || die "GitHub Release 创建失败（$release_tag）"
  fi
  gh release view "$release_tag" --repo "$REPO_SLUG" --json url --jq .url 2>/dev/null \
    | sed 's/^/[sync] Release: /' >&2 || true
  RELEASED_TAG="$release_tag"
  LPK_SHA256="$(sha256sum "$LPK" | awk '{print $1}')"
  LPK_SIZE="$(stat -c %s "$LPK")"
else
  log "未配置 GH_TOKEN/GITHUB_TOKEN 或缺少 gh：跳过 GitHub Release 上传"
fi

if [ "${SKIP_STORE_PUBLISH:-0}" = "1" ] && [ -z "$RELEASED_TAG" ]; then
  die "SKIP_STORE_PUBLISH=1 但 LPK 没有上传到 GitHub Release（缺少 GH_TOKEN/gh）"
fi

# ── 8. 发布 ──
LAST_ACTION="publish"
if [ "${SKIP_STORE_PUBLISH:-0}" = "1" ]; then
  log "SKIP_STORE_PUBLISH=1：跳过商店提交（LPK 已留档 GitHub Release）"
  LAST_ACTION="release-only"
else
  log "发布 $PKG_ID $PKG_VERSION 到商店"
  ensure_store_login || die "商店登录失败"
  # 自动加入协作者：发布账号用自己的 token 申请、立即生效，无需作者审批
  # （docs/lazycat-app-collaborator-api.md）。已是协作者/作者本人时脚本幂等成功；
  # 失败不阻断，继续尝试 publish，由 publish 结果决定成败。
  if [ -f "$ROOT/scripts/join_collaborator.py" ]; then
    python3 "$ROOT/scripts/join_collaborator.py" --package "$PKG_ID" \
      || log "自动加入协作者未成功（继续尝试发布，失败时下轮重试）"
  fi
  CH_ZH="$(plan_get changelog_zh)"
  CH_EN="$(plan_get changelog_en)"
  PUBLISH_ERR="$(mktemp)"
  publish_once() { # 透传给 lzc-cli
    lzc-cli appstore publish "$LPK" "$@" 2> "$PUBLISH_ERR"
  }
  is_duplicate() {
    grep -qiE '版本[[:space:]]*(已)?[[:space:]]*(存在|重复|冲突)|version[^a-z0-9]{0,12}(already[ _-]?)?exists?|duplicate[ _-]?(version|release|package|pkg)' "$PUBLISH_ERR"
  }
  # 商店前置网关（Tengine）偶发 502/503/超时，返回 HTML 而非 JSON。
  # 这类是上游临时故障，必须重试——曾因此整版漏发（2026-11-02 的 0.6.6）。
  is_transient() {
    grep -qiE '<!DOCTYPE|<html|50[234] |ECONNRESET|ETIMEDOUT|socket hang up|fetch failed|network error|timeout' "$PUBLISH_ERR"
  }
  is_lang_rejected() { grep -qiE 'language.*(invalid|not.*support)|语种' "$PUBLISH_ERR"; }

  publish_ok=""
  attempt=1
  max_attempts=5
  delay=30
  while [ "$attempt" -le "$max_attempts" ]; do
    if publish_once --clangs "zh:$CH_ZH" --clangs "en:$CH_EN"; then
      publish_ok=1
      break
    fi
    if is_duplicate; then
      log "商店提示该版本已存在，视为已发布"
      publish_ok=1
      break
    fi
    if is_lang_rejected; then
      log "商店不接受双语更新日志，改用单语言提交"
      if publish_once --clang zh -c "$(cat "$CH_ZH")"; then
        publish_ok=1
        break
      fi
      if is_duplicate; then
        log "商店提示该版本已存在，视为已发布"
        publish_ok=1
        break
      fi
    fi
    if is_transient && [ "$attempt" -lt "$max_attempts" ]; then
      log "商店返回临时故障（第 $attempt 次），${delay}s 后重试"
      sleep "$delay"
      delay=$((delay * 2))
      attempt=$((attempt + 1))
      continue
    fi
    break
  done
  if [ -z "$publish_ok" ]; then
    cat "$PUBLISH_ERR" >&2
    die "商店发布失败（状态未落盘，下轮调度会自动重试）"
  fi
  log "发布提交成功：$PKG_ID $PKG_VERSION（等待商店审核）"
fi

# ── 9. 状态落盘 + README + releases.json + 推送 ──
python3 - "$STATE" "$TAG" "$PKG_VERSION" "$RELEASED_TAG" "$LAST_ACTION" "$LPK_SHA256" "$LPK_SIZE" <<'PY'
import json, sys
p, t, v, release, action, sha, size = sys.argv[1:8]
s = json.load(open(p))
s["lastSeenTag"] = t
s["publishedVersion"] = v
s["lastAction"] = action
if release:
    s["releaseTag"] = release
    if sha:
        s["releaseSha256"] = sha
    if size:
        s["releaseSize"] = int(size)
json.dump(s, open(p, "w"), ensure_ascii=False, indent=2)
open(p, "a").write("\n")
PY
python3 "$ROOT/scripts/update_readme.py" || die "README 更新失败"
python3 "$ROOT/scripts/update_releases_json.py" || die "releases.json 更新失败"
git -C "$ROOT" add "$STATE" "$APP_DIR/packaging" "$ROOT/README.md" "$ROOT/releases.json"
if ! git -C "$ROOT" diff --cached --quiet; then
  git -C "$ROOT" -c user.name="github-actions[bot]" \
    -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
    commit -q -m "chore($APP): 发布 $PKG_ID $PKG_VERSION（上游 $TAG）"
fi
push_commits || die "状态推送失败（商店已收包，下轮将命中「版本已存在」兜底）"
if [ "$LAST_ACTION" = "release-only" ]; then
  result "已上传 Release（$PKG_VERSION），跳过商店提交"
else
  result "已提交 $PKG_VERSION 审核"
fi
log "完成"
