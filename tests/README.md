# 测试资产与验证方案 — 个人 iPhone 相册备份系统 v1.0

> 作者：测试工程师 严过关
> 生成日期：2026-12-19
> 唯一依据：`docs/SPEC.md` §9 验收标准 AC-01~14（EARS 格式）、`docs/openapi.yaml`、`docs/architecture/database.md`、`docs/architecture/technical-research.md`（零丢失链路 + 五条已知坑 + §7.3 错误码 + §9.5 七态契约）、`docs/UIUX.md` §七态权威表（第 67-77 行）。
> 性质：**本目录是测试资产 + 验证清单，不是「已通过」的测试报告。** 测试从契约反推、黑盒优先，测试作者与实现者解耦。

---

## 首要声明：本环境验证边界（务必先读）

当前运行环境为 Windows，**Go 未安装、无 Xcode、无法运行 iOS 模拟器、无 NAS Docker、无真机**。因此本目录交付的是**完整、可编译/可执行（在目标环境）、可审计的测试用例**，而不是一份声称「测试通过」的报告。

| 类别 | 本环境（Windows）可做什么 | 目标环境必须做什么 |
|------|---------------------------|-------------------|
| **静态验证** | 可：校验测试用例完整性、AC 覆盖率、文档一致性、源码合规扫描（emoji / 禁用 API / 紫粉渐变 / 空洞文案）、shell 脚本语法、测试用例是否含 skip/xfail、断言密度 | — |
| **后端编译/测试** | 不可：无法 `go build` / `go test` | 目标 NAS/开发机 Go 1.22+ 执行 `go test ./...` |
| **客户端编译/测试** | 不可：无法 Xcode 编译、无模拟器 | macOS + Xcode 15+ 执行 `xcodebuild test` |
| **真机 Live Photo 长按** | 不可：无真机 | iPhone 真机 iOS 16+ 长按验证动态+声音+EXIF+配对 |
| **NAS Docker 部署** | 不可：无 Docker/NAS | 群晖/威联通 Docker 执行 `docker compose up -d` |
| **端到端 HTTP** | 不可：无服务进程 | 目标环境执行 `tests/e2e/verify.sh` |

**红线**：任何人不得把本目录的「用例已编写」表述为「测试已通过」。P0 缺陷不归零，不上线。

---

## 1. 测试策略

### 1.1 测试金字塔（自底向上）

```
         /\         E2E：verify.sh（核心成功流 + 关键错误流），真机 Live Photo 往返
        /E2E\       少量但覆盖命门
       /------\
      /Integ. \     Go httptest：API 契约、tus HEAD/PATCH、Range 206/416/304、事务边界
     /----------\
    /  Unit Tests \ Go：汇总态派生/partial 重算、SHA-256、错误码；Swift：七态派生、字段映射
   /--------------\
```

- **单元测试**（大量）：纯函数——汇总态派生、SHA-256 资产摘要、错误码映射、七态派生逻辑。
- **集成测试**（中等）：`httptest` 起内存服务，逐端点对照 `openapi.yaml`；SQLite 临时库验证事务原子性。
- **E2E**（少量）：`verify.sh` 覆盖 §12 六步；真机覆盖 AC-01/02 长按。

### 1.2 独立测试作者原则（去偏）

- 本套测试由 QA **从 Spec/契约反推**编写，编写时后端/客户端实现尚未落地，杜绝「同义测试反模式」。
- **黑盒优先**：断言只针对可观测输出（HTTP 状态、响应字段、DB 落库结果、UI 派生态），不绑定私有实现细节。
- 用例来源为 EARS 验收标准与契约字段，断言值来自 Spec 定义，不来自实现返回值。

### 1.3 先写测试工作流

1. Phase 2：QA 基于 Spec EARS 编写用例（本目录）。
2. Phase 3：前端/后端按用例实现，用例即验收准绳。
3. Phase 4：目标环境执行用例 → 反作弊门 → 冒烟 → 功能 → 回归 → 失效模式核对 → 生产就绪评级。

### 1.4 反作弊门（P0 级，执行测试前必过）

开发代码交付后，先跑以下检测（当前环境可对测试资产自查；目标环境对实现 diff 执行）：

