# NAS 部署指引 - 个人 iPhone 相册备份系统 v1.0

状态：部署资产与操作指引，不是部署成功的报告。

目标 NAS 位于用户家中，本资产的编写环境是 Windows 开发机，没有 Docker、没有 NAS 访问权限、没有 Mac/Xcode、没有 iPhone、没有 Tailscale tailnet。下文所有命令都必须标注在何处执行，本环境一律未实测，不得据此声称部署成功、健康检查通过或验证通过。第 9 节逐项列出未实测内容。

技术栈按 docs/SPEC.md 第 4 节锁定执行：Go 1.22 + gin + modernc.org/sqlite（纯 Go 无 CGO）单二进制、成品 NAS + Docker、SQLite WAL、Tailscale 零开放端口、设备配对码加 Bearer Token、免费 Apple ID 侧载、首备必须局域网。

---

## 1. 交付物与执行位置

| 文件 | 用途 | 执行位置 |
|---|---|---|
| `deploy/Dockerfile` | 多阶段构建，Go 1.22 官方镜像编译，alpine 极小运行镜像，非 root | NAS 上由 docker compose 调用 |
| `deploy/docker-compose.yml` | 服务定义、双卷持久化、环境变量注入、healthcheck、资源限制 | NAS |
| `deploy/.env.example` | 环境变量模板，不含真实凭据 | NAS 上复制为 `deploy/.env` |
| `deploy/README.md` | 本文，主部署指引 | 阅读用 |
| `deploy/SIDELOAD-GUIDE.md` | 免费 Apple ID 侧载与每周重签 | Mac + Xcode + iPhone |
| `deploy/VERIFY-DEPLOY.sh` | 部署后 HTTP 层自检，fail-fast，纯文字输出 | NAS 或可访问 NAS 的开发机 bash |
| `deploy/ROLLBACK.md` | 镜像版本回退、SQLite 恢复、blob 完整性校验 | NAS |

`server/Dockerfile` 与 `server/docker-compose.yml` 是后端模块自带的本机试用编排，不是 NAS 生产部署入口；本目录的 compose 以仓库根为构建上下文，把 NAS 专用路径、UID、资源限制、健康检查、日志轮转补齐。

## 2. 契约一致性（路径与端口以此表为准）

| 项 | 值 | 依据 |
|---|---|---|
| Base path | `/api/v1` | docs/openapi.yaml servers |
| 健康检查 | `GET /api/v1/health`，裸对象 `{"status":"ok","version":"1.0.0"}` | server/internal/routes/routes.go、openapi.yaml `/health`、server/README.md 第 5 节 |
| 设备配对 | `POST /api/v1/auth/pair` | openapi.yaml、SPEC 第 5 节 |
| tus 能力探测 | `OPTIONS /api/v1/uploads`，无需鉴权，返回 204 | routes.go、openapi.yaml `/uploads` |
| tus 会话 | `POST / HEAD / PATCH /api/v1/uploads` 与 `/uploads/{uploadId}`，需 Bearer | routes.go |
| Range 下载 | `GET /api/v1/resources/{resourceId}/content` | openapi.yaml、SPEC 第 12 节 |
| 统计 | `GET /api/v1/stats` | openapi.yaml |
| 容器内监听 | `LISTEN_ADDR=:8080`，容器端口 8080 | config.go、Dockerfile、compose |
| NAS 宿主端口 | 8080，由 `HOST_BIND_IP` 控制绑哪个接口 | compose ports |
| SQLite 主库 | `/data/db/backup.db`，另有 `-wal` 与 `-shm` 同目录 | `DB_PATH`、db.Open 的 WAL PRAGMA |
| blob | `/data/blobs/<sha前2位>/<sha>.bin`，内容寻址不可变 | server/internal/storage/blob_store.go |
| tus 暂存 | `/data/blobs/staging/<tusId>.part` | `STAGING_ROOT`、BlobStore.StagingPath |

两处必须留意的契约现状：

