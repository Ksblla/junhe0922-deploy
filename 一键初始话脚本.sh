#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
COMPONENTS_DIR="$SCRIPT_DIR/components"
APPLICATION_DIR="$SCRIPT_DIR/application"
KEYSTORE_PATH="$APPLICATION_DIR/config/backend/.keyStore"
INIT_SQL="$SCRIPT_DIR/init.sql"

for command_name in docker python3; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "错误：缺少命令 $command_name。" >&2
        exit 1
    fi
done

if [[ ! -f "$COMPONENTS_DIR/.env" || ! -f "$COMPONENTS_DIR/docker-compose.yml" || \
      ! -f "$APPLICATION_DIR/.env" || ! -f "$APPLICATION_DIR/docker-compose.yml" || \
      ! -f "$INIT_SQL" ]]; then
    echo "错误：项目 Compose 配置或 init.sql 不完整。" >&2
    exit 1
fi

if [[ ! -t 0 ]]; then
    echo "错误：初始化会删除数据库数据和后端证书，需要在交互终端运行。" >&2
    exit 1
fi

tmp_dir="$(mktemp -d)"
trap 'rm -rf -- "$tmp_dir"' EXIT

app_config="$tmp_dir/application-compose.json"
components_config="$tmp_dir/components-compose.json"
(cd "$APPLICATION_DIR" && docker compose config --format json) > "$app_config"
(cd "$COMPONENTS_DIR" && docker compose config --format json) > "$components_config"

declare -A image_for_service
load_service_images() {
    local compose_config="$1"
    local service image
    while IFS=$'\t' read -r service image; do
        [[ -n "$service" && -n "$image" ]] && image_for_service["$service"]="$image"
    done < <(python3 - "$compose_config" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as source:
    config = json.load(source)
for service, settings in config.get("services", {}).items():
    image = settings.get("image")
    if image:
        print(f"{service}\t{image}")
PY
)
}
load_service_images "$app_config"
load_service_images "$components_config"

for service in algo task backend frontend minio postgres; do
    if [[ -z "${image_for_service[$service]:-}" ]]; then
        echo "错误：服务 $service 缺少 Compose 镜像引用。" >&2
        exit 1
    fi
done

app_project="$(sed -n 's/^PROJECT_NAME=//p' "$APPLICATION_DIR/.env" | head -n1)"
components_project="$(sed -n 's/^PROJECT_NAME=//p' "$COMPONENTS_DIR/.env" | head -n1)"
if [[ -z "$app_project" || -z "$components_project" ]]; then
    echo "错误：无法从 .env 读取 Compose 项目名。" >&2
    exit 1
fi

echo "将只处理当前目录 Compose 定义的服务及镜像："
for service in algo task backend frontend minio postgres; do
    image="${image_for_service[$service]}"
    printf '  %-10s %s\n' "$service" "$image"
done
echo "只移除当前 Compose 项目的服务容器和镜像；不会删除 Compose 网络、绑定目录或其他项目容器。若镜像仍被其他项目容器使用，会跳过该镜像。"
echo "数据库将从 init.sql 重建；后端证书文件将被删除：$KEYSTORE_PATH"
printf "输入 RESET JUNHE0922 确认继续："
read -r confirmation
if [[ "$confirmation" != "RESET JUNHE0922" ]]; then
    echo "确认不匹配，已取消。"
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
db_name="${db_values[0]:-}"
db_user="${db_values[1]:-}"
if [[ ! "$db_name" =~ ^[A-Za-z0-9_]+$ || -z "$db_user" || \
      "$db_name" == postgres || "$db_name" == template0 || "$db_name" == template1 ]]; then
    echo "错误：数据库名为空、格式不安全或属于 PostgreSQL 系统库。" >&2
    exit 1
fi

echo
echo "将删除数据库 '$db_name' 中的全部数据。"
printf "再次输入数据库名 '%s' 确认：" "$db_name"
read -r db_confirmation
if [[ "$db_confirmation" != "$db_name" ]]; then
    echo "数据库确认不匹配，已取消。"
    exit 1
fi

echo "停止当前项目的全部应用服务..."
(cd "$APPLICATION_DIR" && docker compose stop)
echo "删除后端证书文件..."
rm -rf -- "$KEYSTORE_PATH"

echo "重建数据库 '$db_name'..."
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
    'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' < "$INIT_SQL"

echo "停止并移除当前 Compose 项目的服务容器（保留数据目录和网络）..."
(cd "$APPLICATION_DIR" && docker compose stop && docker compose rm -f)
(cd "$COMPONENTS_DIR" && docker compose stop && docker compose rm -f)

declare -A foreign_image
for service in algo task backend frontend minio postgres; do
    image="${image_for_service[$service]}"
    in_use_elsewhere=false
    image_id="$(docker image inspect -f '{{.Id}}' "$image" 2>/dev/null || true)"
    if [[ -n "$image_id" ]]; then
        referencing_containers="$(docker ps -aq --filter "ancestor=$image_id")"
    else
        referencing_containers="$(docker ps -aq)"
    fi
    while IFS= read -r container_id; do
        [[ -n "$container_id" ]] || continue
        container_project="$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.project" }}' "$container_id" 2>/dev/null || true)"
        container_image="$(docker inspect -f '{{.Config.Image}}' "$container_id" 2>/dev/null || true)"
        if [[ "$container_project" != "$app_project" && "$container_project" != "$components_project" && \
              ( "$container_image" == "$image" || -n "$image_id" ) ]]; then
            in_use_elsewhere=true
            break
        fi
    done <<< "$referencing_containers"

    if [[ "$in_use_elsewhere" == true ]]; then
        echo "保留共享镜像（仍有其他项目容器引用）：$image"
        foreign_image["$image"]=true
        continue
    fi

    if [[ -n "$image_id" ]]; then
        echo "删除当前项目 Compose 引用镜像：$image"
        if ! docker image rm "$image"; then
            echo "警告：无法删除镜像 $image，将保留现有镜像。" >&2
            foreign_image["$image"]=true
        fi
    fi
done

echo "重置完成：数据库已按 init.sql 初始化；当前 Compose 项目的服务容器已移除，服务保持关停，镜像已移除（被其他项目使用的镜像除外）。"
