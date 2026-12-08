#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
COMPONENTS_DIR="$SCRIPT_DIR/components"
APPLICATION_DIR="$SCRIPT_DIR/application"

if ! command -v docker >/dev/null 2>&1; then
    echo "错误：未找到 docker，请先安装 Docker Compose。" >&2
    exit 1
fi

if [[ ! -f "$COMPONENTS_DIR/.env" || ! -f "$COMPONENTS_DIR/docker-compose.yml" ]]; then
    echo "错误：缺少 components/.env 或 components/docker-compose.yml。" >&2
    exit 1
fi

if [[ ! -f "$APPLICATION_DIR/docker-compose.yml" ]]; then
    echo "错误：未找到 application/docker-compose.yml。" >&2
    exit 1
fi

if [[ ! -f "$SCRIPT_DIR/init.sql" ]]; then
    echo "错误：未找到部署包根目录 init.sql。" >&2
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

has_objects="$(docker compose exec -T postgres sh -c \
    'psql -Atq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' <<'SQL'
SELECT EXISTS (
    SELECT 1
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind IN ('r', 'p', 'v', 'm', 'S', 'f')
);
SQL
)"

if [[ "$has_objects" != "f" ]]; then
    echo "错误：目标数据库 public schema 已有数据表或其他对象，为避免覆盖，已停止初始化。" >&2
    echo "如需重置数据库，请先备份并手动清理数据库，再重新执行本脚本。" >&2
    exit 1
fi

echo "空库检查通过，导入本包 init.sql..."
docker compose exec -T postgres sh -c \
    'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' < "$SCRIPT_DIR/init.sql"

echo "数据库初始化完成，启动 backend..."
cd "$SCRIPT_DIR/application"
docker compose up -d --force-recreate backend

echo "backend 已启动。请检查初始化结果：docker compose logs -f backend"
