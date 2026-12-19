# 客户端测试说明（XCTest）

> 依据：SPEC AC-01~14、UIUX 七态权威表、technical-research §9.5。测试作者与客户端实现者解耦，从契约反推。

## 测试文件

| 文件 | 层 | 环境 | 覆盖 |
|------|-----|------|------|
| `StateDerivationTests.swift` | 单元 | XCODE | 七态派生 + 图标/语义色 + 优先级短路（AC-09/10） |
| `ZeroLossSourceTests.swift` | 单元+静态 | XCODE+STATIC | 禁用 API/emoji/渐变扫描（AC-13、团队 P0/P1） |
| `LivePhotoRoundTripTests.swift` | E2E | **DEVICE 真机** | 导出/还原/长按/元数据（AC-01/02/11） |
| `ResumeIncrementalTests.swift` | 集成 | XCODE | 断点续传/增量/暂停续跑（AC-03/04/14） |
| `PermissionAndConstraintTests.swift` | 单元+UI | XCODE+DEVICE | 权限/编辑态/前台约束（AC-05/07/11/12/14） |
| `ApiContractTests.swift` | 集成 | XCODE+TAILSCALE | 配对/401/清单/Range/外网下载（AC-06） |
| `TestFixtures.swift` | 支撑 | — | 被测接口契约 + 夹具 + 编译桩 |

## 运行（目标环境 macOS + Xcode 15+）

```bash
export REPO_ROOT=/path/to/repo     # 仓库根
# 可选：覆盖生产源码目录（默认 <REPO_ROOT>/ios/PhotoBackupApp）
# export IOS_SOURCE_ROOT=/path/to/repo/ios/PhotoBackupApp
cd ios
xcodebuild test -scheme BaBe \
  -destination 'platform=iOS Simulator,name=iPhone 15' \
  -only-testing:BaBeTests/StateDerivationTests \
  -only-testing:BaBeTests/ZeroLossSourceTests \
  -only-testing:BaBeTests/ResumeIncrementalTests \
  -only-testing:BaBeTests/PermissionAndConstraintTests \
  -only-testing:BaBeTests/ApiContractTests

# AC-01/02 真机用例（连接 iPhone，照片含带声音+定位的实况）
xcodebuild test -scheme BaBe -destination 'platform=iOS,id=<DEVICE_UDID>' \
  -only-testing:BaBeTests/LivePhotoRoundTripTests
```

## 接入生产实现的步骤

`TestFixtures.swift` 底部的 class 桩（`BackupStateDeriver`/`AssetExporter`/`AssetRestorer`/`UploadCoordinator`/`APIClient` 等）是**为了让测试在无实现时可编译自检**的占位。客户端真实代码接入后：

1. 让生产类型遵循对应 protocol / 提供同名 class；
2. 删除或替换 `TestFixtures.swift` 中的占位 class（保留 protocol/struct 契约）；
3. 测试断言完全不变 —— 这就是「测试从契约反推、与实现解耦」的验收价值。

## 真机手动验证（AC-02，不可省略）

`LivePhotoRoundTripTests.testIOS_LIVE_05_ManualLongPressChecklist` 会打印 4 项手动检查清单。XCTest 无法自动判定「长按有动态/有声音/EXIF 一致/分辨率一致」，QA 必须在真机逐项确认并把结果留证到测试报告。**未执行手动验证前 AC-02 不得标记通过。**

## 源码扫描根（重要）

`IOS-ZERO-05/06` 的静态扫描**只针对生产源码目录**（默认 `<REPO_ROOT>/ios/PhotoBackupApp`，可用 `IOS_SOURCE_ROOT` 覆盖），不扫整个仓库。原因：扫仓库根会扫到 `tests/ios/` 里测试代码自身的禁用 API 字面量与注释，导致用例无条件自命中恒红。两用例均带「目录非空」guard——若源码目录配错导致空扫描，直接判失败，杜绝「零命中=虚假通过」。

> 说明：**执行前必须注入环境变量**：`REPO_ROOT` 未设置时默认 `/repo`，若该路径不存在，`productionRoot` 解析到不存在的目录、guard 会失败并提示「生产源码目录无 swift 文件」。这是**预期的 fail-closed 行为，不是代码缺陷**——按上方命令注入正确的 `REPO_ROOT`，或用 `IOS_SOURCE_ROOT` 直接指向 `ios/PhotoBackupApp` 绝对路径即可。

### AC-13 扫描口径：上传源语义（重要）

`IOS-ZERO-05` 的强约束扫描根**不是整个生产目录**，而是上传/还原链路 5 个文件：`PhotoExporter.swift`、`PhotoRestorer.swift`、`TransferService.swift`、`DownloadService.swift`、`MetadataReader.swift`。这些文件必须只走 `PHAssetResourceManager` 原始字节；禁用规则按「类名 + 行为」语义模式匹配（见 `TestFixtures.swift` 的 `uploadChainForbiddenCalls`），覆盖 `PHImageManager.default().requestImage(` / `requestLivePhoto(` 等真实链式调用形态。

**显示层 allowlist（合法，非违规）**：`PhotoTile.swift`（缩略图渲染）与 `DetailViewModel.swift`（实况/视频播放预览）使用 `PHImageManager` 是允许的。理由：AC-13 红线只禁「作为上传源」，`PHImageManager` 返回的是系统缓存的显示用表示，不写回、不参与备份；`technical-research.md §9.1` 明确区分 `PHImageManager`（显示）与 `PHAssetResourceManager`（备份/还原原始字节）。这两个文件不进入强约束扫描根，避免误伤产品代码。测试内有口径自证断言，确保扫描根确实不含它们。

反假绿三重保护（保留并加强）：①`!sources.isEmpty` 空扫描判失败；②`sources.count == 5` 链路文件不齐判失败；③语义模式对显示层真实调用**能检出**（变异加固验证），证明规则不是另一种漏检。

## 反作弊承诺

零 `XCTSkip`、零 `.only`。所有 label/symbol/color 期望值逐字来自 UIUX 权威表；哈希由测试侧 CryptoKit 独立计算。
