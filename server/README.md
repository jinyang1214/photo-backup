# 个人 iPhone 相册备份系统 - Go 服务端

实现依据：`docs/SPEC.md`、`docs/openapi.yaml`、`docs/architecture/database.md`、`docs/architecture/technical-research.md` §7、ADR-001~012。

> **视频资产说明（ADR-012）**：`resources.type` 中的 `video` 是既有合法必需类型，登记 / tus 上传 / 四态派生 / Range 下载 / SHA-256 校验全部类型无关，**本次视频能力补齐未修改任何服务端代码**。客户端侧新增 `VIDEO-01~09` E2E 断言验证该链路，见 `tests/e2e/verify.sh` 步骤 9。

## 1. 环境与前置

- Go 1.22+（编译目标），`CGO_ENABLED=0`
- 依赖：`github.com/gin-gonic/gin`、`modernc.org/sqlite`（纯 Go，无需 CGO）
- 本仓库**不含 `go.sum`**：首次构建须在目标环境执行 `go mod tidy` 生成依赖校验文件

数据库文件必须放在 NAS 本地 SSD 卷，禁止放 NFS/SMB 网络挂载（SQLite 文件锁会失效）。blob 放 RAID 存储池。

## 2. 环境变量

| 变量 | 默认值 | 说明 |
|------|--------|------|
| `LISTEN_ADDR` | `:8080` | 监听地址。生产建议只绑 Tailscale IP + LAN，不暴露公网 |
| `DB_PATH` | `./data/backup.db` | SQLite 文件（WAL 模式） |
| `BLOB_ROOT` | `./data/blobs` | SHA-256 寻址 blob 根目录 |
| `STAGING_ROOT` | `./data/staging` | tus 分片暂存目录 |
| `PAIR_CODE` | 空（启动时随机生成 6 位） | 一次性配对码，仅 6 位数字；明文打印在启动日志 |
| `PAIR_CODE_TTL_SECONDS` | `300` | 配对码有效期 |
| `TUS_MAX_SIZE` | `1099511627776`（1 TiB） | 单文件上传上限，对应 `Tus-Max-Size` |
| `MAX_CHUNK_SIZE` | `16777216`（16 MiB） | 单片上限 |
| `PAGE_SIZE` | `200` | `/assets` 与 `/manifest` 分页大小（1~1000） |
| `LOG_LEVEL` | `info` | `info` / `debug` |
| `CORS_ORIGIN` | `http://localhost:5173` | 允许来源，禁止配置 `*` |

`PAIR_CODE` 明文只在启动日志出现；服务端只存其 SHA-256。配对成功后立即失效，重启服务可生成新码。

## 3. 启动

```bash
cd server
go mod tidy
CGO_ENABLED=0 go build -o bin/server ./cmd/server
PAIR_CODE=123456 ./bin/server
```

Docker：

```bash
cd server
docker compose up -d --build
docker compose logs -f   # 查看启动日志中的一次性配对码
```

## 4. 需在装有 Go 1.22+ 的目标环境执行的验证命令

当前开发环境未安装 Go，以下验证**尚未执行**，必须在目标环境逐条跑通：

```bash
cd server
go mod tidy
gofmt -l .                 # 期望输出为空
go vet ./...
go build ./...
go test ./...              # range / metadata / etag / 必需资源判定单测
```

静态门禁（可在任意环境执行）：

```bash
find . -name '*.go' | xargs wc -l | awk '$1>300{print "OVER:",$0}'
# 期望无 OVER 行
```

## 5. 端到端冒烟（SPEC §12）

```bash
BASE=http://localhost:8080/api/v1

curl -f $BASE/health
# {"status":"ok","version":"1.0.0"}

TOKEN=$(curl -s -X POST $BASE/auth/pair \
  -H 'Content-Type: application/json' \
  -d '{"pairCode":"123456","deviceName":"iPhone"}' | python3 -c 'import sys,json;print(json.load(sys.stdin)["data"]["token"])')

AID=00000000-0000-0000-0000-000000000001

# 登记静态图（hex 需替换为真实 64 位 SHA-256）
curl -s -X POST $BASE/assets/$AID/resources \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d '{"type":"photo","size":1024,"sha256":"aaaa...","isLive":true,"localIdentifier":"C1A2.../L0/001"}'

# tus 能力探测
curl -si -X OPTIONS $BASE/uploads | grep -i tus-resumable

# 上传完成后触发校验（resourceId 取自上一步响应）
curl -s -X PATCH $BASE/resources/<resourceId>/complete \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d '{"uploadedSize":1024,"checksum":"aaaa..."}'

# 只传 photo 不传 pairedVideo 时，asset.status 必须是 partial，绝不能是 ready
curl -s $BASE/assets/$AID -H "Authorization: Bearer $TOKEN"

# Range 下载
curl -si $BASE/resources/<resourceId>/content \
  -H "Authorization: Bearer $TOKEN" -H 'Range: bytes=0-1023'
# 期望 206 + Content-Range + Accept-Ranges + ETag

curl -s $BASE/stats -H "Authorization: Bearer $TOKEN"
```

## 6. 目录结构（依赖只向下）

