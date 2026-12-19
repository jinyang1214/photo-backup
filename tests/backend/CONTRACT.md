# 后端测试契约说明（QA → 后端开发）

> 本目录测试由 QA 从 Spec/契约反推编写（独立测试作者），**测试定义接口契约，开发按此实现**。
> 测试通过 `httptest` 黑盒调 HTTP，只依赖 `openapi.yaml` 的可观测行为；下方列出需要后端提供的**最小支撑点**（编译/seed 用）。
> 若签名不同，**只需调整测试文件顶部的适配包装 / helpers，断言不变**。

---

## 1. 被测业务接口（生产代码须提供）

| 接口 | 位置 | 语义依据 | 被哪些用例调用 |
|------|------|----------|----------------|
| `service.RecomputeAssetStatus(required []ResourceSnapshot) (status, assetSHA string)` | `internal/service` | database.md §4.2 步骤4 | BE-STATUS-01~07 |
| `service.ResourceSnapshot{Status, SHA256 string; IsRequired bool}` | `internal/service` | database.md §2.3 | 同上 |
| `service.VerifyUpload(expectedSize int64, expectedSHA string, uploadedSize int64, checksum string) error` | `internal/service` | database.md §4.2 步骤2 | BE-CHK-03~06 |
| `service.ErrChecksumMismatch error` | `internal/service` | code 42200 | BE-CHK-04~06 |
| `api.ErrorCodeForHTTP(httpStatus int) int` | `internal/api` | technical-research §7.3 | BE-ERR-01/02 |
| `api.CodePairFailed = 40101`, `api.CodeUnauthorized = 40100` | `internal/api` | openapi PairFailed/Unauthorized | BE-ERR-03 |
| `api.NewRouter(deps Deps) http.Handler` | `internal/api` | SPEC §5 全部端点 | 所有 httptest 用例 |

## 2. 测试支撑点（建议以 `//go:build testhelper` 或 `_test` 导出文件提供）

| 支撑函数 | 语义 | 被哪些用例调用 |
|----------|------|----------------|
| `api.Deps` | 依赖集合（DB/blob store/config 等），`NewRouter` 入参 | 全部 httptest |
| `api.NewTestDeps(t) (Deps, cleanup func())` | 建临时 SQLite（`:memory:` 或临时文件）+ 临时 blob 目录，返回清理函数 | 全部 httptest |
| `api.SeedDevice(t, deps) string` | 建一台已配对设备，返回 token | newClientsServer |
| `api.SeedReadyResource(t, deps, bytes) (resourceID, token, etag string)` | 建一条 ready 资源 + 对应 blob（内容寻址），etag=`"sha256"` | BE-RANGE-01~06、BE-TX-06 |
| `api.NewTestPairCode(t) string` | 生成一个未使用的一次性配对码 | BE-API-01 |
| `api.SeedOtherDeviceAsset(t, deps) (assetID, tokenB string)` | 在另一设备下建资产（越权测试用） | BE-API-03 |
| `api.SeedManifestAsset(t, deps)` | 预置一条含 exif_json/content_identifier 的 ready 资产 | BE-STAT-02 |
| `api.SeedFailedResource(t, deps, type string, isRequired bool)` | 预置一条 failed 资源（必需/可选） | BE-STAT-03/04 |
| `api.SeedResourceForUpload(t, deps, id, sha string, size int64) string` | 建一条 pending 资源供 POST /uploads 绑定，返回 token；要求属本设备、size/sha 匹配 | BE-TX-03 |
| `api.PatchUpload(t, baseURL, uploadURL, token string, content []byte)` | 按 tus 把原始字节写满会话（Upload-Offset:0 + application/offset+octet-stream），断言 204 | BE-TX-05/08 |

> 说明：这些支撑点**不影响生产逻辑**，仅让黑盒测试能构造确定性的初始状态。推荐放独立测试包（后端已落地为 `server/internal/apitest/seed.go`）并配合适配包装。
>
> **seed 幂等要求（踩坑沉淀）**：同一测试可能先后调用多个 seed 辅助（如 BE-TX-03 先 `newClientsServer` 已 seed 设备，再 `SeedResourceForUpload` 内部又 seed 同一设备）。所有 seed 辅助（尤其 `seedDevice`）必须用 `INSERT OR IGNORE` 等幂等写入，否则主键冲突导致用例恒红。后端已据此改为幂等。
>
> **complete 用例夹具要点（零丢失闸门）**：服务端 `complete` 会对 staging 原始字节复算 SHA-256 并与登记值比对。因此 `BE-TX-05/08` 必须：①登记时 `sha256` = 待上传内容的真实哈希（由测试侧 `raw100()` 独立计算）；②complete 前先 `PatchUpload` 把该内容写满会话（否则 `session.Offset != uploadedSize` 返回 409）。`BE-TX-03` 的 `Upload-Metadata` 各值必须为**合法 base64**（decode 后 sha256 才是 64-hex），否则 400。这些是夹具与真实上传流程的对齐，断言未改动。

## 3. 运行方式（目标环境）

```bash
cd server
go test ./... -count=1 -race
go test ./internal/... -coverprofile=cover.out
go tool cover -func=cover.out | tail -1   # 目标 ≥80%
```

## 4. 反作弊承诺

- 本目录零 `skip` / `xfail` / `.only` / `t.Skip`。
- 所有断言期望值来自 Spec（用例注释标注出处），期望哈希由 `helpers_test.go` 独立算法计算，不调用被测业务代码。
- 变异加固点已用注释标出（BE-STATUS-04 空必需集、BE-STATUS-06 可选失败不冒泡、BE-RANGE-03 后缀边界）。
