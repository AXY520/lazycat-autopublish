# Outline

- 上游仓库：<https://github.com/outline/outline>
- 商店包 id：`cloud.lazycat.app.outline`
- 旧包基线版本：1.6.0（V1，`outlinewiki/outline` + redis + postgres）

主服务镜像 `outlinewiki/outline:<版本>` 跟随上游 release 自动更新；
redis / postgres 保留旧包镜像引用不变（数据与协议兼容，无需随版本复制）。

平滑升级保留：subdomain `outline`、`multi_instance: false`、
`oidc_redirect_path: /auth/oidc.callback`、`public_path: [/]`、3000 路由、
两条 `/lzcapp/var/data/${LAZYCAT_BOX_NAME}/outline/...` binds、
完整环境变量（含 OIDC 平台变量与旧库密码）、`setup_script` 与
`content/backup/backup.sh` 旧数据迁移脚本。`backup.sh` 访问
`/lzcapp/run/mnt/home`，因此补充 `ext_config.enable_document_access` 与
document.read/write 权限。旧包 `gpu_accel: true` 未使用，V2 中省略。
