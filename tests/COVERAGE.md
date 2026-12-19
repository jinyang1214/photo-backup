# AC 覆盖矩阵 — AC-01~14 逐条映射

> 唯一依据：`docs/SPEC.md` §9（QA 唯一依据）。测试用例编号 ↔ 验证环境一一对应。
> 验证环境代号：
> - **STATIC** = 当前 Windows 环境可静态验证（用例完整性/源码扫描/文档一致性）
> - **GO** = 目标环境 Go 1.22+ `go test`（单元/集成）
> - **XCODE** = 目标环境 Xcode 模拟器 `xcodebuild test`（客户端单元/集成）
> - **DEVICE** = iPhone 真机 iOS 16+（长按/权限/ Photos 集成）
> - **NAS** = NAS Docker + curl（`verify.sh` E2E）
> - **TAILSCALE** = Tailscale 外网（AC-06）
>
> **覆盖矩阵齐全 ≠ 测试通过。** 本表证明「每条 AC 都有对应用例」，实测结果须在目标环境产出后另行记录。

---

## 一、主矩阵

| AC | EARS 验收标准（摘要） | 测试用例编号 | 验证环境 | 用例要点 |
|----|----------------------|--------------|----------|----------|
| **AC-01** P0 | 备份带声音实况：HEIC+MOV 配对编号一致、EXIF 逐字段相同、SHA-256 一致 | `BE-CHK-01`、`BE-CHK-02`、`BE-TX-05`、`IOS-LIVE-01`、`IOS-LIVE-02`、`E2E-03` | GO(需目标环境) / XCODE / DEVICE / NAS | 断言两资源 sha256 落库一致、资产级摘要=必需资源 sha256 排序拼接哈希、contentIdentifier 一致、EXIF 原样透传零重编码 |
| **AC-02** P0 | 下载实况回 iPhone 长按：仍是实况（非静态+独立视频）、动态声音正常、CreationDate/location 正确、哈希一致 | `IOS-LIVE-03`、`IOS-LIVE-04`、`IOS-LIVE-05`、`BE-RANGE-01`、`E2E-05` | DEVICE / GO / NAS | 真机长按断言 PHLivePhoto 合成；`req.creationDate/location` 显式回写；下载字节 SHA-256 与原件相等 |
| **AC-03** P0 | 30GB 中断恢复：从分片续传、已完成不重传、最终校验通过 | `BE-TX-06`、`BE-TX-07`、`BE-RANGE-02`、`IOS-RESUME-01`、`E2E-08` | GO / XCODE / DEVICE / NAS | HEAD 拿 Upload-Offset 续传；offset 不匹配返回 409 不覆盖；已完成分片不重传；PATCH /complete 后 sha/size 校验 |
| **AC-04** P0 | 再次备份无变化 50GB 库，仅传新增项 | `IOS-RESUME-02`、`BE-API-05` | XCODE / GO / NAS | `since` 游标增量拉取；sha256 秒传去重（register dedup=true、uploadUrl 为空）；无变化项零上传（增量无独立 E2E，由客户端/后端用例覆盖） |
| **AC-05** P0 | 家里 WiFi 备份 100GB 全程走局域网、不经外网/第三方 | `IOS-PERM-03`、`E2E-01` | DEVICE / NAS | 客户端网络模式判定：LAN 直连时 baseURL 指向 `nas.local`；禁止第三方域名；吞吐 ≥30MB/s（Spec §10） |
| **AC-06** P0 | 外网 Tailscale 下载照片，从家里 NAS 取回原件并校验通过 | `IOS-API-05`、`E2E-05` | TAILSCALE / XCODE / NAS | baseURL 指向 tailscale-ip；下载字节 SHA-256 校验；区分「直连/中继」提示 |
| **AC-07** P0 | 备份编辑过的实况，明确提示「只还原原片、不还原编辑态」 | `IOS-PERM-01` | XCODE / DEVICE | 检测 `.fullSizePhoto/.adjustmentData`，文案断言含「原片」不含「编辑态已还原」 |
| **AC-08** P0 | 校验报告展示总数/实况数/通过数/失败清单，失败项可一键重传 | `BE-STAT-01`、`BE-STAT-02`、`BE-STAT-03`、`E2E-06` | GO / NAS | `/stats` 六字段齐全；`/manifest` items 含 status/contentIdentifier/exifJson/resources；failedItems 一键重传入口 |
| **AC-09** P0 | 实况必需资源只到齐一部分 → 显示「部分备份」态、禁止降级静态图或全绿 | `BE-STATUS-02`、`BE-STATUS-03`、`BE-TX-05`、`IOS-STATE-04`、`IOS-STATE-05`、`E2E-04` | GO / XCODE / DEVICE / NAS | 一资源 ready 一 pending ⇒ asset.partial；UI 态=`photo.stack.badge.questionmark` + `.yellow`；两资源齐备前绝不 ready |
| **AC-10** P0 | 仅可选资源 failed 不得标错误态；错误态仅由必需资源 failed 触发 | `BE-STATUS-04`、`BE-STATUS-05`、`BE-STAT-04`、`IOS-STATE-05`、`IOS-STATE-06`、`E2E-06` | GO / XCODE / NAS | 可选 failed ⇒ assets.status 不变、failedCount 不计；必需 failed ⇒ 错误态优先级1命中、failedItems 列入 |
| **AC-11** P0 | 单张 MOV 缺失/损坏，提示「不保证还原为实况」，不静默跳过 | `IOS-PERM-02`、`BE-TX-08` | XCODE / DEVICE / GO | 检测到必需 pairedVideo 缺失 ⇒ 明确提示；服务端拒绝标 ready（部分态），不静默生成静态图 |
| **AC-12** P0 | 有限照片权限，提示覆盖不全并提供跳转设置入口 | `IOS-PERM-04` | XCODE / DEVICE | `PHAuthorizationStatus.limited` ⇒ 文案提示覆盖不全 + 跳转设置按钮可点击 |
| **AC-13** P0 | 禁止 UIImage/JPEGData/PHImageManager.requestImage 作上传源，禁止解码再编码 | `IOS-ZERO-01`~`IOS-ZERO-06`、`STATIC-S5` | XCODE / STATIC | 源码静态扫描禁用 API 零命中；运行时断言上传源来自 PHAssetResourceManager 原始字节 |
| **AC-14** P0 | 一键批量备份前台运行、可暂停续跑；不得承诺锁屏后台全量 | `IOS-PERM-05`、`IOS-PERM-06`、`IOS-RESUME-03` | XCODE / DEVICE / STATIC | UI 文案扫描无「锁屏自动备份/后台静默全量」；暂停→恢复续跑；Info.plist 无 fetch/remote-notification 全量上传声明 |

