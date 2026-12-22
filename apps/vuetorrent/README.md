# VueTorrent

- 上游仓库：<https://github.com/VueTorrent/VueTorrent>
- 商店包 id：`cloud.lazycat.app.vuetorrent`
- 旧包基线版本：4.6.0-lzc1-1（V1，Alpine + qbittorrent-nox 4.5.4 + VueTorrent 静态文件）

镜像由 `packaging/Dockerfile` 构建：Alpine 3.25 + `qbittorrent-nox`（apk）+
上游 release 的 `vuetorrent.zip`，沿用旧包目录布局与默认配置（端口 3044、
`WebUI\RootFolder=/vuetorrent`、`/root/.config/qBittorrent` 等 4 条 binds 不变），
内嵌进 LPK（约 36 MB）。`entrypoint.sh` 首次启动写入旧包默认配置；旧实例升级时
若配置缺少 `WebUI\Password_PBKDF2`，补回 qBittorrent 4.5.x 的默认哈希
（`admin/adminadmin`），避免 5.x 改成临时随机密码后原有登录方式失效。

版本映射：上游 VueTorrent tag 为 `v2.x.y`，低于商店已有的 `4.6.0-lzc1-1`，
因此 `PKG_VERSION_FROM_STATE=1` 按 `publishedVersion` patch+1（4.6.1、4.6.2…）；
`pre-build.sh` 把上游版本与 `vuetorrent.zip` 的 sha256 写入 Dockerfile。

旧包 `application.user_app: true` 在 V2 中已弃用，改为
`application.multi_instance: true` 与标准服务路由
`http://bt.cloud.lazycat.app.vuetorrent.lzcapp:3044`（多实例按用户路由到各自实例）。
