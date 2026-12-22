# AGENTS.md — 新应用接入自动更新操作手册

本文件写给**接手本仓库的 AI agent**。用户通常会直接给一个上游仓库地址（有时附带旧
LPK），要求“把这个应用加入自动更新”。目标是把应用接入 `apps/<应用名>/`，让
`.github/workflows/auto-publish.yml` 每 6 小时自动跟进上游 release：构建、冒烟、提交商店、
把状态提交回仓库。

先读：

1. `README.md`（流水线总览）
2. `scripts/sync.sh`、`scripts/plan.py`（实际执行逻辑）
3. 已有应用：`apps/fluxdown/`、`apps/ipadown/`、`apps/qbittorrent/`、`apps/anirss/`
4. 如果环境里有 `lazycat-lpk-builder` 技能，先读它的 `SKILL.md`；本文件是仓库特定流程。

> 不要提交 `*.lpk`。不要提交 `pending-apps/`（本地暂存目录，已在
> `.git/info/exclude` 忽略）。发布商店是远端副作用，用户没有明确要求时先构建/测试，
> 发布前确认。
>
> 工具：`python3 scripts/onboard.py --help` 提供 `search-store` / `fetch-old-lpk` /
> `inspect-lpk` / `scaffold` / `check-compat` 子命令，可把第 2、5 节的手工步骤自动化；
> AI 巡查流程与安全护栏见 `docs/ai-patrol.md`，issue 模板在 `.github/ISSUE_TEMPLATE/app-request.yml`。

---

## 1. 先确认四件事

拿到上游仓库后，先回答：

| 问题 | 怎么查 |
|---|---|
| 商店里是否已有这个应用？包 id 是什么？ | 商店详情/历史页、旧 LPK、web search（见第 2 节） |
| 商店当前版本是多少？ | 历史页第一个版本，或旧 LPK 的 `version` |
| 上游最新稳定 release 是什么？ | `releases/latest`（忽略 draft/prerelease） |
| 新包版本怎么定？ | 必须 **严格大于** 商店当前版本；见第 4 节 |

如果应用从未上架，没有历史版本：需要用户给出包 id 和发布账号，按首次上架处理。

---

## 2. 找商店包 id 和历史版本（重要）

### 2.1 商店 URL 规律

- 详情页：`https://lazycat.cloud/appstore/detail/<包 id>`
- 历史页：`https://lazycat.cloud/appstore/history/<包 id>`

例如 qBittorrent：

- 详情：<https://lazycat.cloud/appstore/detail/cloud.lazycat.app.qbittorrent>
- 历史：<https://lazycat.cloud/appstore/history/cloud.lazycat.app.qbittorrent>

历史页会列出所有已发布版本，并给出每个版本 `.lpk` 的直接下载链接（域名通常是
`dl.lazycatmicroserver.com` / `.co`）。**旧 LPK 是平滑升级的基准，必须先下载并分析。**

### 2.2 下载历史 LPK

```bash
pkg=cloud.lazycat.app.qbittorrent          # 换成目标应用的包 id
mkdir -p pending-apps/<app>/old
# 如果本机还没忽略 pending-apps：
grep -qxF '/pending-apps/' .git/info/exclude || echo '/pending-apps/' >> .git/info/exclude
curl -fsSL "https://lazycat.cloud/appstore/history/$pkg" -o /tmp/history.html

# 页面通常按新到旧排列；先看链接，再取当前商店版本
python3 - <<'PY'
import html, re
s = html.unescape(open('/tmp/history.html', encoding='utf-8', errors='ignore').read())
for url in dict.fromkeys(re.findall(r'https://[^"\s]+?\.lpk', s)):
    print(url)
PY

# 取第一个（当前商店版本）下载
curl -fL '<上一步输出的第一个 .lpk 链接>' -o pending-apps/<app>/old/<文件名>.lpk
```

如果页面是动态渲染、拿不到链接：用 `web_search` 搜
`site:lazycat.cloud/appstore/detail <应用名>`，或直接问用户要旧 LPK。

### 2.3 只有上游仓库时，怎么找包 id

1. 用应用名/仓库名在商店搜索，或 `web_search "site:lazycat.cloud/appstore/detail <应用名>"`。
2. 详情 URL 最后一段就是包 id。
3. 有旧 LPK 时，包 id 在 `manifest.yml`（V1）或 `package.yml`（V2）里。
4. 仍找不到就问用户，不要瞎猜。

