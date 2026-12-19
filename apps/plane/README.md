# Plane

每 6 小时检查 [Plane 社区版稳定发布](https://github.com/makeplane/plane/releases/latest)。流水线为各服务复制 `linux/amd64` 镜像，构建 LPK，验证数据库初始化、Web、API 和附件下载，通过后更新 [GitHub Release](https://github.com/AXY520/lazycat-autopublish/releases)。

LPK 用于全新安装，打开 `/god-mode/` 初始化 Plane 管理员。懒猫商店的 `0.0.2` 使用定制认证和旧数据库结构。遇到旧数据目录 `/lzcapp/var/pgdata` 时，新包会停止启动并保留原数据。旧项目迁移和懒猫账户自动登录尚未适配，因此商店提交已关闭。

Plane 的通用 OIDC 登录属于商业版功能，社区版使用 Plane 自身的登录方式。[OIDC 官方文档](https://developers.plane.so/self-hosting/govern/oidc-sso)
