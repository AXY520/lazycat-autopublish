# syntax=docker/dockerfile:1.7
# VueTorrent WebUI + qBittorrent-nox（Alpine 官方包），沿用旧包镜像的运行布局：
# 配置在 /root/.config/qBittorrent、数据在 /root/.local/share/data/qBittorrent、
# 下载目录 /root/Downloads、VueTorrent 静态文件 /vuetorrent。
FROM alpine:3.25 AS vuetorrent
ARG VUETORRENT_VERSION=2.40.0
ARG VUETORRENT_SHA256=c02231f65d0a6bbdb1b3860abf053443a29e571ba4280977b21ca24ec27e57ab
RUN apk add --no-cache curl unzip \
    && curl -fsSL --retry 5 --retry-all-errors --retry-delay 5 \
         "https://github.com/VueTorrent/VueTorrent/releases/download/v${VUETORRENT_VERSION}/vuetorrent.zip" \
         -o /tmp/vuetorrent.zip \
    && if [ -n "${VUETORRENT_SHA256}" ]; then \
         echo "${VUETORRENT_SHA256}  /tmp/vuetorrent.zip" | sha256sum -c -; \
       fi \
    && mkdir -p /tmp/vt \
    && unzip -q /tmp/vuetorrent.zip -d /tmp/vt \
    && mv /tmp/vt/vuetorrent /vuetorrent \
    && rm -rf /tmp/vt /tmp/vuetorrent.zip

FROM alpine:3.25
RUN apk add --no-cache qbittorrent-nox
COPY --from=vuetorrent /vuetorrent /vuetorrent
# 旧包默认配置：端口 3044、启用 VueTorrent 作为替代 WebUI（RootFolder=/vuetorrent）
COPY qBittorrent.conf /qBittorrent.conf
COPY entrypoint.sh /entrypoint.sh
RUN chmod 755 /entrypoint.sh

ENV HOME=/root \
    USER=root
VOLUME ["/root/.config/qBittorrent", "/root/.local/share/data/qBittorrent", "/root/Downloads"]
EXPOSE 3044
ENTRYPOINT ["/entrypoint.sh"]