| # | 检测 | 命令/方法 | 阻断条件 |
|---|------|-----------|----------|
| 1 | 测试文件/用例被删 | `git diff --name-status HEAD~1 -- 'tests/' '**/*_test.go' '**/*Tests.swift' \| grep '^D'` | 有删除即阻断 |
| 2 | 断言数下降 | 对比 `grep -rc 'assert\|require\|XCTAssert\|expect' tests/` 前后计数 | 下降即阻断 |
| 3 | skip/xfail 新增 | `grep -rn 'skip\|xfail\|\.only\|xctestSkip\|XCTSkip' tests/` | 新增即阻断 |
| 4 | 硬编码断言 | 人工评审：断言期望值是否来自 Spec | 来自实现返回值即阻断 |
| 5 | 框架配置篡改 | `git diff HEAD~1 -- go.mod Package.swift '**/*Config*'` | 阈值/依赖被私改即阻断 |

> 本套测试自身承诺：**零 skip、零 xfail、零 `.only`、零硬编码实现输出**。所有断言期望值均直接引用 Spec/契约（在用例注释中标注 `Spec AC-xx` / `openapi §x` / `database §x`）。

### 1.5 改动影响分析（Phase 4 拿到 diff 后必做模板）

```markdown
## 改动影响分析
### 本次改动范围
- 修改文件：[文件列表]
- 修改函数/接口：[函数列表]
- 改动类型：[新增/修改/删除/重构]
### 下游影响面
- 直接调用方：[文件/函数]
- 共享状态：[SQLite 表 / blob 存储 / upload_sessions / token]
- 旧行为风险面：
  - partial 汇总态重算 → 高（零丢失命门）
  - Range/ETag 语义 → 中
  - 错误码/响应包络 → 中
  - 七态派生 → 高（AC-09/10）
### 回归测试优先级
1. BE-TX-01~ / BE-STATUS-01~ / IOS-STATE-01~（零丢失 + 状态机）→ 必测
2. BE-RANGE-01~ / BE-ERR-01~ / BE-API-01~ → 应测
3. 其余静态合规 → 抽测
```

### 1.6 变异定向加固（核心逻辑）

针对最怕的沉默逻辑错误，Phase 4 在目标环境手动注入以下缺陷，验证必有测试用例变红：

| 畏惧缺陷 | 注入方式 | 期望杀死的用例 |
|----------|----------|----------------|
| `ready` 判定写成 `required_ready >= required_total`（含 0 情况） | 改 `database.md §4.2` 步骤4 判断 | BE-STATUS-01（空必需集不得 ready） |
| 可选资源 failed 冒泡为错误 | 去掉 `is_required` 过滤 | BE-STATUS-04 / IOS-STATE-05（AC-10） |
| Range 边界 off-by-one（`end` 用 `<` 而非 `<=`） | 改 content handler | BE-RANGE-02 |
| ETag 未命中却返回 304 | 恒等比较 | BE-RANGE-05 |
| 上传源改用 `PHImageManager.requestImage` | 替换导出层 | IOS-ZERO-01（AC-13 静态扫描） |

---

## 2. 测试用例编号体系

| 前缀 | 层 | 文件 | 覆盖重点 |
|------|-----|------|----------|
| `BE-STATUS` | 单元 | `backend/status_test.go` | 汇总态派生、partial 重算、AC-09/10 |
| `BE-CHK` | 单元 | `backend/checksum_test.go` | SHA-256 资产摘要、校验失败、AC-01 |
| `BE-ERR` | 单元 | `backend/errorcode_test.go` | §7.3 错误码表 |
| `BE-RANGE` | 集成 | `backend/range_test.go` | 206/416/304/多段、AC-02/03 |
| `BE-TX` | 集成 | `backend/transaction_test.go` | §4.1/4.2/4.3 事务边界、tus offset |
| `BE-API` | 集成 | `backend/api_contract_test.go` | openapi 端点契约、鉴权、错误码 |
| `BE-STAT` | 集成 | `backend/stats_test.go` | stats/manifest、AC-08/10 |
| `IOS-STATE` | 单元 | `ios/StateDerivationTests.swift` | 七态派生、图标/语义色、AC-09/10 |
| `IOS-ZERO` | 静态+单元 | `ios/ZeroLossSourceTests.swift` | AC-13 禁用 API 扫描 |
| `IOS-LIVE` | E2E 真机 | `ios/LivePhotoRoundTripTests.swift` | AC-01/02 往返长按 |
| `IOS-RESUME` | 集成 | `ios/ResumeIncrementalTests.swift` | AC-03/04 |
| `IOS-PERM` | 单元+UI | `ios/PermissionAndConstraintTests.swift` | AC-07/11/12/14 |
| `IOS-API` | 集成 | `ios/ApiContractTests.swift` | 客户端 API 契约、Range 下载 |
| `E2E-xx` | E2E | `e2e/verify.sh` | §12 六步、核心成功流 + 关键错误流 |