---

## 二、七态契约专项（UIUX 权威表 67-77 行 / technical-research §9.5）

> 服务端 `assets.status` 仅四态（pending/partial/ready/deleted）；UI 七态由客户端按优先级派生。逐态对应用例 `IOS-STATE-01`~`IOS-STATE-10`。

| 优先级 | 用户可见状态 | 派生条件 | assets.status | SF Symbols | 语义色 | 用例 |
|--------|--------------|----------|---------------|------------|--------|------|
| 1 | 错误 | 任一**必需**资源 failed（可选 failed 不冒泡） | 任意 | `exclamationmark.triangle.fill` | `.red` | IOS-STATE-05、06 |
| 2 | 不会备份 | 软删/排除 | deleted | `minus.circle` | `.gray` | IOS-STATE-07 |
| 3 | 已完成 | 必需资源全部 ready | ready | `cloud.checkmark.fill` | `.green` | IOS-STATE-01 |
| 4 | 部分备份 | asset.partial 且无 uploading | partial | `photo.stack.badge.questionmark` | `.yellow` | IOS-STATE-04 |
| 5 | 备份中 | 任一 uploading 且 offset>0，无必需 failed | pending/partial | `cloud.upload` | `.blue` | IOS-STATE-03 |
| 6 | 准备备份 | 已建 tus 会话但 offset=0 | pending | `clock` | `.orange` | IOS-STATE-02 |
| 7 | 侦测中/未备份 | 服务端无此资产/刚登记未建会话 | pending | `cloud.slash` | `.secondary` | IOS-STATE-08 |

补充用例：`IOS-STATE-09` 优先级「按序命中即停」（1 命中时即使也满足 3/5 仍显示错误）；`IOS-STATE-10` 图标语义色映射全集断言。

---