### 2.4 分析旧 LPK

LPK 可能是 **tar** 也可能是 **zip**，先判断：

```bash
file old.lpk
tar -tvf old.lpk 2>/dev/null || unzip -l old.lpk
```

解包后：

- **V1**：顶层 `manifest.yml` 里同时有 `package` / `version` / `name` / `locales`。
- **V2**：顶层有 `package.yml`（静态元数据）和 `manifest.yml`（运行结构）；
  `content.tar` 可选，根目录就是 content 目录。

必须记录旧包里的这些字段，新包要一一对应：

- `package`、`version`、`name`、`description`、`author`、`license`、`homepage`
- `application.subdomain`、`multi_instance`、`routes` / `upstreams`、`injects`
- `services.<name>.image`、`environment`、`binds`、`network_mode`、`setup_script`
- `deploy_params.yml` / `lzc-deploy-params.yml` 的参数 id、类型、默认值
- `content/` 里的脚本（`__pycache__` 要删掉）、图标
- 持久化路径：`/lzcapp/var/...`、`/lzcapp/run/mnt/home/...`

示例（qBittorrent 5.4.2，V1）：

```text
package: cloud.lazycat.app.qbittorrent
service: registry.lazycat.cloud/longixaoyi/linuxserver/qbittorrent:...
binds: /lzcapp/var/config -> /config/qBittorrent/
       /lzcapp/var/log -> /config/qBittorrent/logs
       /lzcapp/run/mnt/home/下载 -> /config/Downloads
       /lzcapp/pkg/content/sh -> /custom-cont-init.d
network_mode: host, WebUI 3044
```

---

## 3. 判断上游版本和镜像

### 3.1 上游最新稳定 release

```bash
curl -fsSL "https://api.github.com/repos/<owner>/<repo>/releases/latest" | \
  python3 -c 'import json,sys; r=json.load(sys.stdin); print(r["tag_name"], r["draft"], r["prerelease"])'
```

忽略 `draft` / `prerelease`。tag 可能带前缀：

- `v3.3.3` → 去掉 `v` 得 `3.3.3`
- `release-5.3.1` → `TAG_PREFIX=release-`，去掉后得 `5.3.1`

### 3.2 镜像

- 优先用上游官方镜像；确认有 `linux/amd64`。
- 新版本先复制到懒猫官方仓库：

```bash
lzc-cli appstore copy-image --arch amd64 <镜像>:<tag>
# 输出形如 registry.lazycat.cloud/aixinyin/<镜像>:<内容tag>
```

- 把返回的 `registry.lazycat.cloud/...` 写进 `lzc-manifest.yml` 的 `image:`。
- 镜像 tag 与上游版本不一致时，用 `IMAGE_TAG_PREFIX`。例：
  - 上游 `v3.3.3`，镜像 tag `v3.3.3` → `IMAGE_TAG_PREFIX=v`
  - 上游 `release-5.3.1`，镜像 tag `5.3.1` → `TAG_PREFIX=release-`，不要 `IMAGE_TAG_PREFIX`
- 镜像超过 200MB 时只能用 registry 模式；本仓库默认 `IMAGE_MODE=registry`。
- 旧包镜像可能挂在别的账号下；可以复用，但更稳妥是新版本重新 copy 到当前账号
  （当前 CLI 登录的是 `aixinyin`）。

---

## 4. 版本策略（最容易错）

**新包版本必须严格大于商店当前版本。** 商店版本看历史页第一个版本 / 旧 LPK。

tag 归一化后不是纯版本号（如上游同时发 `packages-v0.4.149`、`agents-v0.2.169` 这类附属
release）时，`plan.py` 直接返回 `skip`，不会把库版本当成应用版本发布。

`scripts/plan.py` 产出 `VERSION`（上游版本，用于镜像 tag），`scripts/sync.sh` 再算
`PKG_VERSION`（写进 package.yml 的包版本）：

- 默认 `PKG_VERSION = VERSION`
- `PKG_VERSION_FROM_STATE=1` 时，`PKG_VERSION = state.publishedVersion` 的 patch + 1

三种常见情况：

