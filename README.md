# LLMCAP 大模型评测系统部署文档 v1.7.2-xxjs-20260828

> 如何打包部署包见 [打包文档](./PACKAGE.md)

## 项目信息

君合 - 大模型评测系统

仓库地址：
- [算法](https://git.jt.com/llm/llmcap-algo)
- [任务](https://git.jt.com/llm/llmcap-task)
- [后台](https://git.jt.com/llm/llmcap-backend)
- [前台](https://git.jt.com/llm/llmcap-frontend)

## 安全说明（务必阅读）

本仓库为公开仓库，以下内容 **不入库**，部署时需自行准备：

| 项目 | 说明 |
| --- | --- |
| `application/.env` 中的模型密钥 | 文件中为占位符 `sk-REPLACE_WITH_YOUR_API_KEY`，部署前替换为真实密钥 |
| `ALGO_EVAL_BASE_URL` / `ALGO_T2I_EVAL_BASE_URL` | 占位符 `http://your-model-server:8000/v1`，替换为实际模型服务地址 |
| `licence/` 目录、`response_*.lic` | 授权文件（已加入 `.gitignore`），请单独私密传递 |
| `images/`、`arm-images/`、`*.tar` | Docker 镜像离线包体积过大，未入库，需单独传递 |

默认口令（PostgreSQL `postgres/postgres`、MinIO `minioadmin/minioadmin`、初始化用户 `admin@123.com / admin@123`）
仅用于内网/演示环境，**正式部署必须修改**：

```bash
# 修改 components/.env 与 application/config/backend/application.yml 中的口令后再启动
```

## 系统架构

LLMCAP 系统采用微服务架构，包含以下服务：

### 应用服务层
- **Frontend** (前端): 用户界面和交互 (端口: 9000)
- **Backend** (后端): API 服务和业务逻辑
- **Algo** (算法): 模型评估和计算服务
- **Task** (任务): 任务管理和调度服务

### 基础设施层
- **PostgreSQL**: 主数据库
- **MinIO**: 对象存储服务

### 网络架构
- 内部网络: `llmcap-network` (183.100.0.0/24)
- 服务间通过内部 IP 进行通信
- 外部仅暴露 Frontend 端口

## 环境要求

### 硬件要求

#### 推荐配置
- **CPU**: 64 核
- **内存**: 128GB RAM  
- **存储**: 1TB 可用空间
- **GPU**: NVIDIA 4090 GPU (支持 CUDA)

### 软件要求

#### 操作系统
- Ubuntu 20.04+ 

#### 必需软件
- **Docker**: 24+ 
- **Docker Compose**: 2.0+

#### GPU 支持
- **NVIDIA Docker Runtime**: nvidia-docker2
- **CUDA**: 12.7+ 
- **NVIDIA Driver**: 565.57.01+

## 部署流程

### 步骤 1: 获取部署包

从开发团队获取最新的部署包文件，并上传至目标服务器
```bash
yyyymmddHHMMSS-llmcap-deploy.tar.gz
```

### 步骤 2: 解压部署包

```bash
# 解压到指定目录
tar -zxvf yyyymmddHHMMSS-llmcap-deploy.tar.gz
cd yyyymmddHHMMSS-llmcap-deploy
```


部署包结构示例：
```
<部署包名>/
├── images/                # Docker 镜像及导入脚本
│   ├── algo.tar
│   ├── task.tar
│   ├── backend.tar
│   ├── frontend.tar
│   ├── minio.tar
│   ├── postgres.tar
│   └── import.sh
├── application/           # 应用服务完整目录
│   ├── docker-compose.yml
│   ├── setup.sh
│   ├── .env
│   ├── config/
│   └── data/
├── components/            # 基础组件完整目录
│   ├── docker-compose.yml
│   ├── setup.sh
│   ├── .env
│   └── data/
├── init.sql               # 空库建表 + 出厂数据（1.7.2 不会自动执行）
└── README.md              # 部署说明文档
```

### 步骤 3: 导入 Docker 镜像

```bash
# 进入镜像目录
cd images

# 执行镜像导入脚本
chmod +x import.sh
sudo ./import.sh

# 验证镜像导入
docker images | grep -E "(llmcap|redis|postgres|minio)"
```

### 步骤 4: 配置环境变量

根据实际环境修改配置文件：

#### 应用服务配置 (application/.env)
```bash
cd ../application
vim .env
```

关键配置项：
```bash
# 前端端口 (对外访问端口)
FRONTEND_PORT=9000

# 后端端口
BACKEND_PORT=8090

# 算法服务配置
# 文生文评估模型配置 必填
ALGO_EVAL_MODEL=
ALGO_EVAL_BASE_URL=
ALGO_EVAL_API_KEY=

# 文生图评估模型配置 必填
ALGO_T2I_EVAL_MODEL=
ALGO_T2I_EVAL_BASE_URL=
ALGO_T2I_EVAL_API_KEY=
ALGO_GPU_INDEX=0  # 显卡索引

# 镜像版本 (通常无需修改)
FRONTEND_IMAGE=cr.jt.com/llmcap/frontend:1.7.2-xxjs-20260828
BACKEND_IMAGE=cr.jt.com/llmcap/backend:1.7.2-xxjs-20260828
TASK_IMAGE=cr.jt.com/llmcap/task:1.7.2-xxjs20250500262
ALGO_IMAGE=cr.jt.com/llmcap/algo:2.0.0

# 如果需要部署arm版本，算法镜像版本需要改为arm版本，2.0.0对应arm版本是arm-2.0.0
# ALGO_IMAGE=cr.jt.com/llmcap/algo:arm-2.0.0

```

#### 基础组件配置 (components/.env)  
```bash
cd ../components
vim .env
```

关键配置项：
```properties
# 数据库配置
POSTGRES_USER=postgres
POSTGRES_PASSWORD=your_secure_password
POSTGRES_DB=llmcap

# MinIO 配置  
MINIO_ROOT_USER=minioadmin
MINIO_ROOT_PASSWORD=your_secure_password

# Redis 密码在配置文件components/config/redis/redis.conf中设置
```

### 步骤 5: 启动基础组件（必须先启动）

```bash
cd components

# 启动基础服务
chmod +x setup.sh
sudo ./setup.sh

# 检查服务状态
docker compose ps

# 查看服务日志
docker compose logs -f
```

等待 PostgreSQL、MinIO 均已 healthy / Up 后再继续。

### 步骤 6: 初始化数据库（空库必做）

本部署包使用 backend 1.7.2，默认不会自动建表；空库应导入本包根目录的 `init.sql`。不要把其他版本镜像中的 SQL 混入本包数据库。

`init-db.sh` 会启动 PostgreSQL、等待就绪并确认数据库为空，然后导入 `init.sql`，最后启动 backend：

执行一键初始化：

```bash
cd <部署包目录>
sudo ./init-db.sh
```

脚本会拒绝初始化非空数据库，不会自动删除或覆盖现有数据。需要检查表时：

```bash
cd components
docker compose exec postgres psql -U postgres -d llmcap -c '\dt'
```

#### 数据库重置（会清空数据）

如需清空并重新初始化数据库，在部署包根目录运行：

```bash
./reset-db.sh
```

脚本会要求输入数据库名确认，停止 backend，删除并重建整个 PostgreSQL 数据库，再导入 `init.sql`。随后脚本会询问是否清空 MinIO；默认保留，输入 `yes` 会删除上传文件、附件和 keystore，并恢复 `components.tar` 中的初始模板/预置文件。上传的证书需在系统恢复后重新导入。

如需同时重置本部署包服务并重新载入本包镜像，可运行 `./一键初始话脚本.sh`。该脚本会要求输入确认短语和数据库名；它只处理当前 Compose 配置引用的镜像，发现镜像仍被其他项目容器使用时会跳过。重置 MinIO 默认会删除上传证书并恢复包内模板；没有自动恢复的证书文件，需重新上传。

可选：再导入本包的侧边栏菜单增量（不建表，只按 `ON CONFLICT` 更新 `menu` 的显示名 / 排序 / 可见性）。不导也能登录，菜单可能和本包前端不完全一致：

```bash
docker compose exec -T postgres psql -U postgres -d llmcap \
  < ../application/config/backend/data.sql
```

> **不要**对已有业务数据的库再跑一遍 `init.sql`，会和现有表冲突。库里已经有表、能登录时跳过本步骤。  
> 若已先启动了 application，导完 SQL 后执行 `cd ../application && docker compose restart backend`。

### 步骤 7: 启动应用服务

```bash
cd ../application

# 启动应用服务
chmod +x setup.sh
sudo ./setup.sh

# 检查服务状态
docker compose ps

# 查看服务日志
docker compose logs -f
```

### 步骤 8: 验证部署

#### 检查服务状态
```bash
# 查看所有容器状态
docker ps

# 检查网络连接
docker network ls | grep llmcap

# 测试服务连通性
curl -f http://localhost:9000 || echo "Frontend 未就绪"
```

#### 配置证书
- **证书导入**：http://[服务器实际ip地址]:9000/api/license/import
参考文档：[系统许可签发指导手册](https://uwxwk2ywki2.feishu.cn/wiki/Mgtawm9dEir7bOkKvtBcchnTnmf?from=from_copylink)

> ps: 许可证申请文件默认下载地址是`http://localhost:9000/api/license/apply/file`

#### 访问系统
- **前端界面**: http://[服务器实际ip地址]:9000
> 默认账号：admin@123.com
> 默认密码：admin@123（可在application/config/backend/application.yml中配置）

## 服务管理

### 导入评测数据
`application/data/backend/data/scheme-init`目录是部署初始化配置的方案及标准数据，会在后台服务启动时加载
详见[scheme-init](./application/data/backend/data/scheme-init/)。
初始化导入完成后，可先在平台内验证数据是否导入完成；完成后建议移除或者重命名`scheme-init`目录，避免后台重启后重复导入。
重命名文件示例：`mv scheme-init scheme-init20251030`

### 启动服务
```bash
# 启动基础组件
cd components && ./setup.sh && cd -

# 启动应用服务
cd application && ./setup.sh && cd -
```

### 停止服务
```bash
# 停止应用服务
cd application && docker compose down && cd -

# 停止基础组件
cd components && docker compose down && cd -
```

### 重启服务
```bash
# 重启应用服务
cd application && docker compose restart && cd -

# 重启特定服务
docker compose restart backend
```

### 容器资源限制
`docker-compose.yml`配置文件中每个服务均配置了资源限制如下：

> 注：不同部署环境下可根据实际提供的服务器资源按需调整，如无需限制最大化资源利用，可以把deploy配置部分注释，但是算法服务的显卡资源配置不能移除，否则无法使用显卡！！！

```yaml
    deploy: # 资源配置
      resources:
        limits:
          cpus: '8'    # cpu额度限制，不同服务间根据实际使用所需会存在差异
          memory: 8G   # 内存额度限制，不同服务间根据实际使用所需会存在差异
        reservations:  # 限制gpu资源，仅算法服务需要
          devices:
            - capabilities: [gpu]
              driver: nvidia
              device_ids: ["${ALGO_GPU_INDEX}"]
    logging:   # 限制容器日志大小
      driver: "json-file"
      options:
        max-size: "10m" # 大小限制10M
        max-file: "10"   # 最多保留10个历史日志文件，旧日志会自动清理
```

### 查看日志
```bash
# 查看所有服务日志
docker compose logs -f

# 查看特定服务日志
docker compose logs -f backend

# 查看最近100行日志
docker compose logs --tail=100 backend
```

## 故障排查

### 常见问题

#### 1. 端口冲突
```bash
# 检查端口占用
netstat -tlnp | grep :9000

# 修改端口配置
vim application/.env  # 修改 FRONTEND_PORT
```

#### 2. 内存不足
```bash
# 检查系统资源
free -h
df -h

# 调整 Docker 资源限制
vim docker-compose.yml  # 添加 mem_limit
```

#### 3. GPU 不可用
```bash
# 检查 GPU 状态
nvidia-smi

# 验证 Docker GPU 支持
docker run --rm --gpus all nvidia/cuda:11.0-base nvidia-smi

# 检查算法服务配置
docker compose logs algo
```

#### 4. 权限问题
```bash
# 检查数据目录权限
ls -la application/data/
ls -la components/data/

# 修复权限
sudo chown -R $USER:$USER application/data/
sudo chown -R $USER:$USER components/data/
```

#### 5. 导入许可证后仍无表 / 无法登录
先检查数据库表是否已创建：

```bash
cd components
docker compose exec postgres psql -U postgres -d llmcap -c '\dt'
```

空库则按「步骤 6」运行初始化脚本，再重启 backend：

```bash
cd ../application
docker compose restart backend
```

默认账号来自 `init.sql` 的出厂数据，不是许可证写入的。

### 日志分析

#### 查看系统状态
```bash
# Docker 系统信息
docker system info
docker system df

# 容器资源使用
docker stats

# 服务健康检查
docker compose ps
```

## 性能优化

### 1. 资源配置
```yaml
# docker-compose.yml 中添加资源限制
services:
  backend:
    deploy:
      resources:
        limits:
          memory: 2G
          cpus: '1.0'
        reservations:
          memory: 1G  
          cpus: '0.5'
```

## 联系支持

如遇到部署问题或需要技术支持，请联系相关技术人员。
