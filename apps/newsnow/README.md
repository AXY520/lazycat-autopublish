# NewsNow

- 上游仓库：<https://github.com/newsnext/newsnow>（原 `ourongxing/newsnow`，已迁移）
- 商店包 id：`io.zeroc.app.newsnow`
- 旧包基线版本：0.0.39（V1，`ghcr.io/ourongxing/newsnow`，端口 4444）

镜像来源：上游公开 ghcr 镜像只更新到 `v0.0.41`（仓库迁移到 `newsnext/newsnow`
后新镜像不可匿名拉取），因此由 `pre-build.sh` 下载上游 release 源码到
`packaging/newsnow-src/`（已 gitignore），`Dockerfile` 按上游 Dockerfile
构建并内嵌进 LPK（约 50 MB）。包版本直接跟随上游 release（0.0.39 → 0.0.44）。

平滑升级保留：subdomain `newsnow`、路由 `http://newsnow:4444`、
bind `/lzcapp/var/data:/usr/app/.data` 与全部环境变量。
旧包 `content.tar` 里误打包的 V1 `icon.png` / `lzc-build.yml` / `lzc-manifest.yml`
不再带入新包 content（check-compat 会提示这 3 个旧 content 文件缺失，属预期）。