1. openapi.yaml 的 servers 写的是 `https://nas.local/api/v1` 与 `https://tailscale-ip/api/v1`，而当前 gin 服务直接监听明文 HTTP，compose 未带 TLS 终止。局域网链路目前是 `http://<NAS局域网IP>:8080/api/v1`，外网链路靠 Tailscale 自身加密。补齐自签 CA HTTPS 反向代理是第 7 节记分卡的安全维度补救项，落地前需把 `BASE_URL` 改为 https。
2. `tests/e2e/verify.sh` 原先会把 `/api/v1` 剥掉后请求 `/health`，与真实路由不一致；该问题已由 QA 在 Phase 4 修正为 `$BASE_URL/health`（BASE_URL 本身含 /api/v1）。本目录的 compose healthcheck 与 `VERIFY-DEPLOY.sh` 一律按真实路由 `/api/v1/health`。

## 3. 前置条件（在 NAS、Mac、iPhone 上分别确认）

NAS 侧：

- 群晖 DSM 7.x 的 Container Manager，或威联通 QTS 5.x 的 Container Station，均需 Compose v2（`docker compose version` 可执行）。
- 构建阶段要拉 `golang:1.22-alpine` 与 `alpine:3.20`，并执行 `go mod tidy`（本仓库不含 go.sum），构建机必须能访问 Go 模块代理与镜像仓库。若 NAS 无法联网，先在能联网的机器上 `docker build` 并把镜像导出为 tar 再导入 NAS，这一步本环境未实测。
- 存储池预留至少相册规模的 1.2 倍空间：blob 与 WAL 都会增长，staging 里未完成的 `.part` 占用同等字节。
- 一个 NAS 本地 SSD 卷上的目录放 SQLite（禁止 NFS/SMB 网络挂载，SQLite 文件锁会失效），一个 RAID 存储池目录放 blob。
- 路由器不做 8080 端口转发，NAS 防火墙只允许局域网网段与 Tailscale 网段 `100.64.0.0/10` 访问 8080。

其余设备：

- 一台 Mac 装 Xcode 15+，一根 USB 线，用于侧载与每周重签（见 SIDELOAD-GUIDE.md）。
- iPhone iOS 16+，装 Tailscale App，与 NAS 登录同一 tailnet。
- 家里 WiFi，首备全程在局域网完成（技术调研 W6：500GB 外网首备不现实）。

## 4. 部署步骤

以下每步开头标注执行位置。所有 `docker compose` 命令都在 `deploy/` 目录下执行，compose 会自动读取同目录的 `.env`。

### 步骤 0（在 NAS 上执行）准备目录与属主

```bash
# 把路径换成你 NAS 上真实的 SSD 卷与 RAID 池路径
mkdir -p /volume1/docker/photobackup/db /volume1/docker/photobackup/blobs/staging /volume1/docker/photobackup/backups
ls -nd /volume1/docker/photobackup/db /volume1/docker/photobackup/blobs
```

记下输出的 UID 与 GID，填进 `PUID` / `PGID`，并把目录属主改成同一个值：

```bash
chown -R 1026:100 /volume1/docker/photobackup
```

容器内 `USER 10001:10001`，compose 用 `user: "${PUID}:${PGID}"` 覆盖，两者必须一致，否则会出现 SQLite 无法建库或 blob 无法落盘的权限错误。

### 步骤 1（在 NAS 上执行）复制并填写 .env

```bash
cd /volume1/docker/photobackup/deploy
cp .env.example .env
# 编辑 .env：填 NAS_SSD_DATA_PATH、NAS_RAID_BLOB_PATH、PUID、PGID、HOST_BIND_IP、IMAGE_TAG
```

`PAIR_CODE` 保持为空，服务启动时随机生成 6 位一次性码，明文只出现在启动日志，不写入任何文件。`.env` 不提交版本库，本目录 `deploy/.gitignore` 已排除；日志里含配对码明文，查看 `docker compose logs` 需要 NAS 管理员权限。

### 步骤 2（在 NAS 上执行）构建并启动

```bash
cd /volume1/docker/photobackup/deploy
docker compose up -d --build
docker compose ps
docker images iphone-photo-backup
```

`docker images` 输出里的 TAG 即 `IMAGE_TAG`，记入部署记录，回滚时要用到。构建上下文是仓库根目录 `..`，只把 `server/` 拷入构建阶段，交付文档与 ios 源码不进镜像。

### 步骤 3（在 NAS 上执行）读取一次性配对码

