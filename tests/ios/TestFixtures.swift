// iOS 测试共享夹具与被测接口契约汇总（QA → 客户端开发）
// 这些Fixture 与支撑类型由客户端在测试 target 或生产代码提供；签名不符时仅调整本文件。
import Foundation
import Photos
import CryptoKit

// ---- 常量夹具 ----
enum Fixtures {
    static let livePhotoLocalIdentifier = "C1A2B3D4-TEST/L0/001"
    static let livePhotoMissingVideoIdentifier = "C1A2B3D4-TEST/L0/002"
    static let editedLiveAsset = "C1A2B3D4-TEST/L0/003"
    static let liveWithMissingMOV = "C1A2B3D4-TEST/L0/004"
    static let largeResourceID = "r-large-01"
    static let resourceID = "r-test-01"
    static let newPhoto = "C1A2B3D4-TEST/L0/NEW"
    static let librarySnapshot50GB: [String] = (0..<1000).map { "asset-\($0)" }

    static let expectedPairedVideoSHA256 = String(repeating: "b", count: 64)
    static let expectedContentSHA256 = String(repeating: "a", count: 64)

    static let testBaseURL = "https://nas.local/api/v1"
    static let tailscaleBaseURL = "https://tailscale-ip/api/v1"
    static let pairCode = "482913"
    static let testToken = "test-token"
}

// ---- 被测接口契约（客户端生产代码须提供）----

/// 七态派生（UIUX 权威表）
protocol BackupStateDeriving {
    func deriveState(asset: AssetSnapshot, resources: [ResourceSnapshot]) -> VisibleState
}
struct AssetSnapshot { var status: String; var isExcluded: Bool }
struct ResourceSnapshot { var status: String; var isRequired: Bool; var offset: Int64 }
struct VisibleState { var label: String; var sfSymbol: String; var semanticColor: String }

/// 导出层（AC-13 零丢失）
enum ExportSource {
    case rawData(PHAssetResource)   // 原始字节（唯一合法）
    case decoded(UIImage)           // 测试用来证明"不得使用"
}
protocol AssetExporting {
    func exportSources(for localIdentifier: String) throws -> [ExportSource]
    func exportLivePair(for localIdentifier: String) throws -> LivePair
    func exportPairedVideoFile(for localIdentifier: String) throws -> URL
}
struct LivePair {
    var photoData: Data
    var videoData: Data
    var photoContentIdentifier: String
    var videoContentIdentifier: String
    var exifDateTimeOriginal: String
    var creationDate: Date?
    var location: CLLocation?
}

/// 还原层（AC-01/02/11）
protocol AssetRestoring {
    func downloadPair(for localIdentifier: String) throws -> LivePair
    func restorePairToPhotoLibrary(for localIdentifier: String) throws -> String
    func fetchAsset(localIdentifier: String) -> PHAsset?
    func lastCreationRequestSnapshot() -> CreationRequestSnapshot
}
struct CreationRequestSnapshot { var creationDate: Date?; var location: CLLocation? }
enum RestoreError: Error { case missingRequiredResource }

/// 上传编排（AC-03/04/14）
protocol UploadCoordinating {
    func uploadFirstChunks(_ id: String, count: Int) async throws
    func localOffset(for id: String) -> Int64
    func headOffset(for id: String) async throws -> Int64
    func resumeUpload(from offset: Int64) async throws -> Int
    func isComplete(_ id: String) -> Bool
    func planBackup(snapshot: [String]) async throws -> BackupPlan
    func pause(_ id: String)
    func resume(_ id: String) async throws
    func handlePatchConflict(for id: String) async throws -> Bool
    var didOverwriteBytes: Bool { get }
}
struct BackupPlan { var itemsToUpload: [String]; var itemsDeduped: [String] }

/// API 客户端（AC-06 等）
protocol APIClienting {
    func pair(pairCode: String, deviceName: String) async throws -> PairData
    func fetchAssets(since: String?) async throws -> AssetList
    func downloadRange(resourceID: String, start: Int, end: Int) async throws -> RangeChunk
    func downloadFull(resourceID: String) async throws -> Data
    func patchChunk(resourceID: String, offset: Int64, data: Data) async throws
    var didClearToken: Bool { get }
    var didRehead: Bool { get }
    var lastUsedNetwork: String { get }
}
struct PairData { var token: String; var deviceId: String }
struct AssetList { var assets: [AssetSnapshot]; var nextCursor: String }
struct RangeChunk { var statusCode: Int; var bytes: Data; var contentRange: String; var etag: String }
struct APIError: Error { var code: Int }

