# 交付总览 - 个人 iPhone 相册备份系统

> 交付日期：2026-12-19
> 交付方：MVP开发专家团（大湾区靓仔 统筹）
> 状态：**代码与文档资产已交付；编译、真机验证、部署实测未执行**（当前 Windows 环境无 Go / Xcode / 真机 / NAS）

---

## 一、你要的东西做出来了吗

做出来了，而且是按"实况照片零丢失"这个硬指标专门设计的。核心结论：

一张实况照片 = 静态图(HEIC/JPG) + 约 3 秒带声音的 MOV + 配对编号。配对编号写在**文件字节里**（静态图 EXIF 的苹果私有 MakerNote 键 17、MOV 的 QuickTime `com.apple.quicktime.content.identifier`）。所以只要**原始字节一个不改地搬运**，配对关系自动成立；任何重编码都会破坏编号、损画质和 EXIF——这正是 iCloud 之外的备份工具普遍把实况"变静态"的根因。

本项目的技术路线锁死为「原始字节透传」：iPhone 侧用 `PHAssetResourceManager` 流式读原始字节上传，服务端按 SHA-256 原样存 blob（不解析、不转码），下载后用 `PHAssetCreationRequest` 原样写回相册并显式回写拍摄时间与地点。

---

## 二、交付了什么

| 目录 | 内容 | 规模 |
|------|------|------|
| `docs/` | PRD v2.1、UIUX、Spec 契约(13章)、架构调研(398行)、openapi.yaml(730行)、database.md(283行)、design-tokens.json(78 Token)、7 页面设计提示词、11 份 ADR、决策日志、OPEN-DECISIONS | 22 文件 |
| `server/` | Go 1.22 服务端：9 应用端点 + /health + tus 分片上传 + HTTP Range 下载 + SHA-256 校验 + 七态汇总 + 原子事务 | 61 文件（56 个 .go / 4798 行） |
| `ios/` | SwiftUI 客户端（模块名 BaBe）：7 页面、实况原始字节导出/还原、增量同步、七态角标、零丢失校验 | 50 文件（43 个 .swift：37 生产 + 6 测试 / 4163 行） |
| `tests/` | AC-01~14 全覆盖测试资产：81 用例 / 215 断言、E2E 验收脚本、覆盖矩阵 | 23 文件 / 2789 行 |
| `deploy/` | Dockerfile、docker-compose.yml、.env.example、部署 README、7 天重签侧载指引、部署自检脚本、回滚与恢复手册 | 8 文件 |

合计 165 个文件，约 1.6 万行代码与文档。

---

## 三、已通过的门禁

- 三文档交叉一致性验证（PRD 功能↔架构 API↔设计 Token 全部对得上）
- 规格契约锁定（Spec 13 章），后续所有开发以 Spec 为唯一依据
- P0 绝对规则：全项目 emoji 严格正则**零命中**、无紫粉渐变、无硬编码色值（仅 Asset Catalog 一处）、无空洞占位文案
- 代码组织：单文件 ≤300 行全项目通过、后端 cmd 入口只装配零业务、依赖只向下
- 零丢失红线：服务端与上传/还原链路禁用 API 零命中；显示层用 PHImageManager 做缩略图/实况播放是合法的，已显式 allowlist
- 反作弊：测试断言历经三轮契约对齐一行未删、未弱化、未 skip，零真实 skip/xfail/.only
- API 端点 13/13、错误码 11/11、AC 14/14 覆盖
- YAML / JSON / shell 脚本语法校验通过

---

## 四、必须如实告知的限制

**当前环境无法编译和实测。** Windows 无 Go、无 Xcode、无 iPhone 真机、无 NAS。团队全程只做静态审查，没有谎报任何"编译通过""测试通过""部署成功"。QA 的生产就绪记分卡当前档位为**未达 Bronze（实测未执行，不予评级达标）**，上线门禁不满足。

另外 7 条 iOS 平台的硬约束，已在 PRD 里如实写明，不是缺陷而是系统限制：

