#!/bin/bash
echo "开始查找配置是否存在"
if [[ -e /lzcapp/var/config/config.json ]] 
then
    echo "配置存在，开始修改配置"
    sed -i '/http:/s/.qb.cloud.lazycat.app.autobangumi.lzcapp/qb/g' /app/config/config.json
fi