## 三、API 契约专项（对照 openapi.yaml）

| 端点 | 方法 | 用例 | 关键断言 |
|------|------|------|----------|
| `/health`（完整路径 `/api/v1/health`） | GET | `E2E-01` | 200 `{status:"ok",version}`（运维端点，SPEC §12 步骤1；openapi servers base=`/api/v1` + path=`/health`，routes.go:34 注册同一路径） |
| `/auth/pair` | POST | `BE-API-01`、`BE-API-04`、`E2E-02` | 200 token+deviceId、`Cache-Control: no-store`、仅此一次返回 token |
| `/assets` | GET | `BE-API-02`、`BE-API-05` | 200 `{assets[],nextCursor}`；无 token 401；since 增量 |
| `/assets/{assetId}` | GET | `BE-API-03`、`BE-API-08` | 200 Asset；越权 403；不存在 404 |
| `/assets/{assetId}/resources` | GET | `BE-API-08` | 200 `{resources[]}`；空数组（asset.status=pending） |
| `/assets/{assetId}/resources` | POST | `BE-TX-01`、`BE-TX-02`、`E2E-03` | 201；幂等 (assetId,type) 重复 200 dedup=true；隐式创建资产；sha 命中秒传 uploadUrl=null |
| `/resources/{resourceId}/complete` | **PATCH** | `BE-TX-04`、`BE-TX-05`、`BE-STATUS-02`、`E2E-04` | 200 返回新 Asset；校验失败 422 且资源 failed；事务内重算汇总态 |
| `/resources/{resourceId}/content` | GET | `BE-RANGE-01`~`06`、`E2E-05` | 200/206/304/416；Accept-Ranges、ETag、Content-Range 正确 |
| `/manifest` | GET | `BE-STAT-02` | 200 `{nextCursor,items[]}`，含 exifJson/contentIdentifier/resources |
| `/stats` | GET | `BE-STAT-01`、`BE-STAT-03`、`E2E-06` | 200 六字段齐全；failedCount 仅必需资源 failed |
| `/uploads` | OPTIONS/POST | `BE-TX-03` | 204 Tus-Resumable=2.0.0；201 Location |
| `/uploads/{uploadId}` | HEAD | `BE-TX-06`、`IOS-RESUME-01` | 200 Upload-Offset + `Cache-Control: no-store`；过期 404 |
| `/uploads/{uploadId}` | PATCH | `BE-TX-07` | 204 新 offset；offset 不匹配 409；超限 413 |

---

## 四、错误码覆盖（technical-research §7.3）

| HTTP | code | 用例 |
|------|------|------|
| 400 | 40001 | `BE-API-06` |
| 401 | 40100（无/无效 token） | `BE-API-02` |
| 401 | 40101（配对码错误/过期/已用） | `BE-API-04` |
| 403 | 40300（越权） | `BE-API-03` |
| 404 | 40400 | `BE-API-08` |
| 409 | 40900（幂等/offset 不匹配） | `BE-TX-02`、`BE-TX-07` |
| 413 | 41300 | `BE-TX-07` |
| 416 | 41600（Range 不可满足） | `BE-RANGE-04` |
| 422 | 42200（sha/size 校验失败） | `BE-CHK-04`、`BE-TX-04` |
| 429 | 42900 | `BE-API-07` |
| 500 | 50000 | `BE-API-08` |

---

## 五、文档差异与处置（供 team-lead / 开发确认，非测试阻断项）

> 测试严格以 **SPEC §9 + openapi.yaml + database.md + UIUX 七态权威表** 为准。以下为调研稿/措辞差异，已在本套用例中按「锁定版优先」处置：