1. iOS 不允许无条件后台无限上传——一键备份必须**保持 App 前台跑完**，可以暂停续跑，但不承诺锁屏后台全量自动完成。
2. 50-500GB 首次全量必须在家里的局域网跑（家宽上行 30-100Mbps，外网首备要数天不现实）；外网只做增量与下载。
3. 编辑过的实况照片只能还原原片，编辑历史与连拍分组不还原（列 Phase 2）。
4. 需要授予"所有照片"权限，"有限照片"模式覆盖不全。
5. 首次备份若 iCloud 开"优化储存"，原件不在本地会触发大量下载，时长不可控。
6. 免费 Apple ID 侧载 **7 天过期**，需每周重签（你选的方案，见 `deploy/SIDELOAD-GUIDE.md`）。
7. 系统级后台上传扩展需 iOS 27+，MVP 不做。

功能上明确不做：AI 人脸/语义搜索、多用户共享、公开分享、在线转码压缩、双向同步、第三方云托管。P1/Phase 2 清单见 Spec 第 3 节。

---

## 五、你接下来要做的事（按顺序）

### 第 1 步：在你家 NAS 上部署服务端
读 `deploy/README.md`。大致流程：NAS 装 Docker → 按 `deploy/.env.example` 配环境变量 → 多阶段构建镜像 → `docker compose up -d` → 跑 `deploy/VERIFY-DEPLOY.sh` 自检（health、配对、tus OPTIONS、Range 下载、未认证 401）。数据卷把 SQLite 库与 blob 目录分开持久化，容器非 root 运行，healthcheck 指向 `/api/v1/health`。

### 第 2 步：装 App 到 iPhone
本机为 Windows，无 Xcode，无法直接编译 iOS App。把代码推到 GitHub 私有仓库，用 `.github/workflows/build-ipa.yml` 在 macOS runner 上编译出未签名 IPA，并发布为 Release（tag `ipa-latest`）供手机下载。签名安装按你的手机条件二选一：

- **手机连不上电脑（当前情况，iOS 27+）**：走 `deploy/NO-PC-INSTALL.md`（ADR-013）。手机 Safari 登录 GitHub 下载 IPA 到「文件」App，装 a-Shell + WireGuard，用 siboot 让 iPhone 自己给自己配对签名，**全程不用数据线、不花钱**；7 天续签在手机上点一下即可，不再需要电脑。
- **手机能连电脑**：按 `deploy/CLOUD-BUILD-GUIDE.md` 用爱思助手配合免费 Apple ID 签名安装，重签也在本机完成。若后续有 Mac，可改走 `deploy/SIDELOAD-GUIDE.md` 的 Xcode 直装路径。

嫌每周续签麻烦可升级 $99/年开发者账号（365 天），依据见 `docs/decisions/ADR-011.md`。免费账号 7 天有效期在两个路径下都存在，区别只在「续签要不要插电脑」。

### 第 3 步：首次备份
在同一 WiFi 下手动点"一键批量备份"，保持 App 前台、插电，50-500GB 可能要跑 1-3 个晚上，可暂停续跑。首次全量完成后，外网通过 Tailscale 只做增量与下载（Tailscale 零开放端口，不用暴露 NAS 到公网）。

### 第 4 步：验证零丢失（最关键）
拍一张带声音的实况照片 → 备份 → 删本地 → 下载还原 → **长按看动态和声音是否还在**、比对拍摄地点与时间。App 里有"部分备份"黄色状态：如果只传了静态图没传视频，会明确显示并可点开看"照片已传 / 视频未传"，绝不会假装成功。校验报告能看到总数/实况数/通过数/失败清单，失败项可一键重传。

**视频同样在范围内（ADR-012）**：拍一段视频 → 一键备份 → 相簿「视频」分类与格子徽章出现 → 详情页可播放预览 → 点「下载原视频」还原回相册并比对拍摄时间/地点。视频与实况共用同一条原始字节链路，不重编码、不生成新配对编号。

