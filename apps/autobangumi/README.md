# AutoBangumi

- 上游仓库：<https://github.com/EstrellaXD/Auto_Bangumi>
- 商店包 id：`cloud.lazycat.app.autobangumi`
- 旧包基线：3.1.19（V1，内嵌上游 3.1.18，含 qbittorrent sidecar）
- 主服务镜像：`estrellaxd/auto_bangumi:<版本>`（Docker Hub / ghcr 同步发布）

保留旧包的 `subdomain=autobangumi`、`multi_instance=true`、`/` 与 `/qb/` 路由、
`web`/`qb` 两个服务、全部 binds、`setup_script`（`content/run.sh` 改写旧 qb 服务域名）、
`ext_config.enable_document_access` 与 document 权限；`qb` sidecar 沿用旧包镜像引用。

> **升级注意**：上游 4.0 只支持从 3.3.x 迁移数据。商店旧包内嵌 3.1.18，
> 旧实例直接升级到 4.0.0 会被应用拒绝启动；需要先经 3.3.x 启动过渡
> （或按上游文档迁移），再升级 4.0。详见
> <https://www.autobangumi.org/deploy/upgrade-4.0>。
