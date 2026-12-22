<div align="center">

<img src="https://capsule-render.vercel.app/api?type=waving&color=0:0f2027,50:203a43,100:2c5364&height=220&section=header&text=lazycat-autopublish&fontSize=52&fontColor=ffffff&fontAlignY=38&desc=%E6%87%92%E7%8C%AB%E5%BE%AE%E6%9C%8D%E5%95%86%E5%BA%97%20%C2%B7%20%E8%87%AA%E5%8A%A8%E5%8F%91%E5%B8%83%E5%90%88%E9%9B%86&descSize=18&descAlignY=58&animation=fadeIn" width="100%" alt="lazycat-autopublish">

<a href="https://github.com/AXY520/lazycat-autopublish">
<img src="https://readme-typing-svg.demolab.com/?font=Fira+Code&size=20&pause=900&color=38BDF8&center=true&vCenter=true&width=720&lines=%E8%87%AA%E5%8A%A8%E8%B7%9F%E8%BF%9B%E4%B8%8A%E6%B8%B8+Release%EF%BC%8C%E6%97%A0%E9%9C%80%E4%BA%BA%E5%B7%A5%E5%AE%88%E5%80%99;%E6%9E%84%E5%BB%BA+LPK+%C2%B7+%E5%86%92%E7%83%9F%E6%B5%8B%E8%AF%95+%C2%B7+%E6%8F%90%E4%BA%A4%E5%95%86%E5%BA%97%E5%AE%A1%E6%A0%B8;%E6%AF%8F+6+%E5%B0%8F%E6%97%B6%E5%B7%A1%E6%A3%80%E4%B8%80%E8%BD%AE%EF%BC%8C%E5%A4%B1%E8%B4%A5%E8%87%AA%E5%8A%A8%E9%87%8D%E8%AF%95" alt="自动跟进上游 Release，构建 LPK、冒烟测试、提交商店审核">
</a>

<br>

