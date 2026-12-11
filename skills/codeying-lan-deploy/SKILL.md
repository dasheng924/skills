---
name: codeying-lan-deploy
description: >
  Deploy the latest CodeYing / XC Ontology code, MySQL databases, uploaded files, and WeKnora
  knowledge base to a LAN or new Linux server with an interactive Q&A preflight followed by
  end-to-end automated execution, or relocate/switch an existing CODEYING_ROOT deployment directory
  without hardcoded paths. Use when the user asks to deploy the latest version to a LAN/remote
  machine, overwrite a target server's data to match local dev, migrate or switch CODEYING_ROOT /
  NEW_ROOT, or roll back to a previous deployment root.
tags:
  - deployment
  - docker
  - mysql
  - weknora
  - migration
metadata:
  version: "1.0.0"
---

# CodeYing / XC Ontology 局域网全量部署与根目录切换

本技能覆盖两大场景：
1. **`full-deploy`（最新代码 + 全量数据一键部署到新机器/局域网服务器）**：先通过简明问答确认服务器、路径与覆盖范围，再全自动完成构建、镜像流式导入、动态根目录初始化、数据库与文件流式覆盖、WeKnora 自动引导及端到端验收。
2. **`switch-root`（单纯搬迁或切换 `CODEYING_ROOT` 部署根目录）**：在不改业务代码、脚本与数据库的前提下，安全完成停服务、目录搬迁、容器挂载重建与宿主机 systemd 切换（含回退）。

---

## 全局红线（必须遵守）

- **零硬编码路径**：所有脚本、软链与容器挂载必须通过 `CODEYING_ROOT` 动态解析；`platform/current` 与 `releases/current` 一律使用相对软链。
- **严格隔离同机服务**：只操作当前 `COMPOSE_PROJECT_NAME`（默认 `codeying-stack`）的容器，严禁触碰目标机上其他无关容器与数据库。
- **不落盘大体积中间文件**：Docker 离线镜像（tar）与 MySQL/PostgreSQL 全量导出均通过 SSH 管道流式传输导入，避免打满目标机磁盘。
- **留底可回退**：旧部署目录保留原位不自动删除；跨文件系统搬迁时保留源目录直至验收完成。
- **脱敏原则**：任何脚本、文档、输出日志中严禁写入或回显真实密码、API Key、JWT Secret 等凭据。

---

## Phase 0：交互式问答（先收集必要条件，再自动执行）

开始任何操作前，先通过一次简洁问答确认以下必要条件（用户已在提问中明确的信息不要重复追问）：

1. **操作模式**：
   - `full-deploy`：将本机最新代码与数据部署到目标服务器
   - `switch-root`：仅搬迁或切换目标服务器上的部署根目录（`NEW_ROOT`）
2. **目标服务器连接信息**：
   - 目标主机 IP / 域名、SSH 登录用户、SSH 端口（默认 `22`）
   - 若尚未配置 SSH 免密登录：先展示本机 `~/.ssh/id_ed25519.pub`（仅公钥，严禁读私钥）及 `ssh-copy-id` / `~/.ssh/authorized_keys` 配置命令，待用户联通后再继续探测。
3. **部署根目录（`NEW_ROOT`）**：
   - 目标绝对路径（例如 `/mnt/xc/Xc-Ontology`）；禁止使用 `/`、`/opt`、`/mnt`、`/home` 等顶层系统目录。
   - 若为 `switch-root` 模式，确认是**整体搬迁（`--move`）**还是**仅切换/回退（`--switch-only`）**。
4. **代码与包来源（仅 `full-deploy`）**：
   - 基于本机当前最新工作区源码现编（默认，直接编 `codeying-app.jar` 与 `vue/dist`）
   - 或使用已构建好的离线平台包 ZIP
5. **数据覆盖范围（仅 `full-deploy`）**：
   - 核心业务 5 库（`ontology`、`xc-framework`、`codeying_datasource`、`codeying_collaborative_task`、`new`，自动排除本机 `t9qa_*` 等测试库）
   - 本地上传文件（`temp/upload`）
   - WeKnora 知识库（PostgreSQL + `/data/files` + 自动执行 `codeying-weknora-bootstrap.py`）

---

## Phase 1：双端只读探测与预检（自动执行）