```
cmd/server/main.go              入口：只装配与优雅关闭
internal/config                 环境变量
internal/apperror               统一错误码（§7.3）
internal/models                 领域结构 + DTO
internal/utils                  纯工具（ID / 时间 / 哈希）
internal/db                     SQLite 连接、WAL、BEGIN IMMEDIATE、嵌入迁移
internal/storage                SHA-256 寻址 blob（只搬运字节）
internal/auth                   一次性配对码
internal/repositories           6 张表的数据访问
internal/services               事务编排、状态机、校验、授权
internal/middleware             认证 / 限流 / CORS / 日志 / 恢复
internal/handlers               参数解析 → service → 响应
internal/routes                 端点挂载
internal/server                 依赖装配
```

铁律：handler 不碰 DB；service 不 import net/http / gin；repository 不含业务规则；单文件 ≤ 300 行。

## 7. 关键实现决策

1. **零字节改写**：服务端无图像/视频解码路径，blob 按 SHA-256 原样落盘，`blobs/<前2位>/<sha>.bin`。`complete` 时服务端对暂存文件再算一次 SHA-256，不符即 `failed` + 42200。
2. **七态边界**：`assets.status` 只写 pending/partial/ready/deleted；UI 七态由客户端按 technical-research.md §9.5 派生。`is_live=1` 时必需集合固定为 `photo + pairedVideo`，缺任一行都不能 ready。
3. **原子汇总**：`complete` 在单 `BEGIN IMMEDIATE` 内完成 校验 → 资源 ready → 重算汇总态 → 清理会话；不存在"先 ready 后异步算汇总"的窗口。
4. **错误态口径**：只有 `is_required=1` 的资源 failed 才进入 `/stats` 的 `failedItems`；可选资源失败只写 resources 行。
5. **资产创建折叠**：无 `POST /assets`，隐式创建发生在 `POST /assets/{assetId}/resources` 的事务内，幂等键 `(device_id, local_identifier)`。
6. **tus 偏移量**：`upload_sessions.offset` 为服务端权威值；HEAD 带 `Cache-Control: no-store`；PATCH 的 `Upload-Offset` 不匹配返回 409；分片只写 staging，`complete` 校验通过后才原子改名。
7. **Range**：支持 `bytes=start-end` / `bytes=start-` / `bytes=-suffix`；多段按整文件 200；越界 416 + `Content-Range: bytes */total`；`If-None-Match` 命中返回 304。ETag 为资源 sha256 加双引号。

## 8. 与文档的差异说明（均为显式裁定）

- **文档冲突已裁定**：`database.md` §5 的 `resources` DDL 没有 `updated_at` 列，但 §4.2 伪代码出现 `updated_at=:now`。实现以可建表 DDL 与 openapi Resource schema 为准，资源更新不写 `updated_at`。
- **扩展字段**：`POST /assets/{assetId}/resources` 的请求体在锁定三字段 `type/size/sha256` 之外，新增可选字段 `localIdentifier / isLive / creationDate / location / exifJson / contentIdentifier`。原因是锁定端点清单里没有写入 EXIF/MakerNote 配对字段的入口，而 F3 校验与 AC-01/AC-02 必须用到这些元数据。不传时服务端用 `assetId` 兜底 `localIdentifier`，并按资源类型推断 `isLive`。这是向后兼容超集，客户端可选择使用。
- **汇总态加固**：`database.md` §4.2 在校验失败时未重算汇总态。实现额外重算，避免"重复 complete 传错 checksum 导致资源 failed 但资产仍 ready"的假象。`register` 成功后也重算，避免先按静态图标 ready、后补登记 `pairedVideo` 时资产残留 ready。

## 9. QA 契约测试对接

QA 的 `tests/backend/` 用例已在本模块内镜像为 `contracttest/`（仅适配 import 路径与 seed 前缀，断言未改）。契约支撑点：

- `internal/services/contract.go`：`RecomputeAssetStatus`、`VerifyUpload`、`ErrChecksumMismatch`、`ResourceSnapshot`
- `internal/domain/status.go`：上述两个纯函数的唯一实现；repository 的汇总态计算也复用它，杜绝两份逻辑漂移
- `internal/api/api.go`：`NewRouter(Deps) http.Handler`、`ErrorCodeForHTTP`、`CodePairFailed`、`CodeUnauthorized`
- `internal/apitest/seed.go`：`NewTestDeps`、`SeedDevice`、`SeedReadyResource`、`NewTestPairCode`、`SeedOtherDeviceAsset`、`SeedManifestAsset`、`SeedFailedResource`

注意：登记 `.photo` 时若**未传 `isLive`**，服务端按 Live Photo 保守处理，缺 `pairedVideo` 时资产停在 `partial`，不会误标 ready（SPEC §12 步骤 4 / AC-11）。静态照片必须显式传 `"isLive": false`，才能在单个 `.photo` ready 后转为 `ready`。

## 10. 已知限制（如实记录）

- 配对码存于进程内存：服务重启后旧码失效，需重新获取。单设备自用场景可接受。
- `go.sum` 未提供，须在联网的目标环境执行 `go mod tidy`。
- 当前开发环境未安装 Go，**未执行** `go vet` / `go build` / `go test`，仅完成静态审查（import 使用、括号配对、行数门禁、类型一致性逐文件核对）。不得据此宣称测试通过。
