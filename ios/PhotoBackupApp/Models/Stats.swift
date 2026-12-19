import Foundation

struct FailedItem: Decodable, Hashable {
    let assetId: String
    let reason: String
    let resourceType: String?
}

/// AC-08 校验报告数据源。failedCount 仅计必需资源 failed（AC-10）。
struct StatsData: Decodable {
    let assetCount: Int
    let livePhotoCount: Int
    let readyCount: Int
    let partialCount: Int
    let failedCount: Int
    let sizeBytes: Int64
    let failedItems: [FailedItem]
}

struct ManifestResource: Decodable {
    let type: ResourceType
    let size: Int64
    let sha256: String
    let status: ResourceStatus
}

struct ManifestItem: Decodable {
    let assetId: String
    let status: AssetStatus
    let isLive: Bool
    let contentIdentifier: String?
    let creationDate: Date?
    let exifJson: String?
    let sha256: String?
    let resources: [ManifestResource]
}

struct ManifestData: Decodable {
    let nextCursor: String
    let items: [ManifestItem]
}

/// 校验三要素结果（P4 详情页"零丢失可验证"证据卡）。
struct IntegrityCheck: Hashable {
    enum Item: String, Hashable {
        case livePair, exif, originalBytes
    }

    var livePair: Bool
    var exif: Bool
    var originalBytes: Bool

    var allPassed: Bool { livePair && exif && originalBytes }

    func passed(_ item: Item) -> Bool {
        switch item {
        case .livePair: return livePair
        case .exif: return exif
        case .originalBytes: return originalBytes
        }
    }
}