// ---- 支撑桩（测试 target 内实现）----
enum BackupNoticeBuilder {
    static func notice(for asset: String) -> String { "" }
    static func didWarn(for asset: String) -> Bool { false }
}
enum NetworkModeResolver {
    static func resolve(isOnWifi: Bool, tailscaleActive: Bool) -> (baseURL: String, usesThirdParty: Bool, mode: String) {
        ("https://nas.local/api/v1", false, "lan")
    }
}
enum PermissionPromptBuilder {
    static func prompt(for status: PHAuthorizationStatus) -> (message: String, hasSettingsAction: Bool, settingsActionCanOpen: Bool) {
        ("", false, false)
    }
}
enum UI_CopyScanner { static var allUserFacingStrings: [String] { [] } }
enum BackupFlow { static var isForegroundOnly: Bool { true } }
enum PlistReader { static func infoPlist() throws -> [String: Any] { [:] } }
class KeychainStub {
    static let shared = KeychainStub()
    func hasToken(_ t: String) -> Bool { false }
}
class APIClient: APIClienting {
    var didClearToken = false
    var didRehead = false
    var lastUsedNetwork = "lan"
    init(baseURL: String, token: String) {}
    func pair(pairCode: String, deviceName: String) async throws -> PairData { PairData(token: "", deviceId: "") }
    func fetchAssets(since: String?) async throws -> AssetList { AssetList(assets: [], nextCursor: "") }
    func downloadRange(resourceID: String, start: Int, end: Int) async throws -> RangeChunk {
        RangeChunk(statusCode: 0, bytes: Data(), contentRange: "", etag: "")
    }
    func downloadFull(resourceID: String) async throws -> Data { Data() }
    func patchChunk(resourceID: String, offset: Int64, data: Data) async throws {}
}
// 生产类装配桩（真实实现由客户端提供，此处仅为测试可编译的占位声明）
class BackupStateDeriver: BackupStateDeriving {
    func deriveState(asset: AssetSnapshot, resources: [ResourceSnapshot]) -> VisibleState {
        VisibleState(label: "", sfSymbol: "", semanticColor: "")
    }
}
class AssetExporter: AssetExporting {
    func exportSources(for l: String) throws -> [ExportSource] { [] }
    func exportLivePair(for l: String) throws -> LivePair {
        LivePair(photoData: Data(), videoData: Data(), photoContentIdentifier: "",
                 videoContentIdentifier: "", exifDateTimeOriginal: "", creationDate: nil, location: nil)
    }
    func exportPairedVideoFile(for l: String) throws -> URL { URL(fileURLWithPath: "/tmp/v.mov") }
}
class AssetRestorer: AssetRestoring {
    func downloadPair(for l: String) throws -> LivePair {
        LivePair(photoData: Data(), videoData: Data(), photoContentIdentifier: "",
                 videoContentIdentifier: "", exifDateTimeOriginal: "", creationDate: nil, location: nil)
    }
    func restorePairToPhotoLibrary(for l: String) throws -> String { "" }
    func fetchAsset(localIdentifier: String) -> PHAsset? { nil }
    func lastCreationRequestSnapshot() -> CreationRequestSnapshot { CreationRequestSnapshot(creationDate: nil, location: nil) }
}
class UploadCoordinator: UploadCoordinating {
    var didOverwriteBytes = false
    func uploadFirstChunks(_ id: String, count: Int) async throws {}
    func localOffset(for id: String) -> Int64 { 0 }
    func headOffset(for id: String) async throws -> Int64 { 0 }
    func resumeUpload(from offset: Int64) async throws -> Int { 0 }
    func isComplete(_ id: String) -> Bool { false }
    func planBackup(snapshot: [String]) async throws -> BackupPlan { BackupPlan(itemsToUpload: [], itemsDeduped: []) }
    func pause(_ id: String) {}
    func resume(_ id: String) async throws {}
    func handlePatchConflict(for id: String) async throws -> Bool { false }
}

// ---- 通用测试工具（测试侧独立实现，不调用被测业务代码）----
func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

