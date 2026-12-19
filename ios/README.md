# 相册备份 iOS 客户端（SwiftUI）

个人 iPhone 相册零丢失备份系统的客户端，iOS 16+ / Swift 5.9+。
唯一开发依据：`docs/SPEC.md`、`docs/UIUX.md`、`docs/design-tokens.json|md`、`docs/page-design-prompts.md`、`docs/architecture/technical-research.md`、`docs/openapi.yaml`。

> **环境说明**：本代码在 Windows 环境编写，已完成逐文件静态审查（语法/API 签名/状态逻辑/P0 规则）。
> **未在 Xcode 编译、未跑模拟器/真机**。所有编译与验证步骤见本文第 5 节，必须在 Mac + Xcode 环境执行。

---

## 1. 目录结构

```
ios/
├── PhotoBackup.xcodeproj/project.pbxproj   # Xcode 工程（由 Tools 脚本确定性生成）
├── PhotoBackupApp/
│   ├── PhotoBackupApp.swift                 # @main 入口
│   ├── Models/                              # API DTO + 七态派生引擎（纯逻辑，可单测）
│   │   ├── APIEnvelope.swift
│   │   ├── Asset.swift
│   │   ├── BackupState.swift                # 七态权威派生（UIUX.md 67-77 逐字对齐）
│   │   └── Stats.swift
│   ├── Services/
│   │   ├── AuthService.swift                # 配对 + Keychain + 地址规范化
│   │   ├── KeychainStore.swift              # Bearer Token 安全存储
│   │   ├── NetworkService.swift             # /api/v1 单一出口 + Envelope 解包 + 错误码映射
│   │   ├── PhotosService.swift              # 权限 + 资产枚举 + 元数据
│   │   ├── PhotoExporter.swift              # 零丢失导出核心（原始字节流式落盘 + SHA-256）
│   │   ├── MetadataReader.swift             # 只读 EXIF / 配对标识提取（F3 元数据上报，不改字节）
│   │   ├── PhotoRestorer.swift              # 零丢失还原核心（PHAssetCreationRequest 原样写回；含独立视频分支）
│   │   ├── IncrementalSyncService.swift     # PHChange 观察 + PHPersistentChangeToken 持久化
│   │   ├── TransferService.swift            # tus 2.0 上传（HEAD 续传 + PATCH 分片 + complete）
│   │   ├── DownloadService.swift            # HTTP Range 下载 + 逐字节 SHA 校验
│   │   ├── BackupCoordinator.swift          # 一键备份编排（前台、可暂停续跑）
│   │   └── PauseFlag.swift                  # 线程安全暂停标志（跨 actor 回调）
│   ├── ViewModels/                          # 仅状态绑定，不含业务逻辑
│   ├── Views/                               # 仅布局，颜色走 DSColor、图标走 SF Symbols
│   └── Resources/
│       ├── Info.plist                       # 所有照片 / 写入相册权限声明
│       └── Assets.xcassets/
│           ├── AccentColor.colorset/        # 全项目唯一允许出现色值处（Any/Dark）
│           └── AppIcon.appiconset/
├── PhotoBackupTests/BackupStateTests.swift  # 七态 11 条单元测试
└── Tools/generate_xcodeproj.py              # 增删 Swift 文件后重跑以同步工程
```

**分层门禁**：Views 只做布局 → ViewModels 只做状态绑定 → Services 承载全部业务逻辑 → Models 纯数据。
单文件均 ≤ 300 行（最大 225 行）。

---

## 2. 零丢失核心链路（代码位置与实现要点）

### 2.1 导出（上传侧）— `Services/PhotoExporter.swift`

- `PHAssetResource.assetResources(for:)` 取 `.photo` / `.pairedVideo` / `.video`；Live Photo 强制双资源齐备，缺一即抛 `noRequiredResource`，**绝不静默降级为静态图**；独立视频（`mediaType == .video`）取单个 `.video` 必需资源。
- 静态图：`PHAssetResourceManager.requestData(for:options:dataReceivedHandler:completionHandler:)` 流式逐块写 FileHandle，内存恒定。
- 视频（可能 >4GB）：`PHAssetResourceManager.writeData(for:toFile:options:)` 直接落盘，**禁止**累积到内存。
- `options.isNetworkAccessAllowed = true`：iCloud 未本地化原图拉回原件，不拿缩略图。
- 落盘后流式 SHA-256（CryptoKit，1MB 分块），文件大小与摘要一起上报服务端。
- **全文件零**：渲染图像对象、图像解码/重编码 API、新建配对 UUID。配对标识随原始字节原样保留。