SSH 免密连通后，执行只读探测：
1. **目标机环境**：`free -h`、`df -h`、`lsblk -f`、用户权限（是否在 `docker` 组、`sudo -n true` 是否免密）。
2. **现有部署与无关容器**：`docker ps -a` 区分 `codeying-stack-*` 与其他无关容器；检查旧根目录与 systemd 服务（`codeying-update-agent.service`、`codeying-backup.service`）。
3. **镜像缺口**：对照 `deploy/platform/compose.yml` 所需镜像与目标机 `docker images`，列出缺失镜像（通常为 V2.4.0 新增的 7 个离线镜像）。
4. **磁盘水位检查**：若目标盘或 `/` 空间不足以容纳镜像层 + 数据增量，先输出可清理的旧备份清单与安全命令，经用户确认释放后再继续。

---

## Phase 2：全自动部署流程（`full-deploy` 模式）

确认前置条件后，按以下步骤全自动串联执行：

### 步骤 1：并行构建最新代码 & 流式导入缺失镜像
- **本机编译**：
  - 后端：`mvn -pl codeying-app -am package -DskipTests -q`
  - 前端：`cd vue && NODE_OPTIONS="--max-old-space-size=6144" npm run build`
- **流式导入镜像**（不在目标机落盘 tar）：
  ```bash
  ssh -o BatchMode=yes <USER>@<HOST> "docker load" < <image.tar>
  # .tar.gz 镜像：
  gzip -dc <image.tar.gz> | ssh -o BatchMode=yes <USER>@<HOST> "docker load"
  ```

### 步骤 2：初始化动态 `NEW_ROOT` 目录
1. 确保父目录权限允许容器遍历（如 `chmod a+rx "$(dirname "$NEW_ROOT")"`），创建 `bin`、`platform/versions/<VER>`、`releases/<VER>/{backend,web}`、`config/{tls,weknora}`、`data/*`、`runtime/{gateway,litellm,plugin-runner}`、`updates/*`、`backups/*`。
2. `rsync` 同步最新 `deploy/bin/`、`deploy/platform/`、现编 `codeying-app.jar` 与 `vue/dist/`。
3. 补齐 `platform/versions/<VER>/host-bin/`（复制 `bin/*`，满足 `host-bin-bootstrap` 检查）。
4. 建立**相对软链**：`platform/current -> versions/<VER>`、`releases/current -> <VER>`。
5. 复用已有资产（若存在旧目录）：
   - 离线地图瓦片（`dark_map`、`image_map`、`light-map-8`）
   - `config/tls/`、`config/user.env`、`config/ai-model-managed`、`runtime/litellm/config.yaml`
   - 将新版本 `user.env.example` 中新增配置项合并进 `config/user.env`（保留原有 `PUBLIC_HOST`、数据库与 AI 凭据；清理已退役的 `agentlink` profile，启用 `directory-share`、GLiNER 与 WeKnora）。
6. 权限与目录检查：`chmod -R a+rX "${NEW_ROOT}/releases/<VER>/web"`（防止 Nginx 403）；按需补建只读挂载目录 `data/datasource-directory/default-root/` 下必要子目录。

### 步骤 3：同步上传文件与 WeKnora 文件
```bash
rsync -az --delete <PROJECT_ROOT>/temp/upload/ <USER>@<HOST>:<NEW_ROOT>/data/upload/
# 如同步 WeKnora 文件卷：
rsync -az --delete <LOCAL_WEKNORA_FILES>/ <USER>@<HOST>:<NEW_ROOT>/data/weknora/files/
```

### 步骤 4：切换容器栈并拉起底层数据库
1. 渲染配置：`CODEYING_ROOT=<NEW_ROOT> <NEW_ROOT>/bin/codeyingctl render-config`
2. 仅停止并移除旧 `codeying-stack` 容器：`docker rm -f $(docker ps -aq --filter "label=com.docker.compose.project=codeying-stack")`
3. 从 `<NEW_ROOT>` 启动栈（通过 `source <NEW_ROOT>/bin/codeying-lib.sh && compose up -d --remove-orphans`），待 `mysql` 与 `weknora-postgres` 就绪后，暂停 `backend` 与 `weknora-app` 防止导入期间写入。