| 情况 | 配置 | 例子 |
|---|---|---|
| 上游版本已经大于商店版本 | 不设 `PKG_VERSION_FROM_STATE`，包版本直接用上游 | anirss：旧 3.2.63 → 上游 v3.3.3 → 包 3.3.3 |
| 上游版本小于/等于商店版本（包版本独立递增） | `PKG_VERSION_FROM_STATE=1` | qbt：旧 5.4.2 → 上游 5.3.1 → 包 5.4.3、5.4.4… |
| 上游 tag / 镜像 tag 有前缀 | `TAG_PREFIX` / `IMAGE_TAG_PREFIX` | qbt 用 `TAG_PREFIX=release-`；anirss 用 `IMAGE_TAG_PREFIX=v` |

其他注意：

- 不要把上游 tag 直接当包版本而不检查商店版本，否则会被商店拒绝或降级。
- 版本号里不要出现空格；建议纯 `x.y.z`。
- 如果包版本已经手动发过，`state.json` 要同步；否则下一轮会重复发同一个版本
  （商店会返回“版本已存在”，流水线会当作已发布）。

---

## 5. 创建 `apps/<app>/`

推荐直接以 `apps/qbittorrent/` 或 `apps/anirss/` 为模板。

### 5.1 `app.env`

```bash
# apps/<app>/app.env — <应用名> → 懒猫商店自动发布配置
UPSTREAM_REPO=<owner>/<repo>
PKG_ID=<商店包 id>

# 有上游镜像时填；无镜像（源码内嵌）留空
IMAGE_REPO=<镜像仓库>
IMAGE_MODE=registry          # registry（推荐）或 embed

# 版本来源：默认读 GitHub releases/latest；上游只推镜像、不发 Release 时用 dockerhub
# RELEASE_SOURCE=dockerhub
# DOCKERHUB_REPO=<owner/repo>   # 默认同 IMAGE_REPO
# 自定义 tag 正则（默认 \d+\.\d+\.\d+）；设置后按 Docker Hub last_updated 倒序取第一条，
# 适合 SearXNG 这类日期+提交 tag（如 \d{4}\.\d{1,2}\.\d{1,2}-[0-9a-f]{7,}）
# DOCKERHUB_TAG_REGEX='\d{4}\.\d{1,2}\.\d{1,2}-[0-9a-f]{7,}'

# 上游 tag 带前缀时用，例如 release-
# TAG_PREFIX=release-

# 镜像 tag 带前缀时用，例如 v
# IMAGE_TAG_PREFIX=v

# 包版本不能直接取上游版本时用
# PKG_VERSION_FROM_STATE=1

# release notes 有 components=... docker=ok 门控时用
# MARKER_BEGIN=...
# GATE_COMPONENT=...

# release notes 有双语分段标记时用
# LANG_MARKER_ZH='<!-- app:lang:zh -->'
# LANG_MARKER_EN='<!-- app:lang:en -->'

# release notes 顶部有广告/赞助段时，用起始标记把前面内容裁掉（如 dbx）
# CHANGELOG_START='### 新功能'

# 只构建 + 上传 GitHub Release、不提交商店（商店发布权限未解决时用）
# SKIP_STORE_PUBLISH=1
```

### 5.2 `packaging/package.yml`

LPK V2 的静态元数据。必须：

- `package`、`version`（字符串）、`name`、`description`
- `locales.zh-CN` 和 `locales.en-US` 都有非空 `name` / `description`
- `permissions`：按实际功能声明，不要全量 required
- `min_os_version: "1.5.0"`（V2 最低；应用需要更高能力时按实际填）
- `license`、`homepage`、`author` 按旧包/上游填
- 旧包有 `unsupported_platforms` 就保留（如 android/ios）

权限映射：

| 功能 | 权限 |
|---|---|
| 访问公网 | `net.internet` |
| 访问局域网/其他应用 | `net.lan` |
| `network_mode: host` | `net.host` |
| 旧 `/lzcapp/run/mnt/home` 迁移/读写 | `document.read` + `document.write` + `ext_config.enable_document_access` |
| 用户文稿 `/lzcapp/documents/$uid` | `document.private` |

### 5.3 `packaging/lzc-manifest.yml`

只放运行结构，不放 package/version/name/locales/permissions。

- 保留旧包的 `subdomain`、`multi_instance`、`routes`、`environment`、`binds`、
  `setup_script`、`injects`。