### 2.2 还原（下载侧）— `Services/PhotoRestorer.swift` + `DownloadService.swift`

- `DownloadService` 用 HTTP Range（4MB 区间）下载到沙盒，逐字节 SHA-256 校验，不一致直接抛错，绝不静默通过。
- 前置 `PHAssetCreationRequest.supportsAssetResourceTypes([NSNumber])` 预检。
- `PHPhotoLibrary.shared().performChanges` 内：`PHAssetCreationRequest.forAsset()` + `addResource(with:.photo/.pairedVideo, fileURL:)`，**显式回写 `creationDate` / `location`**。
- 写回前逐个校验 SHA；缺 `.pairedVideo` 时抛 `missingPairedVideo`（AC-11），不生成静态图冒充成功。
- **独立视频分支（ADR-012）**：`restoreVideo(_:)` 用 `addResource(with: .video, fileURL:)` 写回，同样前置 SHA-256 校验并显式回写 `creationDate` / `location`。**禁止**用 `.pairedVideo` 组合还原独立视频，否则系统把它当实况组件、还原失败。原 Live/静态图路径逐字不变。

### 2.3 增量同步 — `Services/IncrementalSyncService.swift`

- 运行时：`PHPhotoLibraryChangeObserver` 实时刷新 UI。
- 跨启动：`PHPersistentChangeToken` 经 `NSKeyedArchiver`（NSSecureCoding）持久化到 UserDefaults。
- `fetchPersistentChanges(since:)` 是 **Swift 同步 throwing API**（iOS 16+），返回 `PHPersistentChangeFetchResult`，遍历取 `changeDetails(for: .asset)` 的 inserted/updated/deleted localIdentifiers。
- **任何异常（含 token 过期）→ 清 token + 全量重同步**，绝不拿陈旧游标继续增量。

### 2.4 七态 UI — `Models/BackupState.swift` + `Views/Common/StatusBadge.swift`

按优先级命中即停：错误(必需 failed, .red) → 不会备份(deleted, .gray) → 已完成(必需全 ready, .green) → **部分备份(partial 且无 uploading, .yellow, `photo.stack.badge.questionmark`)** → 备份中(uploading offset>0, .blue) → 准备备份(会话已建 offset=0, .orange) → 侦测中(.secondary)。
可选资源 failed **不冒泡**为错误态（AC-10）。网格用 `/stats.failedItems` 降级标记，避免逐格拉资源造成 N+1；详情用 `GET /assets/{id}/resources` 展示资源级清单。

### 2.5 视频资产一等公民（ADR-012）

视频与照片/实况共用同一条原始字节链路，**服务端底层零改动**（不改 schema、四态派生、tus、blob、Range、openapi）：

| 层 | 实现 |
|----|------|
| 枚举 | `PhotosService.fetchAllAssets()` 用 `PHAsset.fetchAssets(with:)`，本就含视频 |
| 导出 | `PhotoExporter` 的 `mediaType == .video` 分支，`.video` 走 `writeData(toFile:)` 直落盘 |
| 上传 | `TransferService` 类型无关，视频显式传 `isLive: false` |
| 元数据 | `MetadataReader` 对独立视频改读只读 QuickTime 元数据生成 `exifJson`（不改字节） |
| 还原 | `DetailViewModel.downloadOriginal()` 按资源类型分派到 `PhotoRestorer.restoreVideo` |
| 播放 | `VideoPreviewView`（AVKit）播 `PHImageManager.requestAVAsset` 的系统缓存表示，仅显示层 |
| 分类 | `AppState.videoLocalIdentifiers` 由本机 PHAsset 元数据判定，`AlbumsViewModel` 视频卡片与 `.video` 筛选生效 |
| 展示 | `PhotoTile` 视频徽章；`DetailView` 按 `vm.isVideo` 切换格式/配对编号/校验/下载文案 |

实测证据：`tests/e2e/verify.sh` 的 `VIDEO-01~09`，覆盖登记 → tus 上传 → complete → `ready` → 下载 SHA-256 一致。

---

## 3. Xcode 打开与签名配置