```bash
docker compose logs --tail 100 backup
```

在 JSON 日志里找 `"msg":"one-time pairing code"` 这一行，取 `"code"` 字段的 6 位数字和 `"expires_at"`。配对码默认 300 秒有效、单次使用、配对成功即失效；服务重启会生成新码，旧 token 存在 `devices` 表里不受影响。

### 步骤 4（在 NAS 或开发机 bash 上执行）健康检查与自检

```bash
curl -fsS http://127.0.0.1:8080/api/v1/health
# 期望 {"status":"ok","version":"1.0.0"}
# 127.0.0.1 只在 NAS 本机有效；开发机上换成 NAS 局域网 IP 或 Tailscale 地址。

cd /volume1/docker/photobackup/deploy
chmod +x VERIFY-DEPLOY.sh
BASE_URL=http://127.0.0.1:8080/api/v1 PAIR_CODE=<步骤3读到的6位码> ./VERIFY-DEPLOY.sh
```

`VERIFY-DEPLOY.sh` 依次断言 health、配对、tus OPTIONS、Range 下载、stats、未认证 401，任一硬断言失败立即以非 0 退出。全新部署没有 ready 资源时，Range 206 一项记为 `[SKIP]`，首次备份完成后设 `RANGE_RESOURCE_ID=<已ready资源id>` 复跑。脚本只做 HTTP 层自检，不替代真机零丢失验证。

同时确认容器健康状态：

```bash
docker compose ps
docker inspect --format '{{.State.Health.Status}}' iphone-photo-backup
```

### 步骤 5（在 NAS 与 iPhone 上执行）Tailscale 接入

1. 在 NAS 上安装 Tailscale 套件或用 tailscale 容器，以同一 tailnet 登录，开启 MagicDNS。若 Tailscale 以容器方式运行，注意它与本服务不是同一网络命名空间，`HOST_BIND_IP=0.0.0.0` 加 NAS 防火墙规则是更稳妥的接入方式。
2. iPhone 装 Tailscale App 并登录同一 tailnet，开启 MFA，按个人自用最小授权配置 ACL。
3. 在 NAS 上 `tailscale status` 记录 NAS 的 100.x.y.z 地址或 MagicDNS 主机名；在 iPhone 上确认能访问 `http://<Tailscale地址>:8080/api/v1/health`。
4. 外网链路只用于增量与下载。Tailscale 走中继时速度受限，应在 App 内提示当前为中继。
5. 复核路由器无 8080 端口转发，NAS 防火墙未放行公网来源。零开放端口指公网无入口，不是服务不监听端口。

### 步骤 6（在 Mac + Xcode + iPhone 上执行）侧载与配对

按 `SIDELOAD-GUIDE.md` 完成 Xcode 真机运行，然后：

1. iPhone 打开 App，首次在 Onboarding 输入 NAS 地址（局域网填 `192.168.1.10:8080`，外网填 Tailscale 地址或主机名）与步骤 3 的 6 位配对码。
2. 配对成功后 token 一次性返回并存 iOS Keychain，服务端只存 token 的 SHA-256；配对码只存哈希，配对后立即失效。
3. 系统设置到照片，选「所有照片」。有限权限会触发顶部横幅提示覆盖不全（AC-12），不能继续做全量备份。

### 步骤 7（在 iPhone 上执行，必须在家里的 WiFi）首次局域网全量备份

1. 全程前台运行、屏幕常亮、App 不切后台，可暂停续跑（技术调研 W1 与 AC-14，不承诺锁屏后台全量）。
2. 若开了 iCloud 优化储存，`isNetworkAccessAllowed=true` 会逐项拉回原件，首备时长不可控（W7），进度持久化与断点续传由 tus offset 保证。
3. 实况照片按 `.photo` 加 `.pairedVideo` 原子备份；只到齐一个资源时资产停在 partial，UI 显示「部分备份」，不得标 ready 或静默降级为静态图（AC-09、AC-11）。
4. 备份完成后在设置里的校验报告核对总数、实况数、通过数、失败清单（AC-08），并跑一遍 `GET /api/v1/stats` 对照。
5. 记录首备耗时与吞吐，用于核验 SPEC 第 10 节的局域网不低于 30MB/s 指标。
6. 首备后复跑 `VERIFY-DEPLOY.sh` 覆盖 Range 206，并做一次真机还原：删除本地一张实况，从 App 下载原图写回相册，长按确认有动态与声音、GPS 与拍摄时间一致、分辨率一致（AC-01、AC-02）。