### 步骤 5：流式全量覆盖 MySQL 核心 5 库与 WeKnora PostgreSQL
1. **MySQL 准备与导入**：
   - 在目标 `codeying-stack-mysql-1` 临时开启加速参数：`SET GLOBAL max_allowed_packet=1073741824; SET GLOBAL net_read_timeout=3600; SET GLOBAL net_write_timeout=3600; SET GLOBAL innodb_flush_log_at_trx_commit=2;`
   - 创建 5 个库（`xc-framework`、`ontology`、`codeying_datasource`、`codeying_collaborative_task`、`new`）并授予 `MYSQL_APP_USERNAME` 对应权限。
   - 逐库流式覆盖：
     ```bash
     docker exec <LOCAL_MYSQL> sh -c \
       "mysqldump -uroot -p\"\$MYSQL_ROOT_PASSWORD\" --single-transaction --routines --triggers --events --hex-blob --set-gtid-purged=OFF --default-character-set=utf8mb4 --max-allowed-packet=512M --databases '${db}'" \
       | gzip -1 \
       | ssh -o BatchMode=yes <USER>@<HOST> "gzip -dc | docker exec -i codeying-stack-mysql-1 sh -c 'mysql -uroot -p\"\$MYSQL_ROOT_PASSWORD\" --max-allowed-packet=512M --default-character-set=utf8mb4'"
     ```
   - 导入完成后恢复 `SET GLOBAL innodb_flush_log_at_trx_commit=1;`，核对 5 库表数量与本机一致。
2. **WeKnora PostgreSQL 导入**（可与 MySQL 并行）：
   ```bash
   docker exec WeKnora-postgres sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists --no-owner' \
     | gzip -1 \
     | ssh -o BatchMode=yes <USER>@<HOST> "gzip -dc | docker exec -i codeying-stack-weknora-postgres-1 sh -c 'psql -U \"\$POSTGRES_USER\" -d \"\$POSTGRES_DB\" -v ON_ERROR_STOP=0 >/dev/null'"
   ```

### 步骤 6：清缓存、WeKnora 自动初始化、启动与端到端验收
1. 清空 Redis：`docker exec codeying-stack-redis-1 redis-cli FLUSHALL`
2. 启动 `codeying-stack-weknora-app-1` 等待 `healthy`，运行 `CODEYING_ROOT=<NEW_ROOT> python3 <NEW_ROOT>/bin/codeying-weknora-bootstrap.py` 自动写入 `config/weknora/*.properties` 并同步 `user.env`。
3. 重新执行 `render-config` 并 `compose up -d --remove-orphans`，等待 `backend` 与 `gateway` 均为 `healthy`。
4. 端到端验收：
   - `curl -skI https://<HOST>/` → `HTTP 200`
   - `curl -sk https://<HOST>/healthz` → `ok`
   - `curl -sk https://<HOST>/api/actuator/health` → `{"status":"UP"}`
   - `curl -skI https://<HOST>/api/sys/captcha/config` → `HTTP 200`
5. 切换宿主机 systemd 服务：若免密 `sudo` 可用直接执行，否则给出一条 `sudo` 命令交由用户在目标机运行（见 Phase 3）。
6. 交付脱敏留底总结文档至 `docs/deployment/`（记录磁盘变化、镜像、库表核对、验收结果与回退方式）。

---

## Phase 3：单纯切换/搬迁 `CODEYING_ROOT` 流程（`switch-root` 模式）

> 重要：仅修改 `NEW_ROOT` 环境变量本身不会自动生效——必须经过「停代理与容器 → 搬迁目录 → 重渲染 `runtime/compose.env` 并重建容器挂载 → 切 systemd 与 `/usr/local/bin/codeyingctl` 软链」四步。

本技能附带一键脚本 `scripts/codeying-switch-root.sh`（同仓库 `deploy/bin/codeying-switch-root.sh`），支持 `--dry-run` 预演、`--config` 配置文件与安全防呆校验：

```bash
# 1. 预演整体搬迁（默认自动从 systemd 识别当前 OLD_ROOT）
sudo <CURRENT_ROOT>/bin/codeying-switch-root.sh --to <NEW_ROOT> --dry-run

# 2. 正式搬迁并切换（同盘原子 mv；跨盘 rsync -aHAX --numeric-ids 且保留原目录留底）
sudo <CURRENT_ROOT>/bin/codeying-switch-root.sh --to <NEW_ROOT>

# 3. 通过配置文件切换（root.env 中定义 NEW_ROOT=/data/Xc-Ontology，可选 OLD_ROOT/MODE）
sudo <CURRENT_ROOT>/bin/codeying-switch-root.sh --config ./root.env

# 4. 仅切换/紧急回退（目标目录已就绪，不搬文件）
sudo <NEW_ROOT>/bin/codeying-switch-root.sh --switch-only --to <NEW_ROOT>
```

### 搬迁后的例外检查项
- 脚本会自动扫描 `<NEW_ROOT>/config/user.env` 中是否手工填写过宿主机绝对路径（`BACKUP_SECONDARY_DIR`、`TLS_CERT_FILE`、`TLS_KEY_FILE`），如有非空值会给出告警提醒，按需同步修改即可。
- 业务代码、`compose.yml`、数据库内容、`platform/current` 与 `releases/current` 相对软链均无需修改。