1. 用 Xcode 15+ 打开 `ios/PhotoBackup.xcodeproj`。
2. 选 Target `PhotoBackup` → Signing & Capabilities：
   - Team 选择你的个人 Apple ID（免费账号即可，ADR-011）。
   - Bundle Identifier 默认 `com.personal.photobackup`，如冲突请改成唯一值。
   - 勾选 "Automatically manage signing"。
3. 目标设备选你的 iPhone（iOS 16+），真机跑；模拟器无法访问 Photos 真实库，仅能验证布局。
4. 证书为免费 Apple ID 侧载，**7 天过期**，需每周重签；App 内「设置 → 7 天重签指引」有操作步骤。
5. 若增删了 Swift 文件，先在 `ios/` 下执行 `python3 Tools/generate_xcodeproj.py` 同步工程文件。

---

## 4. 编译与运行前置

- NAS 服务端已启动，健康检查唯一正确完整路径 `/api/v1/health`（相对 openapi servers base `/api/v1` 的 path 段为 `/health`，不可只请求 `/health`）返回 `{"status":"ok"}`。
- 首次启动在 Onboarding 输入 NAS 地址（如 `192.168.1.10:8080` 或 Tailscale 主机名）与 6 位配对码。
- 系统设置 → 照片 → 选「所有照片」（有限权限会顶部横幅提示覆盖不全，AC-12）。

---

## 5. 必须在 Mac + Xcode 执行的验证步骤（本次未执行）

> 当前环境 Windows 无 Xcode，以下均未执行。**不得声称编译通过或模拟器跑通。**

### 5.1 编译与静态检查
```bash
cd ios
# 命令行编译（需 Xcode 与模拟器/真机 SDK）
xcodebuild -project PhotoBackup.xcodeproj -scheme BaBe \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -configuration Debug build
```
- 目标：0 error；关注 Swift 5.9 并发警告（`@MainActor` 隔离、continuation 单次 resume）。
- 若新增 Swift 6 模式，检查 `@retroactive` / actor 隔离相关告警。

### 5.2 单元测试
```bash
xcodebuild test -project PhotoBackup.xcodeproj -scheme BaBe \
  -sdk iphonesimulator -destination 'platform=iOS Simulator,name=iPhone 15'
```
- `BackupStateTests` 11 条须全绿，重点：可选资源 failed 不冒泡、partial 独立态、七态优先级。

### 5.3 真机零丢失端到端验证（核心，不可省略）
1. iPhone 拍一张开定位的 Live Photo，确认长按有动态与声音。
2. 一键备份，确认时间线角标经历 侦测中→备份中→已完成；**只传静态图不传 MOV 时必须显示「部分备份」黄色角标**，不得全绿。
3. 设置 → 校验报告，确认总数/实况数/通过数/失败清单齐全。
4. 删除本地该照片 → 详情页点「下载原图」→ 打开相册长按：仍是实况、有声音、信息里 GPS 与拍摄时间一致、原图分辨率一致。
5. 中断验证：传输到 30% 杀进程重启 App，确认从 offset 续传、已完成分片不重传。
6. 有限权限验证：只授权部分照片，确认顶部横幅与跳转设置入口出现。
7. 视频 >4GB 场景（若有）：确认导出用 writeData 落盘、无 OOM 崩溃。
8. **视频资产验证（ADR-012）**：拍一段视频 → 一键备份 → 相簿「视频」分类与格子视频徽章出现 → 详情页 AVKit 可播放、格式显示 MOV/MP4 → 点「下载原视频」→ 相册出现可播放视频且拍摄时间/地点正确 → 再比对 SHA-256。
9. 外网验证：切 Tailscale，确认走外网只做增量与下载。

### 5.4 需人工确认的 API 细节（静态审查已核对 Apple 官方签名，真机再确认）
- `fetchPersistentChanges(since:)` 返回 `PHPersistentChangeFetchResult`，`changeDetails(for: .asset)` 抛错。
- `PHPersistentChangeToken` 的 `NSSecureCoding` 序列化/反序列化跨启动有效。
- `PHLivePhotoView` 桥接播放与声音（`isMuted = false`）。
- iOS 16 各机型上 `NSKeyedUnarchiver.unarchivedObject(ofClass:from:)` 对 token 的兼容性。

---

## 6. 已知边界（如实告知，非缺陷）