### 步骤 8（在 iPhone 上执行，外网）增量与下载

1. 把 App 的 NAS 地址切到 Tailscale 地址或 MagicDNS 主机名，在开发机上确认 `curl -fsS http://<Tailscale地址>:8080/api/v1/health` 可达（当前是明文 HTTP，链路加密由 Tailscale 提供；补齐 HTTPS 反代后改为 https）。
2. 外网只做增量同步与按需下载，不发起 500GB 首备（W6）。
3. 走中继时增量包也会变慢，App 应提示当前为中继；大流量操作回家切局域网。

## 5. 回滚步骤摘要

完整步骤见 `ROLLBACK.md`。最小可执行路径：

1. 在 NAS 上 `docker compose stop backup`，先做一次停服一致性备份（第 6 节）。
2. 编辑 `deploy/.env`，把 `IMAGE_TAG` 改成上一版本标签，例如从 `1.0.1` 改回 `1.0.0`。
3. `docker compose up -d`（不要加 `--build`，用本地已保留的旧 tag 镜像）。
4. 跑 `VERIFY-DEPLOY.sh` 与 `/api/v1/stats`，比对回滚前后资产数与 sizeBytes。
5. 若伴随 SQLite 损坏或 schema 不兼容，才走 `ROLLBACK.md` 的 SQLite 恢复与 blob 完整性校验流程。

当前数据库只有 `001_init.sql`（`user_version=1`），没有破坏性迁移；blob 内容寻址且不可变，所以纯代码回退不需要改数据。

## 6. 备份策略（SQLite 与 blob 一致性）

数据丢失等于产品不可用。上线前必须确认备份已生效。

一致性关键点：SQLite 主库与 WAL/SHM 三文件必须来自同一时间点；blob 按 SHA-256 寻址、`complete` 时用 `os.Rename` 从 staging 原子提升，已入库 blob 不会再被改写；DB 的 `resources.storage_path` 指向 blob。因此「停服后同时拷贝 DB 与 blob 分片」或「NAS 存储池快照」才是有效的一致性备份，运行中单独 cp 主库不算。

方案 A（推荐，NAS 支持 Btrfs 快照时）：对 `/volume1/docker/photobackup` 整个目录用群晖 Snapshot Replication 或威联通存储快照做每日快照，天然同一时间点一致，保留 7 天。恢复时按 ROLLBACK.md 整目录回滚。

方案 B（无快照功能时）：在 NAS 上放每日脚本，crontab 为 `0 3 * * * /volume1/docker/photobackup/backup-daily.sh`。脚本用 `cp -al` 对 immutable blob 做硬链接，不重复占用 500GB 空间（前提是 backups 目录与 blobs 在同一卷）。

```bash
#!/bin/bash
# backup-daily.sh 在 NAS 上执行；本环境未实测
set -euo pipefail
ROOT=/volume1/docker/photobackup
STAMP=$(date +%Y%m%d_%H%M%S)
DEST="$ROOT/backups/$STAMP"
KEEP_DAYS=7
mkdir -p "$DEST/db" "$DEST/blobs"
cd "$ROOT/deploy"
docker compose stop backup
for f in backup.db backup.db-wal backup.db-shm; do
  if [ -f "$ROOT/db/$f" ]; then cp -a "$ROOT/db/$f" "$DEST/db/"; fi
done
for d in "$ROOT"/blobs/[0-9a-f][0-9a-f]; do
  if [ -d "$d" ]; then cp -al "$d" "$DEST/blobs/"; fi
done
docker compose start backup
find "$ROOT/backups" -mindepth 1 -maxdepth 1 -type d -mtime +$KEEP_DAYS -exec rm -rf {} +
```

要点：