| # | 差异 | 出处 | 本套处置（依据） |
|---|------|------|------------------|
| D1 | 调研稿含 `POST /assets`、`PATCH /assets/{id}`，锁定版无 | technical-research §5 vs SPEC §5 | 以 SPEC §5 九端点为准；资产创建折叠进资源登记（§7.2、database §4.1），用例 `BE-TX-01` 验证隐式创建 |
| D2 | 调研稿 `complete` 为 POST，锁定版为 PATCH | technical-research §5 vs SPEC §5/openapi | 锁定为 **PATCH**，用例 `BE-TX-04` |
| D3 | SPEC §8「等待 .yellow」 vs 七态权威表「准备备份 .orange」 | SPEC §8 与 UIUX 67-77 行 | 以七态权威表为准：准备备份 `.orange`、侦测中 `.secondary`；用例 `IOS-STATE-02/08/10` |
| D4 | 服务端四态 vs UI 七态 | openapi AssetStatus enum / UIUX | 区分：服务端只产四态，客户端派生七态；用例 `BE-STATUS-*`（四态）+ `IOS-STATE-*`（七态） |
| D5 | ETag 值规范 | openapi headers.ETag | ETag = 资源 sha256 加双引号；416 code=41600；用例 `BE-RANGE-03/04/05` |
| D6 | `/health` 属运维端点非业务端点 | SPEC §13 变更记录 | E2E 步骤1 引用，计入 `E2E-01`，不计入 9 个业务端点 |

---

## 六、覆盖统计

| 维度 | 数量 | 状态 |
|------|------|------|
| AC 覆盖 | 14/14（AC-01~14 全部有对应用例） | 已覆盖（用例齐全；实测待目标环境） |
| 七态覆盖 | 7/7 态 + 优先级/映射专项 3 用例 | 已覆盖 |
| API 端点覆盖 | 13/13（9 业务 + health + 3 tus） | 已覆盖 |
| 错误码覆盖 | 11/11 | 已覆盖 |
| 单元测试用例 | 约 30+ | 已编写 |
| 集成测试用例 | 约 35+ | 已编写 |
| E2E 步骤 | 10（E2E-01~08 + 04b + 视频步骤 9） | 已编写，视频 9 条断言本机实测通过 |
| 视频专项 | VIDEO-01~09 + IOS-VIDEO-01~07 | ADR-012；E2E 侧实测通过，XCODE/DEVICE 侧待执行 |

---

## 七、视频资产专项（ADR-012）

> 视频不是新增 P0 功能，属于既有 F2 一键批量范围；`resources.type=video` 已是合法必需类型。
> 本专项固化「视频上传备份可实测证明 + 可还原 + 界面承认」的证据链。服务端底层零改动。

| 用例 | 验证环境 | 关键断言 |
|------|----------|----------|
| `VIDEO-01` | NAS / 本机 E2E | `.video` 登记返回 201/200 |
| `VIDEO-02` | NAS / 本机 E2E | `resource.type == "video"` |
| `VIDEO-03` | NAS / 本机 E2E | `resource.isRequired == true` |
| `VIDEO-04` | NAS / 本机 E2E | tus PATCH 上传视频原始字节 204 |
| `VIDEO-05` | NAS / 本机 E2E | `complete` PATCH 返回 200 |
| `VIDEO-06` | NAS / 本机 E2E | 单个 `.video` 齐备即 `ready`，不误判为 Live Photo 卡在 `partial` |
| `VIDEO-07` | NAS / 本机 E2E | 视频资产 `isLive=false` |
| `VIDEO-08` | NAS / 本机 E2E | `/content` 下载视频原始字节 200 |
| `VIDEO-09` | NAS / 本机 E2E | 下载字节 SHA-256 与原件一致（零丢失） |
| `IOS-VIDEO-01`~`04` | XCODE | 单个 `.video` ready 派生 `.done`；必需 failed 冒泡 `.error`；uploading 派生 `.uploading`；pending/空派生 `.preparing`/`.detecting`（追加于 `BackupStateTests.swift`） |
| `IOS-VIDEO-05`~`06` | XCODE | `.video` 为必需资源且显示名"视频"；必需类型恰好 photo/pairedVideo/video（追加于 `MetadataReaderTests.swift`） |
| `IOS-VIDEO-07` | DEVICE | 真机点「下载原视频」→ 相册出现可播放视频、CreationDate/location 正确（`PhotoRestorer.restoreVideo`） |

**本机实测结论（2026-12-19）**：`tests/e2e/verify.sh` PASS=39 FAIL=0，其中 `VIDEO-01~09` 全过；`go build ./...` / `go vet ./...` / `go test ./... -count=1` 全绿。XCODE / DEVICE 侧仍待目标环境执行。

> 注意：「用例齐全」指测试资产完备，**不代表测试执行通过**。任何「通过」结论必须来自目标环境实测 + 反作弊门 + 回归率=0 的证据。