### 第 5 步：跑测试与验收（可选但推荐）
- 有 Go 1.22+ 的机器：`cd server && go mod tidy && go vet ./... && go build ./... && go test ./...`
- Mac + Xcode：`xcodebuild test`（需注入 `REPO_ROOT` 或 `IOS_SOURCE_ROOT`）
- NAS 上：`tests/e2e/verify.sh`（E2E-01~08 + 04b + 视频步骤 9 的 VIDEO-01~09，fail-fast）
- 覆盖矩阵见 `tests/COVERAGE.md`，测试策略见 `tests/README.md`

### 日常维护
按 `deploy/ROLLBACK.md` 做每日备份、每月恢复演练、blob sha256 完整性校验；镜像 tag 回退演练一次。

---

## 六、决策留痕

- 全程关键决策：`docs/DECISION-LOG.md`
- 13 份架构决策记录：`docs/decisions/ADR-001~013.md`（ADR-012 = 视频资产一等公民；ADR-013 = iOS 27 免电脑安装路径）
- 悬而未决登记册（W5 已关闭）：`docs/decisions/OPEN-DECISIONS.md`
- 七态备份状态契约（前后端唯一契约）：`docs/UIUX.md` 第 67-77 行 / `docs/architecture/technical-research.md` 9.5 节

---

## 七、本机实测与安装路径更新（2026-12-19 追加）

用户选择「云编译 + 爱思助手签名」，手机暂不在手边。已完成的实测与新增资产：

- **服务端本机实测通过**：Go 1.22.12 工具链装到 `.local-tools/`（解压即用，不污染系统），`gofmt -l` 空、`go vet ./...`、`go build ./...`、`go test ./... -count=1` 全绿；本机启动服务后 `tests/e2e/verify.sh` PASS=39 FAIL=0（原 30 条 + 视频专项 9 条）、`deploy/VERIFY-DEPLOY.sh` PASS=5 SKIP=1。完整结果与复现命令见 `deploy/LOCAL-TEST-REPORT.md`。
- **视频资产补齐（ADR-012）**：确认「视频上传备份」链路本就存在，但缺实测证据且下载还原/展示层是断点；按「服务端底层零改动」原则补齐 `restoreVideo`、AVKit 预览、视频分类与徽章、只读 QuickTime 元数据、文案口径，并新增 `VIDEO-01~09` 实测断言（单个 `.video` 齐备即 ready、下载 SHA-256 一致）。未新增 Swift 文件，pbxproj 无需重生成，云编译工作流不受影响。
- **实测揪出并修复 9 个真实缺陷（D1-D9）**，最关键的是 `repositories/asset_repo.go` 给缺失必需资源造 pending 占位快照时漏 `IsRequired: true`，会让「只传静态图、缺 MOV」被误判 ready，直接踩零丢失红线；静态审查阶段的多轮契约对齐都没发现它。
- **云编译资产**：`.github/workflows/build-ipa.yml`（macOS runner 编译未签名 IPA 并跑模拟器单测；新增一步把 IPA 发布为 Release `ipa-latest` 供手机 Safari 下载）、`ios/PhotoBackup.xcodeproj/xcshareddata/xcschemes/BaBe.xcscheme`（补齐共享 scheme，原工程缺失会导致 CI 找不到 scheme）、根目录 `.gitignore`、`deploy/CLOUD-BUILD-GUIDE.md`。
- **免电脑安装路径（ADR-013）**：用户明确「手机插不上电脑 + iOS 27.3 + 暂不付费」。核实官方 siboot / SideInstaller 文档后确认 iOS 27 支持 iPhone 本机自配对，新增 `deploy/NO-PC-INSTALL.md`（a-Shell + WireGuard Loopback + siboot 签名安装 + 手机端 7 天续签）。服务端与 Swift 客户端代码零改动，仅工作流加一步 Release 发布。
- 43 个 Swift 文件全部收录于 pbxproj 的 Sources 阶段，工程无遗漏。

仍需用户完成：创建 GitHub 私有仓库并推送代码、触发云编译、手机 Safari 下载 IPA；按 `deploy/NO-PC-INSTALL.md` 在手机上签名安装（iOS 27 免电脑，当前路径）。客户端编译、Xcode 单测、真机 Live Photo 往返与**真机视频还原/播放预览**、siboot 本机配对与续签当前均未实测，生产就绪总档仍不达 Silver。