enum SourceScanner {
    // 仓库根目录（Xcode 环境通过环境变量 REPO_ROOT 注入）
    static var repoRoot: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["REPO_ROOT"] ?? "/repo")
    }

    // 生产源码根目录：只扫描这里，避免扫到 tests/ios 测试代码自身的禁用 API 字面量与注释
    // （那些字面量会导致 IOS-ZERO-05/06 无条件自命中恒红）。可用 IOS_SOURCE_ROOT 覆盖。
    static var productionRoot: URL {
        if let override = ProcessInfo.processInfo.environment["IOS_SOURCE_ROOT"] {
            return URL(fileURLWithPath: override)
        }
        return repoRoot.appendingPathComponent("ios/PhotoBackupApp")
    }

    // 反假绿保护：目录不存在或无 swift 文件时返回空数组会让"零命中"变成虚假通过。
    // 调用方必须先断言 !sources.isEmpty（见 IOS-ZERO-05/06 的 guardNonEmpty）。
    static func swiftSources(in root: URL) throws -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        return enumerator.allObjects.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
    }

    // MARK: - 上传/还原链路强约束扫描根（AC-13 语义口径）
    //
    // AC-13 红线只禁"作为上传源"，不是禁 PHImageManager 这个 API 本身：
    //   - 显示层（PhotoTile 缩略图、DetailViewModel 实况播放）用 PHImageManager 合法，
    //     因为产物仅用于屏幕渲染，不写回、不参与上传；详见 allowlistedDisplayFiles。
    //   - 上传/还原链路必须只走 PHAssetResourceManager 原始字节（technical-research §1.5/§9.1）。
    // 因此强约束扫描只针对下面 5 个链路文件，而非整个生产目录。
    static let uploadChainFileNames = [
        "PhotoExporter.swift",      // 静态图/视频原始字节导出
        "PhotoRestorer.swift",      // PHAssetCreationRequest 写回
        "TransferService.swift",    // tus 分片上传
        "DownloadService.swift",    // Range 下载原始字节
        "MetadataReader.swift",     // 配对字段/EXIF 读取
    ]

    // 显示层 allowlist：这些文件允许使用 PHImageManager，理由见下方 allowlistReasons。
    // 仅为口径说明与可读性，不参与扫描放行逻辑（扫描根本就不含它们）。
    static let allowlistedDisplayFiles = [
        "PhotoTile.swift",          // 缩略图渲染
        "DetailViewModel.swift",    // 实况播放预览
    ]

    // 从生产目录筛出上传/还原链路文件；缺文件由调用方 count 断言拦截（反漏扫假绿）。
    static func uploadChainSources(in root: URL) throws -> [URL] {
        try swiftSources(in: root).filter { uploadChainFileNames.contains($0.lastPathComponent) }
    }
}

// 语义化禁用规则：匹配真实调用形态，而非带点号的字面量。
// 反例教训：旧规则 "PHImageManager.requestImage" 对真实调用
//   PHImageManager.default().requestImage( / .requestLivePhoto( 均不命中，构成漏检假绿。
// 现按"类名 + 行为"组合匹配，覆盖 .default() 链式调用等所有形态。
struct ForbiddenCall {
    let label: String
    let pattern: String   // NSRegularExpression，逐文件匹配
}

let uploadChainForbiddenCalls: [ForbiddenCall] = [
    ForbiddenCall(label: "PHImageManager 显示层 API 作上传源（requestImage/requestLivePhoto 等任意形态）",
                  pattern: #"PHImageManager[^\n]{0,80}request[A-Za-z]*"#),
    ForbiddenCall(label: "UIImage 构造/派生上传源", pattern: #"UIImage\s*\("#),
    ForbiddenCall(label: "jpegData 解码再编码", pattern: #"jpegData\s*\("#),
    ForbiddenCall(label: "PHPickerViewController 派生上传源", pattern: #"PHPickerViewController"#),
    ForbiddenCall(label: "CGImageDestinationAddImage 重编码", pattern: #"CGImageDestinationAddImage"#),
    ForbiddenCall(label: "AVAssetWriter 重编码", pattern: #"AVAssetWriter"#),
    ForbiddenCall(label: "NSItemProvider.loadObject(UIImage) 派生上传源",
                  pattern: #"loadObject\s*\(\s*ofClass:\s*UIImage"#),
]

// 说明：上述 class 桩用于让测试在缺少生产实现时可编译自检；客户端接入真实实现后，
// 删除桩（或移除 @testable 依赖改为真实类型）即可，测试断言本身不变。
