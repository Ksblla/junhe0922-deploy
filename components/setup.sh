#!/bin/bash

source .env

init() {
    mkdir -p data/{minio,postgres}
}

check() {
    # 检查所有镜像是否存在
    for image in ${MINIO_IMAGE} ${POSTGRES_IMAGE}; do
        if ! docker image inspect $image > /dev/null 2>&1; then
            echo "镜像 $image 不存在，请先导入镜像。"
            exit 1
        fi
    done
}

start() {
    docker compose config
    docker compose up -d
}

quick_start() {
    init
    check
    start
}

quick_start