[![自动发布流水线](https://img.shields.io/github/actions/workflow/status/AXY520/lazycat-autopublish/auto-publish.yml?style=for-the-badge&logo=githubactions&logoColor=white&label=AUTO%20PUBLISH)](https://github.com/AXY520/lazycat-autopublish/actions/workflows/auto-publish.yml)
[![应用数量](https://img.shields.io/badge/APPS-20%20%2B%20MOVIEPILOT-38bdf8?style=for-the-badge)](#-应用索引)
[![巡检周期](https://img.shields.io/badge/SCHEDULE-EVERY%206%20HOURS-22c55e?style=for-the-badge&logo=clockify&logoColor=white)](#-流水线)
[![最新 Release](https://img.shields.io/github/v/release/AXY520/lazycat-autopublish?style=for-the-badge&logo=github&label=LATEST%20RELEASE&color=a855f7)](https://github.com/AXY520/lazycat-autopublish/releases/latest)
[![Stars](https://img.shields.io/github/stars/AXY520/lazycat-autopublish?style=for-the-badge&logo=github&label=STARS&color=f59e0b)](https://github.com/AXY520/lazycat-autopublish/stargazers)

<img src="https://skillicons.dev/icons?i=githubactions,docker,python,bash,linux&theme=dark" alt="GitHub Actions · Docker · Python · Bash · Linux">

<br>

[📦 应用索引](#-应用索引) · [⬇️ 最新 LPK 下载](#️-最新-lpk-下载) · [🔄 流水线](#-流水线) · [🛠 新增应用](#-新增一个应用) · [📚 进阶细节](#-进阶细节)

</div>

> [!IMPORTANT]
> 🤖 **自动更新已接入 Muse 自动巡检**
>
> 本仓库由 **Muse** 每 6 小时自动巡检 Issue（北京时间 01:07/07:07/13:07/19:07，赶在构建轮之前，处理完直接打包）：新应用接入自动更新的请求会被自动处理——查上游、核商店包、构建验证后直接提交并在 Issue 下回复结果（默认推送商店）；普通问题会分类汇总给维护者。想新增应用，提一个 Issue 附上上游仓库链接即可，剩下的交给巡检。
>
> <!-- schedule:begin -->
> ⏰ **下次执行（北京时间）**：🤖 Issue 巡检 12-23 01:07 · 📦 构建发布 12-23 02:07 · 📦 构建冗余轮 12-23 03:07 · 📄 README 刷新 12-22 22:07 · 🎬 MoviePilot 12-22 23:07
> <!-- schedule:end -->

---

## ✨ 工作方式

每个应用一个 `apps/<应用名>/` 目录，共享同一套脚本与定时任务。流水线每 **6 小时**自动巡检一轮：

| 步骤 | 做什么 |
|---|---|
| 🔍 **发现新版** | 读取上游 `releases/latest`（忽略 draft / prerelease），或 Docker Hub 镜像 tags |
| 📦 **构建打包** | 镜像复制进懒猫官方仓库，构建小体积 LPK（约 1 MB，不内嵌镜像层） |
| 🧪 **冒烟测试** | `lpk lint` + 镜像完整性校验 + 应用自定义 `smoke.sh`，不过关绝不发布 |
| 🚀 **发布** | LPK 上传 GitHub Release 留档，再带双语更新日志提交商店审核 |
| 💾 **状态落盘** | `state.json` 与下方下载表自动刷新并提交回仓库，下一轮接着比对 |

> 💡 想新增应用？提一个 [Issue](https://github.com/AXY520/lazycat-autopublish/issues/new) 附上上游仓库链接即可；自己动手接入见 [新增一个应用](#-新增一个应用)，AI agent 操作手册见 [AGENTS.md](AGENTS.md)。

## 📦 应用索引

| | 应用 | 上游 | 商店包 id | 说明 | 状态 |
|---|---|---|---|---|---|
| <img src="apps/fluxdown/packaging/icon.png" width="28"> | [fluxdown](apps/fluxdown) | [zerx-lab/FluxDown](https://github.com/zerx-lab/FluxDown) | [`cloud.lazycat.app.fluxdown ↗`](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.fluxdown) | 多协议下载管理器 | 🏪 商店 |
| <img src="apps/qbittorrent/packaging/icon.png" width="28"> | [qbittorrent](apps/qbittorrent) | [qbittorrent/qBittorrent](https://github.com/qbittorrent/qBittorrent) | [`cloud.lazycat.app.qbittorrent ↗`](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.qbittorrent) | BitTorrent 客户端（LinuxServer 镜像） | 🏪 商店 |
| <img src="apps/anirss/packaging/icon.png" width="28"> | [anirss](apps/anirss) | [wushuo894/ani-rss](https://github.com/wushuo894/ani-rss) | [`dev.libr.anirss ↗`](https://lazycat.cloud/appstore/detail/dev.libr.anirss) | 自动追番 / RSS 下载 | 🏪 商店 |
| <img src="apps/autobangumi/packaging/icon.png" width="28"> | [autobangumi](apps/autobangumi) | [EstrellaXD/Auto_Bangumi](https://github.com/EstrellaXD/Auto_Bangumi) | [`cloud.lazycat.app.autobangumi ↗`](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.autobangumi) | 一键全自动追番 | 🏪 商店 |
| <img src="apps/dbx/packaging/icon.png" width="28"> | [dbx](apps/dbx) | [t8y2/dbx](https://github.com/t8y2/dbx) | [`cloud.lazycat.app.dbx ↗`](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.dbx) | 轻量级多数据库工作台 | 🏪 商店 |
| <img src="apps/danmu-api/packaging/icon.png" width="28"> | [danmu-api](apps/danmu-api) | [huangxd-/danmu_api](https://github.com/huangxd-/danmu_api) | [`cloud.lazycat.app.danmu-api ↗`](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.danmu-api) | LogVar 弹幕 API | 🏪 商店 |
| <img src="apps/deeptutor/packaging/icon.png" width="28"> | [deeptutor](apps/deeptutor) | [HKUDS/DeepTutor](https://github.com/HKUDS/DeepTutor) | [`cloud.lazycat.app.deeptutor ↗`](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.deeptutor) | 面向学习场景的 AI 学习助手 | 🏪 商店 |
| | [ipadown](apps/ipadown) | [majd/ipatool](https://github.com/majd/ipatool) | [`cloud.lazycat.app.ipadown ↗`](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.ipadown) | 登录 Apple ID 下载 App Store 历史版本 IPA | 🏪 商店 |
| <img src="apps/prowlarr/packaging/icon.png" width="28"> | [prowlarr](apps/prowlarr) | [Prowlarr/Prowlarr](https://github.com/Prowlarr/Prowlarr) | [`cloud.lazycat.app.prowlarr ↗`](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.prowlarr) | 索引器管理器 / 代理（LinuxServer 镜像） | 📦 仅 Release |
| <img src="apps/misakadanmu/packaging/icon.png" width="28"> | [misakadanmu](apps/misakadanmu) | [l429609201/misaka_danmu_server](https://github.com/l429609201/misaka_danmu_server) | `peterpig.lzcapp.misakadanmu` | 御坂网络弹幕服务 | 📦 仅 Release |
| <img src="apps/myip/packaging/icon.png" width="28"> | [myip](apps/myip) | [jason5ng32/MyIP](https://github.com/jason5ng32/MyIP) | [`jason5ng32.myip ↗`](https://lazycat.cloud/appstore/detail/jason5ng32.myip) | 全能 IP 工具箱 | 🏪 商店 |
| <img src="apps/radarr/packaging/icon.png" width="28"> | [radarr](apps/radarr) | [Radarr/Radarr](https://github.com/Radarr/Radarr) | [`cloud.lazycat.app.radarr ↗`](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.radarr) | 电影自动搜索与管理 | 🏪 商店 |
| <img src="apps/go-novel-dl/packaging/icon.png" width="28"> | [go-novel-dl](apps/go-novel-dl) | [guohuiyuan/go-novel-dl](https://github.com/guohuiyuan/go-novel-dl) | [`cloud.lazycat.app.go-novel-dl ↗`](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.go-novel-dl) | 多源小说搜索、阅读与下载 | 🏪 商店 |
| <img src="apps/plane/packaging/icon.png" width="28"> | [plane](apps/plane) | [makeplane/plane](https://github.com/makeplane/plane) | [`cloud.lazycat.app.plane ↗`](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.plane) | 项目管理工具（上游社区版） | 📦 仅 Release |
| <img src="apps/jackett/packaging/icon.png" width="28"> | [jackett](apps/jackett) | [Jackett/Jackett](https://github.com/Jackett/Jackett) | [`cloud.lazycat.app.jackett ↗`](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.jackett) | 种子 tracker 索引器代理（LinuxServer 镜像） | 🏪 商店 |
| <img src="apps/jellyfinsingle/packaging/icon.png" width="28"> | [jellyfinsingle](apps/jellyfinsingle) | [jellyfin/jellyfin](https://github.com/jellyfin/jellyfin) | [`cloud.lazycat.app.jellyfinsingle ↗`](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.jellyfinsingle) | 媒体服务器（官方镜像，保留自动登录注入） | 🏪 商店 |
| <img src="apps/vuetorrent/packaging/icon.png" width="28"> | [vuetorrent](apps/vuetorrent) | [VueTorrent/VueTorrent](https://github.com/VueTorrent/VueTorrent) | [`cloud.lazycat.app.vuetorrent ↗`](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.vuetorrent) | qBittorrent 的 Vue.js WebUI（Alpine + qbittorrent-nox） | 🚧 接入中 |
| <img src="apps/searxng/packaging/icon.png" width="28"> | [searxng](apps/searxng) | [searxng/searxng](https://github.com/searxng/searxng) | [`xyz.mxue.searxng ↗`](https://lazycat.cloud/appstore/detail/xyz.mxue.searxng) | 元搜索引擎（Docker Hub 日期 tag 自动更新） | 🚧 接入中 |
| <img src="apps/outline/packaging/icon.png" width="28"> | [outline](apps/outline) | [outline/outline](https://github.com/outline/outline) | [`cloud.lazycat.app.outline ↗`](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.outline) | 团队知识库与协作文档（Outline + PostgreSQL + Redis） | 🚧 接入中 |
| <img src="apps/newsnow/packaging/icon.png" width="28"> | [newsnow](apps/newsnow) | [newsnext/newsnow](https://github.com/newsnext/newsnow) | [`io.zeroc.app.newsnow ↗`](https://lazycat.cloud/appstore/detail/io.zeroc.app.newsnow) | 实时热榜新闻聚合阅读（源码构建内嵌镜像） | 🚧 接入中 |
| | [moviepilot](release-apps/moviepilot) | [jxxghp/MoviePilot](https://github.com/jxxghp/MoviePilot) | `org.moviepilot.lazycat` | 影视自动化管理（独立工作流） | 📦 仅 Release |

各应用的版本映射小技巧（tag 前缀、包版本独立递增、四段版本映射等）写在各自的 `app.env` 与 [AGENTS.md](AGENTS.md) 里。

## ⬇️ 最新 LPK 下载

每次构建并通过冒烟后，LPK 都会上传到独立的 GitHub Release（标签 `<应用>-v<版本>`）。下表把最新 Release 版本与**懒猫商店当前版本**逐行比对：✅ 商店已同步、⏳ 商店待更新（已提交、审核中）、📦 仅 Release。商店版本由定时 Action 每 6 小时自动查询刷新，审核一通过状态就会自己变。**只想安装、不等商店审核时可直接下载。**

<!-- lpk-releases:begin -->

| 应用 | 最新版本 | 商店版本 | 状态 | LPK |
|---|---|---|---|---|
| [anirss](apps/anirss) | 4.1.1 | [4.1.1 ↗](https://lazycat.cloud/appstore/detail/dev.libr.anirss) | ✅ 商店已同步 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/anirss-v4.1.1/dev.libr.anirss-v4.1.1.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/anirss-v4.1.1) |
| [autobangumi](apps/autobangumi) | 4.0.0 | [4.0.0 ↗](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.autobangumi) | ✅ 商店已同步 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/autobangumi-v4.0.0/cloud.lazycat.app.autobangumi-v4.0.0.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/autobangumi-v4.0.0) |
| [danmu-api](apps/danmu-api) | 1.22.4 | [1.22.4 ↗](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.danmu-api) | ✅ 商店已同步 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/danmu-api-v1.22.4/cloud.lazycat.app.danmu-api-v1.22.4.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/danmu-api-v1.22.4) |
| [dbx](apps/dbx) | 0.6.84 | [0.6.84 ↗](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.dbx) | ✅ 商店已同步 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/dbx-v0.6.84/cloud.lazycat.app.dbx-v0.6.84.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/dbx-v0.6.84) |
| [deeptutor](apps/deeptutor) | 1.7.7 | [1.7.7 ↗](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.deeptutor) | ✅ 商店已同步 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/deeptutor-v1.7.7/cloud.lazycat.app.deeptutor-v1.7.7.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/deeptutor-v1.7.7) |
| [fast-note-sync](apps/fast-note-sync) | 3.7.0 | [3.7.0 ↗](https://lazycat.cloud/appstore/detail/f00700f.fast-note-sync) | ✅ 商店已同步 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/fast-note-sync-v3.7.0/f00700f.fast-note-sync-v3.7.0.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/fast-note-sync-v3.7.0) |
| [fluxdown](apps/fluxdown) | 0.6.14 | [0.6.14 ↗](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.fluxdown) | ✅ 商店已同步 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/fluxdown-v0.6.14/cloud.lazycat.app.fluxdown-v0.6.14.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/fluxdown-v0.6.14) |
| [go-novel-dl](apps/go-novel-dl) | 1.1.0 | [1.1.0 ↗](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.go-novel-dl) | ✅ 商店已同步 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/go-novel-dl-v1.1.0/cloud.lazycat.app.go-novel-dl-v1.1.0.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/go-novel-dl-v1.1.0) |
| [ipadown](apps/ipadown) | 0.6.34 | [0.6.34 ↗](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.ipadown) | ✅ 商店已同步 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/ipadown-v0.6.34/cloud.lazycat.app.ipadown-v0.6.34.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/ipadown-v0.6.34) |
| [jackett](apps/jackett) | 0.25.242 | [0.25.232 ↗](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.jackett) | ⏳ 商店待更新 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/jackett-v0.25.242/cloud.lazycat.app.jackett-v0.25.242.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/jackett-v0.25.242) |
| [jellyfinsingle](apps/jellyfinsingle) | 12.4.0 | [12.4.0 ↗](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.jellyfinsingle) | ✅ 商店已同步 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/jellyfinsingle-v12.4.0/cloud.lazycat.app.jellyfinsingle-v12.4.0.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/jellyfinsingle-v12.4.0) |
| [misakadanmu](apps/misakadanmu) | 2.9.5 | — | 📦 仅 Release | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/misakadanmu-v2.9.5/peterpig.lzcapp.misakadanmu-v2.9.5.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/misakadanmu-v2.9.5) |
| [myip](apps/myip) | 8.4.0 | [8.4.0 ↗](https://lazycat.cloud/appstore/detail/jason5ng32.myip) | ✅ 商店已同步 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/myip-v8.4.0/jason5ng32.myip-v8.4.0.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/myip-v8.4.0) |
| [newsnow](apps/newsnow) | 0.0.44 | [0.0.39 ↗](https://lazycat.cloud/appstore/detail/io.zeroc.app.newsnow) | ⏳ 商店待更新 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/newsnow-v0.0.44/io.zeroc.app.newsnow-v0.0.44.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/newsnow-v0.0.44) |
| [outline](apps/outline) | 1.14.1 | [1.6.0 ↗](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.outline) | ⏳ 商店待更新 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/outline-v1.14.1/cloud.lazycat.app.outline-v1.14.1.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/outline-v1.14.1) |
| [plane](apps/plane) | 1.5.3 | [0.0.2 ↗](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.plane) | 📦 仅 Release | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/plane-v1.5.3/cloud.lazycat.app.plane-v1.5.3.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/plane-v1.5.3) |
| [prowlarr](apps/prowlarr) | 3.2.1-5871 | [1.30.2-patch2 ↗](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.prowlarr) | ⏳ 商店待更新 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/prowlarr-v3.2.1-5871/cloud.lazycat.app.prowlarr-v3.2.1-5871.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/prowlarr-v3.2.1-5871) |
| [qbittorrent](apps/qbittorrent) | 5.4.3 | [5.4.3 ↗](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.qbittorrent) | ✅ 商店已同步 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/qbittorrent-v5.4.3/cloud.lazycat.app.qbittorrent-v5.4.3.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/qbittorrent-v5.4.3) |
| [radarr](apps/radarr) | 7.0.3-10918 | [0.0.3 ↗](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.radarr) | ⏳ 商店待更新 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/radarr-v7.0.3-10918/cloud.lazycat.app.radarr-v7.0.3-10918.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/radarr-v7.0.3-10918) |
| [searxng](apps/searxng) | 0.0.3 | [0.0.2 ↗](https://lazycat.cloud/appstore/detail/xyz.mxue.searxng) | ⏳ 商店待更新 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/searxng-v0.0.3/xyz.mxue.searxng-v0.0.3.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/searxng-v0.0.3) |
| [vuetorrent](apps/vuetorrent) | 4.6.1 | [4.6.0-lzc1-1 ↗](https://lazycat.cloud/appstore/detail/cloud.lazycat.app.vuetorrent) | ⏳ 商店待更新 | [下载](https://github.com/AXY520/lazycat-autopublish/releases/download/vuetorrent-v4.6.1/cloud.lazycat.app.vuetorrent-v4.6.1.lpk) · [Release](https://github.com/AXY520/lazycat-autopublish/releases/tag/vuetorrent-v4.6.1) |

<!-- lpk-releases:end -->

## 🔄 流水线

每 6 小时自动运行，也可在 Actions 手动 dispatch（指定单个应用 / 强制重走发布）。

```mermaid
%%{init: {'theme':'dark','themeVariables':{'primaryColor':'#0f2027','primaryTextColor':'#e2e8f0','primaryBorderColor':'#38bdf8','lineColor':'#38bdf8','fontFamily':'monospace'}}}%%
flowchart LR
    A[上游 release] --> B[plan.py<br/>门控 + 更新日志]
    B --> C[copy-image<br/>镜像进官方仓库]
    C --> D[lzc-cli build<br/>构建 LPK]
    D --> E[lint + verify<br/>+ smoke 冒烟]
    E --> F[GitHub Release<br/>LPK 留档]
    F --> G[提交商店审核<br/>双语更新日志]
    G --> H[state.json + README<br/>状态落盘]
```

多应用**顺序执行**（避免状态提交互相冲突），单应用失败不拖累其他，Run Summary 里有结果表；LPK 同时留档 workflow artifact 和 GitHub Release。

<details>
<summary>流水线每一步在做什么</summary>

```
上游 release（releases/latest，draft / prerelease 忽略；dockerhub 模式改读镜像 tags）
  ├─ plan.py             组件门控（MARKER_BEGIN 标记的 components 里须含 GATE_COMPONENT；
  │                      若标记里写了 docker=，则须为 ok，否则只记状态不发布）+ 双语更新日志提取
  ├─ docker pull         IMAGE_REPO:<版本>（存在性校验 + 冒烟对象）
  ├─ copy-image          镜像复制进 registry.lazycat.cloud，manifest 改写为官方引用
  │                      （商店登录每轮首次做一次，后续应用复用 token）
  ├─ sed 落版本号        apps/<应用>/packaging/package.yml
  ├─ pre-build.sh        应用自有钩子（可选：改自身版本号/Dockerfile，写回 .version）
  ├─ lzc-cli build       小包（不含镜像层）
  ├─ lpk lint            商店上架要求检查
  ├─ verify_lpk.py       内嵌镜像完整性校验（embed 模式拦截断层）
  ├─ smoke.sh            应用自定义冒烟（apps/<应用>/smoke.sh，可选）
  ├─ gh release          每个构建好的 LPK 上传 GitHub Release（<应用>-v<版本>）
  ├─ appstore publish    --clangs zh/en 双语更新日志；「版本已存在」自动视为已发布
  └─ state.json + README  lastSeenTag / publishedVersion / releaseTag 落盘，刷新 LPK 表
```

</details>

## 🧩 非商店应用与 releases.json

只构建 Release、不提交商店的应用（`SKIP_STORE_PUBLISH=1`，以及独立的 MoviePilot）会自动汇总到仓库根目录的 [releases.json](releases.json)，供其他软件拉取最新 LPK：

- 地址：`https://raw.githubusercontent.com/AXY520/lazycat-autopublish/main/releases.json`
- 字段：`name` / `packageId` / `version` / `upstreamTag` / `releaseTag` / `lpkUrl` / `lpkSha256` / `lpkSize` / `arch`
- 由 `scripts/update_releases_json.py` 在发布后自动刷新；内容不变时不会改写文件

<details>
<summary>MoviePilot 的独立 Release 流程</summary>

[MoviePilot](release-apps/moviepilot) 由独立的 `MoviePilot LPK Release` 工作流跟踪[上游稳定版](https://github.com/jxxghp/MoviePilot/releases/latest)。每 6 小时检查一次，也可在 Actions 手动触发。工作流按摘要把 amd64 镜像复制到懒猫官方仓库，验证空缓存启动，然后把小体积 LPK 发布到 `moviepilot-v版本号` 标签并更新 [Latest Release](https://github.com/AXY520/lazycat-autopublish/releases/latest)。

在仓库的 [Actions Secrets](https://github.com/AXY520/lazycat-autopublish/settings/secrets/actions) 配置 `MOVIEPILOT_COMMUNITY_MCP_TOKEN` 后，工作流会把已下载校验的 LPK 链接提交给喵喵社区商店。令牌需要能为已有应用 `org.moviepilot.lazycat` 上传版本。同步失败或版本待审核时会保留旧 Release，供社区商店继续下载。下一轮会重试或检查审核结果，新版本可用后只保留最新的 MoviePilot Release。未配置令牌时按 GitHub Release 流程发布和清理。

MoviePilot 配置放在 `release-apps/`。懒猫官方商店账号仅用于镜像复制。应用运行上游稳定版镜像，CloakBrowser 内核在首次使用时下载。每个用户使用独立实例，网盘根目录下的 `MoviePilot/downloads` 和 `MoviePilot/library` 由实例启动时创建。更新已安装实例时，从 Release 下载新 LPK 安装。

懒猫官方仓库会定期清理未被商店应用引用的镜像，长期保留在本地的 LPK 可能因此需要重新复制原镜像。[官方镜像仓库说明](https://developer.lazycat.cloud/publish-app.html)

</details>

## 🛠 新增一个应用

1. `mkdir apps/<应用名> && cp -r apps/fluxdown/{app.env,packaging,state.json} apps/<应用名>/`
2. 改 `app.env`（上游仓库、包 id、镜像、release 标记约定），换成该应用的 `packaging/` 打包配置，重写（或删掉）`smoke.sh`。上游 tag 带前缀时设 `TAG_PREFIX`（如 `release-`）；镜像 tag 另带前缀时设 `IMAGE_TAG_PREFIX`（如 `v`）；包版本不能直接取上游版本时设 `PKG_VERSION_FROM_STATE=1`，每次按 `state.json` 的 `publishedVersion` patch+1
3. `state.json` 的 `lastSeenTag` 初始化为**商店里已发布的最后一个版本**对应的上游 tag（留空则首轮直接发布最新版）
4. 本地演练：`FORCE=1 DRY_RUN=1 scripts/sync.sh <应用名>`（DRY_RUN 不上传 Release、不发布）
5. 提交推送即可 —— workflow 自动遍历 `apps/*/`，无需改任何公共文件

> 🤖 **自动巡查 / 半自动接入**：提一个 [新应用接入 Issue](https://github.com/AXY520/lazycat-autopublish/issues/new?template=app-request.yml)，或用 `scripts/onboard.py` 的 `search-store` / `fetch-old-lpk` / `inspect-lpk` / `scaffold` / `check-compat` 子命令完成查商店旧版本、下载并分析旧 LPK、生成接入草稿和兼容性检查；完整流程与安全护栏见 [docs/ai-patrol.md](docs/ai-patrol.md)。
>
> 🤖 用 AI agent 接入时，让它先读 [AGENTS.md](AGENTS.md)：里面有找包 id、分析旧 LPK、平滑升级检查清单等完整流程。

## 📚 进阶细节

<details>
<summary>版本来源：GitHub Release 或 Docker Hub</summary>

`app.env` 的 `RELEASE_SOURCE` 决定从哪里发现新版本：

| 值 | 行为 | 适用 |
|---|---|---|
| `github`（默认） | 读 `releases/latest`；tag 可带 `TAG_PREFIX` | 上游正常发 GitHub Release |
| `dockerhub` | 读 Docker Hub 仓库 tags，取最高 `x.y.z`（忽略 `latest` / `-test`） | 上游不发 Release、只推镜像（如 danmu-api） |

`dockerhub` 模式仍用 `IMAGE_REPO` 拉镜像；可用 `DOCKERHUB_REPO` 单独指定查询仓库。上游没有 release notes 时，更新日志退化为「<版本> 更新」兜底文案。

</details>

<details>
<summary>镜像交付：registry 优先（重要）</summary>

`app.env` 的 `IMAGE_MODE` 决定镜像怎么进包：

| 模式 | 行为 | 何时用 |
|---|---|---|
| `registry`（默认） | `lzc-cli appstore copy-image` 把镜像推到 `registry.lazycat.cloud/<账号>/...`，manifest 里 `image:` 直接引用；lpk ≈1MB | 有上游 docker 镜像的应用（商店官方推荐做法） |
| `embed` | 把镜像层内嵌进 lpk（`images:` + `image: embed:<alias>`），lpk 数十 MB | 镜像无法走官方仓库时 |

多服务应用可以用 `REGISTRY_IMAGES` 代替 `IMAGE_REPO`，按 `服务名=镜像引用` 列出 manifest 中的服务。`{tag}` 会替换为本轮镜像 tag。多个服务使用同一个上游镜像时只复制一次。

**为什么不默认内嵌**：内嵌依赖构建机 `docker save` 导出的层完整性。GitHub runner（docker 28.0.4 + BuildKit）曾**稳定**导出被截断的层——manifest 尺寸对、gzip 完整，但解压出的 tar 在 1.7MB 处断掉，`lpk lint` 完全看不出来，装到盒子上一启动就 `docker image load` 报 `unexpected EOF`，安装失败。registry 模式绕开整条链路，顺带把每包 62MB 的体积降下来。`scripts/verify_lpk.py` 保留在 embed 模式下把关（逐层校验 diff_id + tar 可完整读到 EOF），校验不过会重建一次，仍不过就中止发布，绝不把坏包推给商店。

</details>

<details>
<summary>更新日志从哪来</summary>

`scripts/plan.py` 按优先级提取 release notes：

1. release 里的显式语言标记（`fluxdown:lang:zh` / `fluxdown:lang:en`）
2. 「`## [版本] - 日期`」版本段（git-cliff 风格）
3. 兜底全文

提取前会剥掉 HTML 注释与 `<details>` 折叠块——否则会把「下载与安装说明」整段当成更新日志推给商店（曾发生过）。

</details>

<details>
<summary>目录结构</summary>

```
apps/<应用名>/
├── app.env       # bash 片段：UPSTREAM_REPO / PKG_ID 必填；IMAGE_REPO、IMAGE_MODE、
│                 # IMAGE_TAG_PREFIX、MARKER_BEGIN、GATE_COMPONENT、TAG_PREFIX、
│                 # PKG_VERSION_FROM_STATE、LANG_MARKER_ZH/EN、CHANGELOG_START、
│                 # RELEASE_SOURCE、DOCKERHUB_REPO、SKIP_STORE_PUBLISH 可选
├── packaging/    # lzc-build.yml / lzc-manifest.yml / package.yml / lzc-deploy-params.yml / content / resources
├── smoke.sh      # 可选冒烟脚本，参数：<镜像引用> <版本号>（IMAGE_REPO 非空才调用）
└── state.json    # lastSeenTag / publishedVersion / releaseTag（发布后自动写入）
```

</details>

<details>
<summary>Secrets 与手动操作</summary>

仓库级 Secrets（全应用共享）：

| 名称 | 值 |
|---|---|
| `LAZYCAT_APPSTORE_USER` | 懒猫应用商店账号 |
| `LAZYCAT_APPSTORE_PASS` | 懒猫应用商店密码 |

```bash
# 本地全流程演练（构建+冒烟，不上传 Release、不发布、不落状态）
FORCE=1 DRY_RUN=1 scripts/sync.sh <应用名>

# 本地正式发布：需要 gh CLI + GH_TOKEN（上传 Release 用）
GH_TOKEN=<token> scripts/sync.sh <应用名>

# GitHub 手动触发：Actions → lazycat-store-publish → Run workflow
#   app  = all / 单个应用名
#   force = 强制重走发布（补发）
```

</details>

<details>
<summary>注意事项（踩过的坑）</summary>

- **商店登录只显式做一次**：`sync.sh` 用 `$RUNNER_TEMP/lzc-store-login-<run_id>.ok` 标记本轮登录态，第一个需要发布的应用登录后，后续应用复用 `lzc-cli` 已保存的 token，不再逐应用登录。
- **`SKIP_STORE_PUBLISH=1`**：只构建 + 上传 GitHub Release，不提交商店。用于商店发布权限尚未解决的应用（如 prowlarr）；权限恢复后删掉该行，并用 `FORCE=1` 补发商店。
- **商店审核是人工的**：本流水线自动「提交审核」，不是自动上架。
- **每个 LPK 都留 Release**：冒烟通过后先上传 `<应用>-v<版本>` Release，再提交商店；Release 上传失败会中止本轮（不落状态，下轮重试），避免出现「商店有包、仓库没包」。
- **README 自动同步**：发布成功后 `scripts/update_readme.py` 刷新「最新 LPK 下载」表，与 state.json 一起提交回仓库。刚接入、尚未首发的应用也会列出（没有 `releaseTag` 时显示「⏳ 待首轮构建」，不生成下载链接）。
- **smoke 的官方镜像回退**：`registry.lazycat.cloud` 引用在 CI 上匿名拉取会 `pull access denied`（copy-image 后需要平台鉴权）。所有 registry 模式的 smoke 都先尝试官方引用，失败时回退到同内容的上游镜像（`$1:$IMAGE_TAG`），避免冒烟误报。
- **lzc-cli 固定 2.0.10 并打补丁**：2.0.10 的 docker-save 解包器在 runner 上会随机截断 embed 层（同一 commit 每次坏的层不同，`verify_lpk.py` 报 diff_id 不符）。workflow 安装后跑 `scripts/patch_lzc_cli.py`，把解包换成 `tar.x` + 逐文件串行回调；升级 lzc-cli 前先确认上游已修复，否则同步调整补丁。
- **带镜像的应用必须在 `lzc-build.yml` 写 `builder: local`**：CI runner 没有配对盒子，lzc-cli 默认的 `remote` builder 会立刻失败（`无法连接客户端自动判读盒子名称`）；registry 模式、没有 `images:` 的应用不受影响。
- **DRY_RUN 会还原脚本改动的文件**（`package.yml` / `lzc-manifest.yml` / `lzc-build.yml` / `state.json`），本地演练前记得先提交自己的配置改动。
- **门控组件发布**：release 标记里 `components=` 缺 `GATE_COMPONENT`（如 `server`），或标记了 `docker` 且不是 `ok` → 只记状态不发布（无新镜像可打包）。只有 `components=app`、没有 `docker=` 字段的桌面端 release 不会误发。没有标记约定的应用，不设 `MARKER_BEGIN` 即可。
- **计划任务休眠**：60 天无提交时 GitHub 会停用 schedule；跑一次 dispatch 即恢复。
- **商店网关抖动会自动重试**：`appstore` 前面的 Tengine 偶发 502/503/超时（返回 HTML 而不是 JSON）。发布最多重试 5 次（30s/60s/120s/240s 退避），`copy-image` 与 `login` 各 4 次 —— 2026-11-02 的 0.6.6 就是靠这个补发的（前两次 502，第三次成功）。
- **发布失败兜底**：状态未落盘 → 下轮重试；商店已收包时命中「版本已存在」分支自动补记状态。
- **本地网络兼容**：脚本内置「公共 DNS 拿真实 IP 直连」兜底（部分路由器会改写 GitHub 域名导致偶发黑洞；CI 网络干净，不会走到这一步）。

</details>

## 📊 仓库状态

<div align="center">

<a href="https://github.com/AXY520/lazycat-autopublish">
<img src="https://github-readme-stats.vercel.app/api/pin/?username=AXY520&repo=lazycat-autopublish&theme=tokyonight&hide_border=true" alt="lazycat-autopublish 仓库卡片">
</a>

<img src="https://api.star-history.com/svg?repos=AXY520/lazycat-autopublish&type=Date&theme=dark" width="640" alt="Star History">

</div>

---

<div align="center">

由 GitHub Actions 每 6 小时自动巡检发布 · 商店审核为人工审核，提交后请耐心等待

<img src="https://capsule-render.vercel.app/api?type=waving&color=0:2c5364,50:203a43,100:0f2027&height=120&section=footer&animation=fadeIn" width="100%" alt="">

</div>