- 路由里的服务 DNS 名保持旧格式：`<service>.<package-id>.lzcapp:<port>`。
- `network_mode: host` 保留，并在 package.yml 加 `net.host`。
- 旧包访问 `/lzcapp/run/mnt/home` 时，加：

```yaml
ext_config:
  enable_document_access: true
```

- 旧包 V1 的 `background_task`、`gpu_accel: false` 等字段，V2 规范里没有的不要硬塞；
  先查官方 manifest 规范，或直接省略 false 项。
- `injects` 的 `src: file:///lzcapp/pkg/content/...` 路径要与 content 解包后的路径一致。
- 播放器/外部系统需要直接调用应用 API 时，用 `application.public_path` 放行必要路径
  （如 `- /`），并在应用层用 token/签名鉴权；不要只依赖微服登录。

### 5.4 `packaging/lzc-build.yml`

```yaml
manifest: ./lzc-manifest.yml
contentdir: ./content
pkgout: ./
icon: ./icon.png
```

有资源导出时再加 `resource_exports`。没有镜像构建时不要写 `images:`。

### 5.5 `packaging/lzc-deploy-params.yml`

旧包有 `deploy_params.yml` 就复制并改名为 `lzc-deploy-params.yml`，参数 id/类型/默认值
保持不变。构建出的 LPK 顶层会自动变成 `deploy_params.yml`。

需要安装向导时：

- 至少一个参数 `optional: false`，否则平台会直接跳过向导
- `type` 支持 `string` / `secret` / `bool` / `lzc_uid`
- `default_value` 支持 `$random(len=24)`（lzcos 1.5.0+）
- manifest 用 `{{ .U.<id> }}` 或 `{{ index .U "<id>" }}` 引用
- `locales.zh` / `locales.en` 补齐每个参数的 `name` / `description`

### 5.6 `packaging/content/`

- 从旧包 `content.tar` 复制内容；**注意 content.tar 的根就是 content 目录**，
  不要多套一层 `content/`。
- 删掉 `__pycache__`、`.pyc`、调试日志、硬编码密码。
- 保留脚本的可执行位（`chmod 755`），否则 LinuxServer 的 `/custom-cont-init.d` 会跳过。
- 旧包的 icon 可以直接复用；建议 512×512 或 1024×1024 PNG。

### 5.7 `smoke.sh`

必须能在 GitHub Actions 的 Ubuntu runner 上跑（rootful Docker）。

推荐做法：

1. 找到本次构建的 `apps/<app>/*-v<PKG_VERSION>.lpk`。
2. 从 LPK 的 `manifest.yml` 读取实际镜像（不要用旧镜像）。
3. 解 `content.tar` 到 `$WORK/pkg/content`（不是 `$WORK/pkg`）。
4. 启动容器，模拟平台挂载：
   - 应用数据：`$WORK/appvar:/lzcapp/var`
   - 旧 home：`$WORK/document:/lzcapp/run/mnt/home`
   - 服务 binds 按 manifest
   - 包内容：`$WORK/pkg:/lzcapp/pkg:ro`
5. 有 `setup_script` 时，先 `docker run --rm --entrypoint sh <image> /lzcapp/pkg/content/<script>`
   验证迁移/初始化，再启动应用。
6. 等 WebUI/健康检查；接受 200/302/401/403。健康检查地址以 `packaging/lzc-manifest.yml`
   的 `healthcheck` 为唯一来源：`source scripts/smoke_lib.sh` 后用
   `smoke_manifest_health_url "$WORK/pkg/manifest.yml"` 从 LPK 的 manifest 读取，
   再用 `smoke_wait_http_ok` 轮询（参考 `apps/fast-note-sync/smoke.sh`）。
   404 说明服务已启动但路径不对，**绝不能当成功**；失败时用 `smoke_http_diagnose`
   列出候选路径，并按上游源码/容器日志确认真实端点。
7. 校验关键配置文件/目录。
8. 清理容器和临时目录。

注意：

- 不要在 CI 里 `chown` 宿主目录（runner 不是 root）；容器内 root 会自己处理。
- 某些盒子的 `docker0` 不存在，冒烟可用 `--network host`；CI 也可以用 host network。
- 端口冲突时先 `docker rm -f` 旧容器；容器名带 `$$` 避免并发冲突。
- 不要依赖 `lzc-cli app install`/`project deploy` 做冒烟。
- 不要照抄旧包的 healthcheck/探针路径（旧包本身可能就是错的，如 fast-note-sync 旧包的
  `/healthz` 实际 404）；健康端点以上游源码/实际响应为准，manifest 与 smoke 共用同一个 URL。
