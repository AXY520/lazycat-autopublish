# SearXNG

- 上游仓库：<https://github.com/searxng/searxng>（只发 Docker Hub 镜像，不发 GitHub Release）
- 商店包 id：`xyz.mxue.searxng`
- 旧包基线版本：0.0.2（V1，镜像 `searxng/searxng`，binds `/lzcapp/var/searxng:/etc/searxng`）

版本映射：上游镜像 tag 为日期+提交（如 `2026.12.22-3d7dbb6a3`），
`RELEASE_SOURCE=dockerhub` + `DOCKERHUB_TAG_REGEX` 按 Docker Hub API
`last_updated` 倒序取最新匹配 tag；包版本用 `PKG_VERSION_FROM_STATE=1`
按商店版本递增（0.0.2 → 0.0.3、0.0.4…），镜像 tag 仍使用完整日期+提交。

旧包字段：subdomain `searxng`、`multi_instance: true`、路由 8080、binds 均保留；
默认配置由镜像入口在 `/etc/searxng/settings.yml` 首次启动时生成。