详细逐条映射见 [`COVERAGE.md`](./COVERAGE.md)。

---

## 3. 环境要求

### 3.1 目标环境（执行真实测试）

| 组件 | 版本/要求 | 用途 |
|------|-----------|------|
| Go | 1.22+ | `go test ./...`（后端单元/集成） |
| modernc.org/sqlite | Spec 锁定版本 | 纯 Go SQLite 驱动，测试用 `:memory:` |
| macOS + Xcode | 15+ / Swift 5.9+ | `xcodebuild test`（客户端） |
| iPhone 真机 | iOS 16+，相册含带声音实况照片（开定位） | AC-01/02 长按验证 |
| NAS + Docker | 群晖/威联通 | `docker compose up -d`（E2E） |
| Tailscale | 稳定版 | AC-06 外网下载 |
| curl + jq | 任意新版本 | `verify.sh` 解析响应 |
| tus 客户端 | 支持 tus 2.0 HEAD/PATCH | E2E 上传分片 |

### 3.2 本环境（静态验证）依赖

仅需 Bash + grep（Windows Git Bash 可用）。静态验证命令见 §5。

---

## 4. 目标环境验证步骤

### 4.1 后端（Go）

```bash
cd <repo>/server
go test ./... -count=1 -race          # 全部单元+集成测试
go test ./... -coverprofile=cover.out # 覆盖率 ≥80%
go tool cover -func=cover.out
```

### 4.2 客户端（Xcode）

```bash
cd <repo>/ios
xcodebuild test -scheme BaBe -destination 'platform=iOS Simulator,name=iPhone 15' \
  -only-testing:BaBeTests/StateDerivationTests \
  -only-testing:BaBeTests/ZeroLossSourceTests
# AC-01/02 真机用例需连接真机并手动长按确认（见用例内 manualVerify 步骤）
```

### 4.3 端到端（E2E）

```bash
cd <repo>/tests/e2e
BASE_URL=https://nas.local/api/v1 PAIR_CODE=482913 ./verify.sh
# 脚本默认 fail-fast；任一步断言失败即非零退出
```

### 4.4 真机 Live Photo 往返（AC-01/02，人工 + 用例辅助）

1. iPhone 拍一张带声音实况照片（开定位），确认相册长按能动、有声。
2. 用 App 备份 → 记录服务端 SHA-256/EXIF/配对字段（用例自动比对）。
3. 删除本地 → App 下载还原 → 长按验证动态+声音、`信息` 里 GPS/时间一致、分辨率一致。
4. 关键错误流：只传静态图不传 MOV → 服务端拒绝标 ready、UI 显示「部分备份」。

---

## 5. 当前环境可执行的静态验证

> 以下命令在 Windows Git Bash 下即可运行，输出为**静态检查结果**，非测试通过结论。

```bash
cd <repo>/tests

# S1 测试资产完整性：确认 5 类交付物齐全
find . -type f | sort

# S2 反作弊自查：本套测试零 skip/xfail/.only
grep -rnE 'skip|xfail|\.only|XCTSkip|t\.Skip' . && echo "FAIL: 发现跳过" || echo "PASS: 无跳过"

# S3 断言密度：统计各文件断言数（应 ≥ 用例数）
grep -rcE 'assert|require|XCTAssert|EXPECT' backend ios

# S4 emoji 扫描（对实现源码，源码落地后执行；预期零匹配）
grep -rnP '[\x{1F300}-\x{1F9FF}\x{2600}-\x{26FF}\x{2700}-\x{27BF}]' \
  ../server ../ios --include='*.go' --include='*.swift' --include='*.html'

# S5 禁用上传源扫描（AC-13，源码落地后执行；预期零匹配）
grep -rnE 'PHImageManager\.requestImage|jpegData\(|PHPickerViewController|CGImageDestinationAddImage|AVAssetWriter' ../ios

# S6 紫粉渐变 / 空洞文案扫描（P1，源码落地后执行；预期零匹配）
grep -rnE 'purple.*pink|7C3AED.*EC4899|from-purple.*to-pink|Welcome to|Lorem ipsum' ../server ../ios

# S7 shell 脚本语法
bash -n e2e/verify.sh && echo "PASS: verify.sh 语法正确"

# S8 AC 覆盖矩阵完整性：AC-01~14 全覆盖
for i in $(seq -w 1 14); do grep -q "AC-$i" COVERAGE.md || echo "MISS AC-$i"; done
```