- `smoke.sh` 里不要留其他应用的硬编码（镜像默认名、日志路径）；scaffold 不生成 smoke.sh，
  要按应用实际写。

### 5.8 `state.json`

```json
{
  "lastSeenTag": "<完整上游 tag>",
  "publishedVersion": "<包版本>",
  "lastAction": "publish",
  "releaseTag": "<应用名>-v<包版本>"
}
```

`releaseTag` 由 `sync.sh` 在上传 GitHub Release 后自动写入。`scripts/update_readme.py`
会列出所有 `apps/` 下的应用：带 `releaseTag` 的给下载链接，首次发布前没有这个字段的
显示「⏳ 待首轮构建」。

`SKIP_STORE_PUBLISH=1` 时 `lastAction` 写 `release-only`，`publishedVersion` 表示最新
已留档 Release 的版本（不是商店版本）；权限恢复后删掉该配置并用 `FORCE=1` 补发商店。

两种初始化方式：

- **手动发布当前版本**后：`lastSeenTag` = 上游最新 tag，`publishedVersion` = 新包版本。
  下一轮会直接跳过当前版本。
- **让 CI 首轮发布当前版本**：`lastSeenTag` / `publishedVersion` 都填旧版本。下一轮
  `plan.py` 会判定 publish，自动构建并发布新版本。适合先验证流水线、或发布权限还没确认时。

`lastSeenTag` 必须存**完整 tag**（如 `v3.3.3`、`release-5.3.1`），不是去掉前缀的版本。

---

## 6. 平滑升级检查清单

升级包必须让旧实例的配置/数据继续可用：

- [ ] 包 id 不变
- [ ] `subdomain` 不变
- [ ] `multi_instance` 不变
- [ ] 端口/路由不变
- [ ] `binds` 的宿主路径不变
- [ ] `setup_script` / `injects` 路径不变
- [ ] deploy params 的 id/类型/默认值不变
- [ ] 旧 `content` 脚本保留（迁移脚本、初始化脚本）
- [ ] 旧包访问 home 时有 `ext_config.enable_document_access` + document 权限
- [ ] 新版本号 > 商店当前版本
- [ ] 构建出的 LPK 已上传 GitHub Release（`<应用名>-v<包版本>`）
- [ ] README 的「最新 LPK 下载」表已刷新（`scripts/update_readme.py`）
- [ ] 删掉 `__pycache__` 和调试输出

已验证的例子：

- qBittorrent：旧 5.4.2 → 新 5.4.3；`init.sh` 兼容 V1 的 `manifest.yml` 和 V2 的
  `package.yml` 版本读取；旧 config/密码/下载目录保持不变。
- ANI-RSS：旧 3.2.63 → 新 3.3.3；保留 `backup.sh`，把旧 `home/Media` 迁移到
  `/lzcapp/var/Media` 并备份到 `backup_Media`。

---

## 7. 本地验证

### 7.1 静态检查

```bash
cd apps/<app>/packaging
lzc-cli project lint .
lzc-cli project build -o ../<pkg-id>-v<版本>.lpk
cd ..
lzc-cli lpk lint <pkg-id>-v<版本>.lpk
python3 ../../scripts/verify_lpk.py <pkg-id>-v<版本>.lpk
```

`verify_lpk.py` 在 registry 模式下会提示“未内嵌镜像，跳过校验”，正常。

`DRY_RUN` 不上传 GitHub Release；本地正式发布需要 `gh` + `GH_TOKEN`（或 CI 的
`GITHUB_TOKEN`），否则跳过 Release 上传。

### 7.2 冒烟

```bash
cd apps/<app>
bash smoke.sh "" <版本>
```

`$1` 是上游镜像仓库（本仓库的 smoke 通常从 LPK manifest 取镜像，可传空）；`$2` 是
包版本。

### 7.3 完整流水线演练

```bash
FORCE=1 DRY_RUN=1 scripts/sync.sh <app>
```

