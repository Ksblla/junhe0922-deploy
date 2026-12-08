#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
COMPONENTS_DIR="$SCRIPT_DIR/components"
APPLICATION_DIR="$SCRIPT_DIR/application"
MINIO_DATA_DIR="$COMPONENTS_DIR/data/minio"
MINIO_SEED_ARCHIVE="$SCRIPT_DIR/components.tar"

if ! command -v docker >/dev/null 2>&1; then
    echo "错误：未找到 docker，请先安装 Docker Compose。" >&2
    exit 1
fi

if [[ ! -f "$COMPONENTS_DIR/.env" || ! -f "$COMPONENTS_DIR/docker-compose.yml" || \
      ! -f "$APPLICATION_DIR/docker-compose.yml" || ! -f "$SCRIPT_DIR/init.sql" ]]; then
    echo "错误：缺少数据库配置或 Compose 配置。" >&2
    exit 1
fi

if [[ ! -t 0 ]]; then
    echo "错误：重置操作需要交互确认，请在终端中运行此脚本。" >&2
    exit 1
fi

cd "$COMPONENTS_DIR"
echo "启动 PostgreSQL..."
docker compose up -d postgres

echo "等待 PostgreSQL 就绪..."
ready=false
for attempt in {1..60}; do
    if docker compose exec -T postgres sh -c 'pg_isready -U "$POSTGRES_USER" -d "$POSTGRES_DB"' >/dev/null 2>&1; then
        ready=true
        break
    fi
    sleep 2
done

if [[ "$ready" != true ]]; then
    echo "错误：等待 PostgreSQL 超时，请检查 components 服务日志。" >&2
    exit 1
fi

db_config="$(docker compose exec -T postgres sh -c 'printf "%s\n%s\n" "$POSTGRES_DB" "$POSTGRES_USER"')"
mapfile -t db_values <<< "$db_config"
DB_NAME="${db_values[0]:-}"
DB_USER="${db_values[1]:-}"

if [[ ! "$DB_NAME" =~ ^[A-Za-z0-9_]+$ || -z "$DB_USER" || \
      "$DB_NAME" == "postgres" || "$DB_NAME" == "template0" || "$DB_NAME" == "template1" ]]; then
    echo "错误：数据库名称为空、格式不安全或属于 PostgreSQL 系统库，已停止。" >&2
    exit 1
fi

echo
echo "警告：此操作会删除数据库 '$DB_NAME' 中的全部数据。"
echo "之后由 backend 镜像内置 SQL 初始化数据库。"
printf "请输入数据库名 '%s' 确认继续：" "$DB_NAME"
read -r confirmation
if [[ "$confirmation" != "$DB_NAME" ]]; then
    echo "确认不匹配，已取消。"
    exit 1
fi

reset_minio=false
while true; do
    printf "是否同时删除 MinIO 中的全部文件？这会删除上传文件、附件和 keystore，且不可恢复。输入 yes/no [no]："
    read -r minio_confirmation
    case "${minio_confirmation,,}" in
        yes|y)
            if [[ ! -d "$MINIO_DATA_DIR" || -L "$MINIO_DATA_DIR" ]]; then
                echo "错误：MinIO 数据目录不存在或是符号链接，拒绝清理：$MINIO_DATA_DIR" >&2
                exit 1
            fi
            if [[ ! -f "$MINIO_SEED_ARCHIVE" ]] || ! tar -tf "$MINIO_SEED_ARCHIVE" | grep -q '^components/data/minio/llmcap/'; then
                echo "错误：找不到包内 MinIO 初始数据，拒绝清理现有文件。" >&2
                exit 1
            fi
            reset_minio=true
            break
            ;;
        no|n|'')
            break
            ;;
        *)
            echo "请输入 yes 或 no。"
            ;;
    esac
done

cd "$APPLICATION_DIR"
docker compose stop backend

if [[ "$reset_minio" == true ]]; then
    cd "$COMPONENTS_DIR"
    echo "停止 MinIO..."
    docker compose stop minio
fi

cd "$COMPONENTS_DIR"
echo "删除并重建数据库 '$DB_NAME'..."
docker compose exec -T postgres sh -c \
    'psql -v ON_ERROR_STOP=1 -v target_db="$POSTGRES_DB" -v target_user="$POSTGRES_USER" -U "$POSTGRES_USER" -d postgres' <<'SQL'
SELECT pg_terminate_backend(pid)
FROM pg_stat_activity
WHERE datname = :'target_db'
  AND pid <> pg_backend_pid();

DROP DATABASE :"target_db";
CREATE DATABASE :"target_db" OWNER :"target_user" TEMPLATE template0 ENCODING 'UTF8';
SQL

echo "导入本包 init.sql..."
docker compose exec -T postgres sh -c \
    'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' < "$SCRIPT_DIR/init.sql"

if [[ "$reset_minio" == true ]]; then
    seed_tmp="$(mktemp -d)"
    trap 'rm -rf -- "$seed_tmp"' EXIT
    tar -xf "$MINIO_SEED_ARCHIVE" -C "$seed_tmp" components/data/minio
    echo "清除 MinIO 上传文件并恢复部署包内置模板..."
    find "$MINIO_DATA_DIR" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
    cp -a "$seed_tmp/components/data/minio/." "$MINIO_DATA_DIR/"
    echo "重新启动 MinIO..."
    docker compose up -d minio
fi

echo "启动 backend..."
cd "$APPLICATION_DIR"
docker compose up -d backend

if [[ "$reset_minio" == true ]]; then
    echo "数据库 '$DB_NAME' 已重建，MinIO 文件已清空，backend 已启动。请检查初始化结果：docker compose logs -f backend"
else
    echo "数据库 '$DB_NAME' 已重建，MinIO 文件已保留，backend 已启动。请检查初始化结果：docker compose logs -f backend"
fi