> 静态验证结果由 QA 在交付时记录到回传消息；**S4/S5/S6 因实现源码尚未落地，当前仅提供命令，待源码交付后执行**。

---

## 6. 安全测试（并入 BE-API / E2E）

OWASP Top 10 MVP 必查项，对应用例：

| 风险 | 测试方法 | 预期 | 用例 |
|------|----------|------|------|
| 未认证访问 | 不带 token 调 `/assets` | 401 + code 40100 + `WWW-Authenticate` | BE-API-02 |
| 权限越权 | A 设备 token 访问 B 设备资产 | 403 + code 40300 | BE-API-03 |
| 配对码重放 | 用过的 pairCode 再次 pair | 401 + code 40101 | BE-API-04 |
| 敏感数据泄露 | 检查响应无 password/token_hash 明文 | 仅首次 pair 返回 token | BE-API-05 |
| XSS/SQLi | 输入注入串 | 参数化、转义、不泄露 | BE-API-06（构造 payload 断言无副作用） |
| 输入校验 | 非法 sha256/越界 size | 400/422 错误码 | BE-API-07 |

服务端只存 token/pairCode 的 SHA-256（`database.md §2.1`），断言不返回哈希与明文之外的凭据。

---

## 7. 缺陷分级与上线判定

| 级别 | 定义 | 本项目典型 | 上线策略 |
|------|------|-----------|----------|
| P0 致命 | 阻塞核心流程/零丢失 | 实况转静态、配对丢失、partial 标 ready、emoji 作功能图标 | **必须全部修复** |
| P1 严重 | 影响体验不阻塞 | 错误提示不友好、紫粉渐变、加载慢 | 至少修复 80% |
| P2 一般 | 视觉瑕疵/偶发 | 对齐偏差、偶发 500 | 记入 Backlog |

**上线判定 = 冒烟通过 ∧ 功能通过率 100% ∧ P0=0 ∧ 回归率=0 ∧ 反作弊通过 ∧ 生产就绪总档 ≥ Silver**。

---

## 8. 生产就绪记分卡（目标档声明）

> 目标档：**Silver**（个人自用生产稳健）；零丢失核心路径（AC-01/02/09/13）按 **Gold** 要求 pass^k 与变异加固。当前为「用例就绪、实现未落地」，各维度档位**待 Phase 4 目标环境实测后填写，不得预填达标**。

| 维度 | 目标档 | 当前状态 |
|------|--------|----------|
| 测试 + 回归 | Silver（核心 Gold） | 用例已编写；实测未执行 |
| 契约 | Silver | openapi 已锁定；对照测试已编写 |
| 安全 | Silver | 鉴权用例已编写；实测未执行 |
| 无障碍 | Silver | Dynamic Type/语义色用例已编写 |
| 性能 | Bronze→Silver | 阈值已定义（§9）；实测未执行 |
| 可观测 | Bronze | 日志断言待补 |
| 发布安全 | Bronze | 回滚预案待补 |

总档取最低维度；**未达 Silver 不交付商业生产**。

---

## 9. 性能验收阈值（目标环境）

| 测试项 | 工具 | 标准 | 关联用例 | 环境 |
|--------|------|----------|----------|------|
| API 响应时间 p95 | curl 计时 / k6 | < 500ms | PERF-01（目标环境专项，非 verify.sh） | NAS |
| 首屏加载 | XCTest 计时 | < 2s（Spec §10） | IOS-PERM-05 | XCODE |
| 增量扫描 10 万项 | 计时 | < 5min（Spec §10） | IOS-RESUME-02 | XCODE |
| 局域网上传吞吐 | 实际备份 100GB | ≥ 30MB/s（Spec §10） | 真机手动 | DEVICE |
| 并发 | k6 50 req/s | 不崩溃 | PERF-02（目标环境专项，非 verify.sh） | NAS |

> PERF-01/02 为性能专项脚本（目标环境用 curl/k6 执行），不在 `verify.sh` 功能验收范围内。`verify.sh` 只做功能正确性断言。

---

## 10. 回归集沉淀规则

每个 P0 缺陷修复后，必须沉淀为持久用例：

- 后端缺陷 → `backend/` 对应 `_test.go` 追加 `BE-REG-<n>`
- 客户端缺陷 → `ios/` 对应 `Tests.swift` 追加 `IOS-REG-<n>`
- 用例头部注明：`// Regression: [缺陷描述] / Discovered: [日期] / Fixed by: [方式]`

回归集进版本库，每次改动都跑，**只增不轻易删**。
