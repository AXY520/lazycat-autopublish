# DeepTutor

- 上游仓库：<https://github.com/HKUDS/DeepTutor>
- 商店包 id：`cloud.lazycat.app.deeptutor`
- 旧包基线版本：1.7.5（旧 LPK 分析：subdomain `deeptutor`、路由 3782、
  binds `/lzcapp/var/data:/app/data` 等、文件选择器 inject 均保留）

主服务跟随上游官方镜像 `ghcr.io/hkuds/deeptutor:<版本>` 自动更新；
`sandbox-runner` sidecar 上游未发布镜像（仅 `Dockerfile.runner`），
保留旧包 runner 镜像引用，协议变更时需人工重建。