- 停服窗口是唯一的一致性保证；`stop_grace_period: 15s` 覆盖服务内 10s 优雅关闭超时，避免打断在途请求。
- 不备份 `blobs/staging/`：里面是未完成分片，属于可丢弃的临时状态，恢复后由客户端 HEAD 对齐 offset 续传。
- 每日备份、保留 7 天，与部署规范的备份频率表一致。
- 每月 1 次恢复演练：随机取一个备份目录，用 `sqlite3 "$DEST/db/backup.db" "PRAGMA integrity_check;"` 验证（NAS 无 sqlite3 时按 ROLLBACK.md 的替代法），并抽查 blob 的 sha256sum 与文件名一致。
- 日志与备份目录的磁盘占用一起纳入 NAS 容量告警；compose 已把 json-file 日志限制为 3 个 10MB 文件轮转。

## 7. 生产就绪记分卡评级

依据知识库 `01-standards/production-readiness-scorecard.md` 的 7 维 3 档矩阵，总档取各维最低档。本节是部署资产的静态评级，不是上线放行判定，也不代表实测达标：QA 的权威口径见 `tests/README.md` 第 8 节与 `DELIVERY.md`，因目标环境实测未执行，生产就绪总档为「未达 Bronze，不予评级达标」，上线门禁不满足。评级日期 2026-12-19，责任人：卜宕机（运维）、QA、用户（目标环境执行方），目标档 Silver，复评期限：首次 NAS 部署并完成真机首备后。

| 维度 | 静态档位 | 证据 | 到 Silver 的缺口与补救计划 |
|---|---|---|---|
| 测试 + 回归 | Bronze | `tests/backend`、`tests/ios`、`tests/e2e/verify.sh`、`deploy/VERIFY-DEPLOY.sh` 资产齐；`go test ./...`、`xcodebuild test`、真机 E2E 均未执行 | 在目标环境跑通契约测试与回归集，把结果写进门禁；责任人 QA + 用户，期限首备后一周 |
| 契约 | Silver | openapi.yaml 3.0.3 契约先行、前后端对照、错误码统一 40100/40101/40900/41300/41600/42200/42900 | 已闭环：`tests/e2e/verify.sh` 的 health 路径已于 Phase 4 修正为 `/api/v1/health`（BASE_URL 含 /api/v1，直接拼 /health），与 compose healthcheck、VERIFY-DEPLOY.sh、routes.go 一致 |
| 安全 | Bronze | 配对码 + Bearer + Tailscale 网络隔离、非 root、cap_drop ALL、no-new-privileges、密钥不入库、限流与 tus 限额到位 | 局域网仍是明文 HTTP，与 openapi.yaml 的 https servers 不一致；补自签 CA HTTPS 反向代理或 Tailscale HTTPS 证书，并在目标环境核验 go.sum 依赖存在性；责任人运维 + 用户，期限首次启用外网前 |
| 无障碍 | Bronze | SwiftUI 系统语义色、Dynamic Type、SF Symbols | 需 Xcode Accessibility Inspector 对比度扫描与 VoiceOver 真机走查；责任人前端 + 用户 |
| 性能 | Bronze | 设计上分页、索引、16 MiB 分片、超时到位 | 30MB/s 首备吞吐、10 万项增量小于 5 分钟、首屏小于 2s 三项均未压测；首次局域网首备记录实测值；责任人用户 + QA |
| 可观测 | Bronze | slog JSON 结构化日志、容器 healthcheck、日志轮转 | 缺关键指标 SLI/SLO 与告警；补 NAS 资源与容量告警、health 与 stats 定时采集；本项目为本地 NAS，Sentry/Vercel Analytics 不适用 |
| 发布安全 | Bronze | 版本化镜像 tag、回滚预案、每日一致性备份脚本齐 | 回滚演练与备份恢复演练未做、无渐进发布与自动回滚；按 ROLLBACK.md 各演练一次；责任人用户 + 运维 |

静态总档：Bronze（取各维最低档，其中契约维为 Silver）。但档位达标以实测证据为前提，接入 QA 权威口径后的生产就绪总档为「未达 Bronze」：`go test ./...`、`xcodebuild test`、真机 E2E、NAS 部署自检均未执行，`tests/README.md` 第 8 节明确要求实测后填写、不得预填达标。因此当前不做上线放行：上线判定需同时满足冒烟通过、功能通过率 100%、P0=0、回归率 0、反作弊通过、生产就绪总档不低于 Silver，当前均缺目标环境证据。遗留项、责任人、期限已在上表留痕，每次关键改动后重算受影响维度。