- 编辑过的 Live Photo：只还原原片，不还原编辑历史（AC-07 / SPEC §3）。
- 连拍序列关系、Live 播放循环/音量偏好：不还原（Phase 2）。
- 后台全量上传：不承诺；MVP 前台运行、可暂停续跑（AC-14）。
- 按相册/日期选择性备份、释放本机空间、端到端加密：MVP 不做，设置页标注「暂未开放」。
- P5 批量下载队列目前展示与下载单资源；完整多选入口由详情页「下载原图」驱动，属 MVP 范围。

---

## 7. QA 测试契约对齐（tests/ios）

- 模块名 `BaBe`、测试 target `BaBeTests`、scheme `BaBe` 与 QA `tests/ios/README.md` 完全一致，`@testable import BaBe` 可直接编译。
- 七态 `label`/`sfSymbol`/`semanticColor` 已逐字对齐 UIUX.md 67-77 权威表（QA 10 条断言全部命中）。
- 桥接层 `Models/BackupStateAdapter.swift` 暴露 `BackupStateAdapter.derive(status:isExcluded:resources:) -> Visible`，与 QA `VisibleState` 三字段同形；`Asset`/`Resource` 提供测试构造用便利初始化器（放在 extension，保留成员初始化器）。
- `PhotoBackupTests/QAContractMirrorTests.swift` 镜像 QA 10 条七态断言，本地静态推演全部 PASS。
- 派生逻辑修正：资源清单非空且"全部 pending + offset=0"判定为"准备备份"（权威表第6行），与空清单的"侦测中/未备份"（第7行）区分；此前仅认 `.uploading` 资源会漏判。

### QA 扫描器自命中问题 —— 已由 QA 修复（2026-12-19）
- 原 `IOS-ZERO-05/06` 用 `repoRoot` 扫描会命中 `tests/ios/` 自身的禁用 API 字面量导致恒红。QA 已新增 `SourceScanner.productionRoot`（默认 `<REPO_ROOT>/ios/PhotoBackupApp`，`IOS_SOURCE_ROOT` 可覆盖），两用例改扫生产目录，并新增 `XCTAssertFalse(sources.isEmpty)` 反假绿 guard（置于零命中断言之前）。
- 本地按 QA 相同算法静态复跑：生产目录 37 个 Swift 文件、guard 非空通过、禁用 API 与视觉规则均 0 命中；`StateDerivationTests` 10 条、`ZeroLossSourceTests` 6 条方法数核对一致。
- **Phase 4 口径升级（QA 已改，本仓无需改代码）**：旧 `IOS-ZERO-05` 字面量 `"PHImageManager.requestImage"` 漏检真实调用 `PHImageManager.default().requestImage(` 与 `.requestLivePhoto(`，构成假绿。现强约束扫描根收窄为 5 个上传/还原链路文件（`uploadChainSources`），规则改为语义化 NSRegularExpression，并显式 allowlist 显示层两文件；反假绿三重保护（空扫描失败 / 链路文件数必须为 5 / 扫描根不含 allowlist 文件）。**AC-13 判定以链路文件语义扫描为准，早期"全生产目录字面量零命中"结论不再作为 AC-13 证据**（见 §9 对应行）。
- 本仓 `PhotoBackupTests/` 不做任何文件系统扫描，`QAContractMirrorTests` 无需改 productionRoot。
- 真实接入时按 QA README「删除占位 class、保留 protocol/struct」执行；本仓 `BackupStateAdapter` 可直接替代 `BackupStateDeriver` 桩。

## 8. 后端资源登记契约对齐（POST /assets/{id}/resources）