- 需要 Docker + `lzc-cli`；会拉镜像、构建、lint、verify、冒烟，但不登录、不上传 Release、
  不发布、不落状态。
- `DRY_RUN` 退出时会还原 `package.yml` / `lzc-manifest.yml` / `state.json` / packaging；
  本地先提交自己的改动再演练。
- 本机没有 Docker 时，可以：
  - 用微服上的 Docker 跑冒烟（`ssh` / `lzc-cli box`）；
  - 或复制一份仓库，用假的 `docker` 只跑构建（不能替代冒烟）。
- 不要在未授权时执行 `project deploy` / `app install`，会改变设备状态。

---

## 8. 提交商店

用户只说“加入自动更新”时，默认先构建/测试并报告；发布前确认一句是否现在提交商店。
用户明确要求“推送/发布/上线”时直接执行；用户要求“让流水线自己发”时，把
`state.json` 设为旧版本（见 5.8），让下一轮工作流发布当前版本。

```bash
cat > /tmp/changelog.zh.md <<'EOF'
升级至 <版本>。
- <用户可读的变更 1>
- <用户可读的变更 2>
EOF
cat > /tmp/changelog.en.md <<'EOF'
Updated to <version>.
- <change 1>
- <change 2>
EOF

lzc-cli appstore publish apps/<app>/<pkg-id>-v<版本>.lpk \
  --clangs "zh:/tmp/changelog.zh.md" \
  --clangs "en:/tmp/changelog.en.md"
```

- 当前本机 CLI 通常已登录 `aixinyin`；不要打印或提交密码。
- 应用发布者可能是另一个账号（例如 qbt 是 `longxiaoyi`、anirss 是 `libr`）；当前账号
  需要是协作者，否则 publish 会失败。加入协作者是发布账号用自己的 token 主动申请、
  立即生效，不需要作者审批：`python3 scripts/join_collaborator.py --package <包id>`
  （先 `--check` 查询；API 文档见 `docs/lazycat-app-collaborator-api.md`）。
  默认策略（2026-12-16 维护者确认）：issue 新提交的应用默认推送商店，不写
  `SKIP_STORE_PUBLISH`；`sync.sh` 发布前自动调用 join_collaborator.py 加入协作者
  （幂等，失败不阻断 publish），全程无人值守，不需要维护者手动操作。
- 商店返回“版本已存在”视为已发布；网关 502/503/超时需要重试（`sync.sh` 已有 5 次退避）。
- 双语被拒时退回单语言：`lzc-cli appstore publish <lpk> --clang zh -c "$(cat /tmp/changelog.zh.md)"`。
- `publish` 成功只代表**提交审核**，公开页可能仍显示旧版本；不要因为页面没变就重复提交。
- 商店发布权限未解决时，在 `app.env` 设 `SKIP_STORE_PUBLISH=1`：仍构建、冒烟、上传 Release、
  更新 state/README，但跳过登录和 publish；Run 保持成功。