## 8. 知识库对照（部署方案选型依据）

- `01-standards/production-readiness-scorecard.md`：第 7 节按 7 维乘 3 档矩阵逐维评级，总档取最低，标明未达 Silver 的维度与补救计划，满足门禁。
- `architecture/mvp-stack.md`：后端矩阵 Gin(Go) 与数据库矩阵 SQLite（嵌入式/桌面端）与本方案一致；部署矩阵里 Docker + 云服务器一栏的通用 Docker 落地被采纳，Vercel / CloudBase / Railway 因 SPEC 第 3 节「第三方云托管」「数据只在用户自己 NAS」红线全部排除；未选 PostgreSQL，因个人自用单文件 WAL 足够且 NAS 内存有限（技术调研 2.2、2.3）。
- `cost-models/development-costs.md` 隐性成本对照：服务器每月 100-500 元归零（NAS 自备，待机约 6W 电费）；域名与 SSL 每年 100-300 元归零（Tailscale MagicDNS，无公网域名）；App Store 开发者每年 99 美元归零（ADR-011 免费侧载）；运维监控归零（NAS 自带通知 + 日志轮转）。代价是每周约 10 分钟重签的人工成本与 7 天签名过期风险，用户已在 ADR-011 明确接受。综合月费为 0，是三个候选里最具性价比且唯一符合数据自主红线的方案。

## 9. 本环境未实测清单

以下项目在 Windows 编写环境一律未执行，必须在用户自己的 NAS、Mac、iPhone 上执行并留存输出，不得声称已通过：

1. `docker compose up -d --build`：官方 Go 1.22 镜像与 alpine 3.20 镜像拉取、`go mod tidy` 联网生成 go.sum、镜像体积与构建耗时。
2. `PUID`/`PGID` 与 NAS 目录属主的匹配、SSD 卷与 RAID 池的绑定挂载、SQLite WAL 在本地 SSD 上的行为。
3. compose healthcheck、`docker inspect` 健康状态、`VERIFY-DEPLOY.sh` 六项断言（含 Range 206 复跑）。
4. Tailscale 在 NAS 上的安装与登录、MagicDNS、ACL、直连与中继判定、iPhone 外网可达性。
5. Xcode 侧载、每周重签、常见签名错误处置、iPhone 配对与 Keychain 写入。
6. 首次 500GB 局域网全量备份、断点续传、部分备份态、真机 Live Photo 长按还原与 EXIF/GPS 核对。
7. 每日备份脚本、每月恢复演练、blob sha256 完整性校验、镜像 tag 回退演练。
8. 局域网 HTTPS 反向代理（当前方案未落地，属安全维度补救项）。
9. 吞吐、增量扫描耗时、首屏耗时、NAS 功耗与容量增长等全部性能指标。

## 10. 部署前检查清单

- [ ] `.env` 由 `.env.example` 复制，已填 NAS 路径与 PUID/PGID，`.env` 未提交、未在镜像内
- [ ] `PAIR_CODE` 为空，配对码只在启动日志出现，日志访问受 NAS 管理员权限控制
- [ ] SQLite 目录在本地 SSD 卷，blob 与 staging 同在 RAID 池卷内，目录属主与 PUID/PGID 一致
- [ ] 首次迁移 `001_init.sql` 由服务启动时自动执行，`user_version` 为 1
- [ ] healthcheck 指向 `/api/v1/health` 且容器状态为 healthy
- [ ] `VERIFY-DEPLOY.sh` 在目标环境跑过，SKIP 项在首备后复跑
- [ ] 核心用户流程走通：配对、登记双资源、tus 续传、complete 校验、Range 下载、stats
- [ ] 每日备份策略生效，保留 7 天，恢复演练已排期
- [ ] 旧版本镜像 tag 保留在本地，`IMAGE_TAG` 可回退
- [ ] 路由器无端口转发，NAS 防火墙只放行局域网与 Tailscale 网段
- [ ] 局域网 HTTPS 落地后，把 `BASE_URL` 与 App 内地址改为 https 并复评安全维度
