# AutoBangumi

- 上游仓库：<https://github.com/EstrellaXD/Auto_Bangumi>
- 商店包 id：`cloud.lazycat.app.autobangumi`
- 旧包基线：3.1.19（V1，内嵌上游 3.1.18，含 qbittorrent sidecar）
- 主服务镜像：`estrellaxd/auto_bangumi:<版本>`（Docker Hub / ghcr 同步发布）

保留旧包的 `subdomain=autobangumi`、`multi_instance=true`、`/` 与 `/qb/` 路由、
`web`/`qb` 两个服务、全部 binds、`setup_script`（`content/run.sh` 改写旧 qb 服务域名）、
`ext_config.enable_document_access` 与 document 权限；`qb` sidecar 沿用旧包镜像引用。

> **升级注意**：升级前请先备份 `config` 与 `data` 目录，再升级 4.0.0；
> 如遇启动异常，可回滚备份并参考上游升级文档处理。详见
> <https://www.autobangumi.org/deploy/upgrade-4.0>。