- 发布后把 `state.json` 的 `lastSeenTag` / `publishedVersion` / `releaseTag` 更新为新版本，并提交回仓库。
- 手动发布时也要先把 LPK 上传到 `<应用名>-v<包版本>` Release（保持与 ```sync.sh`` 一致）。

---

## 9. 提交代码

```bash
git pull --ff-only
git add apps/<app> README.md scripts/plan.py scripts/sync.sh scripts/update_readme.py   # 按实际改动
git status --short
git commit -m "feat(<app>): 接入商店自动更新"
git push origin main
```

- `apps/*/` 会被 `auto-publish.yml` 自动遍历，**不需要改 workflow**。
- `*.lpk` 已被 `.gitignore` 忽略；不要 `git add -f`。
- `pending-apps/` 是本地暂存，已在本机 `.git/info/exclude` 忽略；不要提交。
- 提交前确认 `git status` 没有把旧 LPK、临时目录、`__pycache__` 加进去。

---

## 10. 流水线行为（排查用）

`scripts/sync.sh <app>`：

```text
读取 apps/<app>/app.env
  → 版本源：GitHub releases/latest，或 RELEASE_SOURCE=dockerhub 读 Docker Hub tags
  → plan.py：
       action=skip / uptodate / seen_only / publish
       归一化 tag（TAG_PREFIX、去掉 v）
       提取中英更新日志
  → docker pull <IMAGE_REPO>:<IMAGE_TAG_PREFIX><VERSION>
  → registry 模式：appstore login（本轮首次）→ copy-image → 改写 manifest image
  → sed package.yml version: <PKG_VERSION>
  → 可选 apps/<app>/pre-build.sh（可改 Dockerfile/版本，写 .version）
  → project build → lpk lint → verify_lpk.py（embed 模式逐层校验）
  → 可选 apps/<app>/smoke.sh
  → gh release create/upload <应用名>-v<PKG_VERSION>（每个构建好的 LPK 都留档）
  → appstore publish（双语 changelog，重复/临时故障处理）
  → 更新 state.json（lastSeenTag / publishedVersion / releaseTag）
    + scripts/update_readme.py 刷新 README，然后 commit+push
```

关键变量：

| 变量 | 作用 |
|---|---|
| `TAG_PREFIX` | 剥离上游 tag 前缀，如 `release-` |
| `IMAGE_TAG_PREFIX` | 镜像 tag 前缀，如 `v` |
| `PKG_VERSION_FROM_STATE` | 包版本按 state 的 `publishedVersion` patch+1 |
| `IMAGE_MODE` | `registry`（默认）或 `embed` |
| `RELEASE_SOURCE` / `DOCKERHUB_REPO` | 版本来源；`dockerhub` 时从 Docker Hub tags 取最高 `x.y.z` |
| `DOCKERHUB_TAG_REGEX` | `dockerhub` 模式自定义 tag 正则；设置后按 `last_updated` 倒序取最新匹配（如 SearXNG 日期+提交 tag） |
| `SKIP_STORE_PUBLISH` | `1` = 只构建/上传 Release，不提交商店（权限未解决时用） |
| `MARKER_BEGIN` / `GATE_COMPONENT` | release notes 组件门控 |
| `LANG_MARKER_ZH/EN` | 双语更新日志分段标记 |
| `CHANGELOG_START` | 更新日志起始标记，命中时丢弃其之前的内容（跳过顶部赞助广告） |

状态语义：

- `lastSeenTag`：最近处理过的上游完整 tag；相同则 `uptodate` 跳过。
- `publishedVersion`：最近一次提交商店的包版本；`lastAction=release-only` 时表示最新 Release 版本。
- `releaseTag`：LPK 留档的 GitHub Release 标签（`<应用名>-v<包版本>`）；README 表会列出所有应用，没有它的显示「⏳ 待首轮构建」。
- 发布失败时状态不落盘，下一轮自动重试。
- 商店已收包但状态没落盘时，下一轮会命中“版本已存在”并补记状态。

---

## 11. 两个完整例子

### qBittorrent（包版本独立递增）

- 上游：<https://github.com/qbittorrent/qBittorrent>
- 历史：<https://lazycat.cloud/appstore/history/cloud.lazycat.app.qbittorrent>
- 旧包：5.4.2（V1，内置 qBittorrent 5.1.4）
- 新包：5.4.3（V2，内置 qBittorrent 5.3.1）
- `app.env`：

```bash
UPSTREAM_REPO=qbittorrent/qBittorrent
PKG_ID=cloud.lazycat.app.qbittorrent
IMAGE_REPO=lscr.io/linuxserver/qbittorrent
IMAGE_MODE=registry
TAG_PREFIX=release-
PKG_VERSION_FROM_STATE=1
```

- 上游 tag `release-5.3.1` → 镜像 tag `5.3.1`；包版本从 5.4.3 起按 patch+1。

### ANI-RSS（包版本跟随上游，镜像 tag 带 v）

- 上游：<https://github.com/wushuo894/ani-rss>
- 历史：<https://lazycat.cloud/appstore/history/dev.libr.anirss>
- 旧包：3.2.63（V1）
- 新包：3.3.3（V2）
- `app.env`：

```bash
UPSTREAM_REPO=wushuo894/ani-rss
PKG_ID=dev.libr.anirss
IMAGE_REPO=wushuo894/ani-rss
IMAGE_MODE=registry
IMAGE_TAG_PREFIX=v
```

- 上游 tag `v3.3.3` → 版本 `3.3.3`；镜像 tag `v3.3.3`；包版本 `3.3.3`。

### danmu-api（上游不发 Release，从 Docker Hub 跟版本）

- 上游：<https://github.com/huangxd-/danmu_api>
- 历史：<https://lazycat.cloud/appstore/history/cloud.lazycat.app.danmu-api>
- 旧包：1.21.5-1（V2，官方镜像 `logvar/danmu-api`）
- 新包：1.22.2
- `app.env`：

```bash
UPSTREAM_REPO=huangxd-/danmu_api
PKG_ID=cloud.lazycat.app.danmu-api
RELEASE_SOURCE=dockerhub
DOCKERHUB_REPO=logvar/danmu-api
IMAGE_REPO=logvar/danmu-api
IMAGE_MODE=registry
```

- Docker Hub tag `1.22.2` → 版本 `1.22.2`；不依赖 GitHub Release。

---

## 12. 交付前最小验收

- [ ] `apps/<app>/app.env`、`packaging/`、`smoke.sh`、`state.json` 齐全
- [ ] `lzc-cli project lint` 通过
- [ ] `lzc-cli project build` / `lpk lint` 通过
- [ ] `verify_lpk.py` 通过
- [ ] `smoke.sh` 在真实镜像上通过
- [ ] 旧包路径/端口/deploy params 保持兼容
- [ ] 新版本 > 商店当前版本
- [ ] LPK 已上传 `<应用名>-v<包版本>` GitHub Release，README 表已刷新
- [ ] 如果发布：商店返回“提交成功”，`state.json` 已更新（含 `releaseTag`）
- [ ] 代码已提交并 push，`git status` 干净
- [ ] 交付说明写清楚：包版本、上游版本、镜像 ref、已验证项、未验证项、商店审核状态

---

## 13. 实测教训（2026-12-16 jackett 接入，run #132–#137）

- **LinuxServer 镜像冒烟必须对齐 PUID/PGID**：冒烟容器 `-e PUID="$(id -u)" -e PGID="$(id -g)"`。
  PUID=0 或默认 911 与 CI mktemp 挂载目录属主不一致时，应用写不了 /config，
  WebUI 直接回 HTTP 500（容器日志却显示启动成功）。go-novel-dl 的 db 权限失败同类。
- **冒烟探针探真实页面，不要只探根路径**：Jackett 根路径 `/` 回 500，
  `/UI/Dashboard` 回 302 跳登录页才是正常。探针路径按应用实际 UI 入口选，
  接受 200/302/401/403。
- **协作者加入：应用详情 403 也要直接 POST**：非协作者可能连
  `GET /app/{id}` 都无权（jackett 实测），`join_collaborator.py` 已改
  详情 403 时直接 `POST /app/{id}/collaborator/create`。
- **copy-image 结果缓存**：`state.json` 的 `copiedImages`（源镜像 → 官方引用）
  跨轮复用；workflow 的 always 步骤在失败轮次也提交 state.json，
  否则失败后下轮重复复制同一镜像。
- **商店 token 跨轮复用**：加密（商店密码 secret，AES-256）存 Actions cache，
  每轮恢复后 `my-images` 校验、失效才重新登录。注意 actions/cache 自动保存
  只在 job 成功时执行，必须用显式 `cache/save` + `if: always()`，
  否则失败轮次 token 丢失、每轮重新登录。
- **手动触发后要盯结果**：dispatch 后设一次性核查（或等巡检），
  以 state.json `lastAction=publish` 回写为提交商店的证据，不要触发完就不管。
- **健康检查路径别抄旧包（2026-12-21 fast-note-sync）**：旧包 3.6.0 的 healthcheck 写的是
  `/healthz`（实际 404，真实端点是 `/api/health`），接入时照抄导致首轮
  `lazycat-store-publish` 冒烟失败。旧包字段只用于结构兼容（binds/routes/deploy params），
  healthcheck/探针要按新版本源码确认；`smoke.sh` 统一从 manifest healthcheck 读取 URL
  （`scripts/smoke_lib.sh`），404 不当成功。
- **check-compat 要求 setup_script 与旧包逐字一致**：想顺手修 setup_script 里的旧 URL 会被判
  error；非必要不改 setup_script，确需改时先与维护者确认（或把 check-compat 改为 warn）。
- **修复后要重新 dispatch 并盯结果**：`gh workflow run auto-publish.yml -f app=<app>`，
  确认 smoke 通过 + `state.json` 写入 `lastAction=publish` 才算完成；不要只改代码不重跑。
