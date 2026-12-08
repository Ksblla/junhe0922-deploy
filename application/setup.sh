#!/bin/bash

source .env

init() {
    mkdir -p data/{task,algo}
    mkdir -p data/backend/{data,logs}
}

check() {
    # 检查所有镜像是否存在
    for image in ${ALGO_IMAGE} ${TASK_IMAGE} ${BACKEND_IMAGE} ${FRONTEND_IMAGE}; do
        if ! docker image inspect $image > /dev/null 2>&1; then
            echo "镜像 $image 不存在，请先导入镜像。"
            exit 1
        fi
    done

    # 检查所有端口
    for port in ${FRONTEND_PORT}; do
        if lsof -i :$port > /dev/null 2>&1; then
            echo "端口 $port 不可用，请检查服务状态。"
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