- `RegisterRequest` 扩展为服务端支持的元数据超集：`localIdentifier / isLive / creationDate / location / exifJson / contentIdentifier`，自定义 `encode(to:)` 用 `encodeIfPresent`，nil 字段完全省略，精确表达"未传"指针语义。
- **`isLive` 是关键修复**：`TransferService` 每次登记都显式传值——静态照片 / 视频传 `false`，Live Photo 传 `true`。此前只发锁定三字段，静态照片单 `.photo` 完成后会被服务端保守判为 `partial`，UI 永久"部分备份"。Live Photo 缺 `.pairedVideo` 时仍由服务端保守停在 `partial`（零丢失红线不变）。
- `MetadataReader` 只读提取：`exifJson` 来自 ImageIO `CGImageSourceCopyPropertiesAtIndex`（CFString 键递归转 String 后序列化，失败降级 nil）；`contentIdentifier` 取静态图 MakerNote 17，缺失时回退配套视频 QuickTime `identifier`。**只读，不改字节、不作为上传源**，禁用 API 零命中。
- **配对标识一致性硬校验（零丢失红线）**：`resolveContentIdentifier(photo:pairedVideo:)` 两侧都读取并比对，不相等时抛 `pairingMismatch` 在登记前拦截（静态图 + 无关视频不是真 Live Photo，继续上传会被服务端 409 拒绝，更糟的是还原出断裂实况）。返回单一值用于该资产全部资源登记，从根本上保证服务端不会收到不一致的 `contentIdentifier`。EXIF 失败仍降级 nil，但配对错配绝不静默放过。
- `PhotoBackupTests/MetadataReaderTests.swift` 锁定 5 条配对一致性断言（相等 / 错配抛错 / 仅图 / 仅视频 / 双侧皆无），另加 2 条视频资源类型断言（ADR-012：`.video` 必需、必需类型恰好三类）。
- `creationDate` 用固定 9 位小数 UTC ISO8601，与后端 `utils.FormatISO` 逐字一致；`location` 序列化为 `{"lat":..,"lng":..}`，与 `DetailViewModel.decodeLocation` 双向对齐。
- tus `HEAD / PATCH / POST` 全部经 `NetworkService.tusRequest`，每次从 Keychain 读取 token 注入 `Authorization: Bearer`；PATCH 使用 `application/offset+octet-stream` 且 `Upload-Offset` 精确匹配，409 重新 HEAD 不覆盖已传字节。
- 409 两种来源区分处置：tus offset 冲突在 `uploadChunks` 内重新 HEAD 重试；配对标识冲突在登记前由客户端拦截，若服务端仍返回 409 则作为该资产错误上报。`APIError.conflict(String)` 保留服务端消息（含 `registered=` / `got=`），不再统一显示误导性的"上传进度冲突，正在重新对齐"；`APIErrorTests` 锁定该行为。
- `PhotoBackupTests/RegisterRequestTests.swift` 锁定 6 条编码断言（显式 false / true / nil 省略 / 锁定三字段 / 元数据透传 / location 双向格式），防止指针语义静默回归。

## 9. 静态自检结果（本次已执行）

| 检查项 | 结果 |
|---|---|
| emoji 作功能图标 | 0 处（全 43 个 Swift 文件正则扫描） |
| 硬编码 hex（#fff/#000 除外） | 0 处；色值仅存在于 Asset Catalog AccentColor（Any/Dark 两套） |
| SF Symbols 唯一图标库 | 通过，`Image(systemName:)` + 16/20/24pt |
| 单文件 ≤ 300 行 | 通过，最大 225 行 |
| 零 emoji / 紫粉渐变 / 弹跳缓动 | 通过 |
| 上传源禁解码重编码 | 通过：按 QA 语义化正则口径，5 个链路文件（PhotoExporter / PhotoRestorer / TransferService / DownloadService / MetadataReader）7 条规则零命中；显示层 PhotoTile / DetailViewModel 的 PHImageManager 调用按 technical-research §9.1 显式 allowlist（仅渲染，不作上传源），且变异验证证明规则确实能检出这两处 |
| 七态颜色/符号/文案 | 逐字对齐 UIUX.md 67-77、design-tokens.md 2.3、technical-research.md 9.5 |
| 健康检查路径 | 修正为唯一正确完整路径 `/api/v1/health`（原误拼成 `/health` 会 404）；`HealthCheckTests` 用 URLProtocol 拦截实际请求 URL 锁定，含 normalize 后 origin 场景 |
| 工程文件结构 | pbxproj 括号配平；37 应用 Swift + 6 测试 Swift 全部纳入构建 |
| 模块名 | `BaBe`（与 QA tests/ios 的 `@testable import BaBe`、scheme `BaBe` 对齐）；显示名仍为「相册备份」 |
| 视频资产链路（ADR-012） | 5 个上传/还原链路文件按 QA 语义化正则零命中；`VIDEO-01~09` 本机 E2E 全过；未新增 Swift 文件，pbxproj 无需重生成 |
| **编译 / 模拟器 / 真机** | **未执行（Windows 无 Xcode），见第 5 节** |
