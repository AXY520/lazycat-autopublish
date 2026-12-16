# MyIP

- 上游仓库：<https://github.com/jason5ng32/MyIP>
- 商店包 id：`jason5ng32.myip`
- 旧包基线：4.5.1（V1）
- 主服务镜像：`jason5ng32/myip:<v版本>`（如 `v8.4.0`，`IMAGE_TAG_PREFIX=v`）

保留旧包的 `subdomain=myip`、`background_task=true`、路由 `/` → 18966 与
`ALLOWED_DOMAINS=myip.${LAZYCAT_BOX_DOMAIN}` 环境变量；无持久化 binds。
