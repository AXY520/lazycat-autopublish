# syntax=docker/dockerfile:1.7
# 上游 ghcr.io/ourongxing/newsnow 只公开到 v0.0.41（仓库迁移到 newsnext/newsnow 后
# 新镜像不再匿名可拉取），因此按上游 Dockerfile 从 release 源码构建并内嵌进 lpk。
FROM node:20.12.2-alpine AS builder
WORKDIR /usr/src
COPY newsnow-src/ .
RUN corepack enable
RUN pnpm install
RUN pnpm run build

FROM node:20.12.2-alpine
WORKDIR /usr/app
RUN apk add --no-cache curl
COPY --from=builder /usr/src/dist/output ./output
ENV HOST=0.0.0.0 \
    PORT=4444 \
    NODE_ENV=production
EXPOSE 4444
CMD ["node", "output/server/index.mjs"]
