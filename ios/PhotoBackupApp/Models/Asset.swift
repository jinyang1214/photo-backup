import Foundation

/// assets.status：服务端维护的汇总态，仅四态（七态 UI 由客户端派生，见 BackupState）。
enum AssetStatus: String, Codable {
    case pending, partial, ready, deleted
}

/// resources.type：photo/pairedVideo/video 为必需；其余为可选（七态错误口径）。
enum ResourceType: String, Codable, CaseIterable {
    case photo, pairedVideo, video, alternatePhoto, audio
    case fullSizePhoto, fullSizePairedVideo, adjustmentData

    /// 与 openapi.yaml ResourceType 描述一致：MVP 还原只依赖必需资源。
    var isRequiredByDefault: Bool {
        switch self {
        case .photo, .pairedVideo, .video: return true
        default: return false
        }
    }

    var displayName: String {
        switch self {
        case .photo: return "原始照片"
        case .pairedVideo: return "配套视频"
        case .video: return "视频"
        case .alternatePhoto: return "替代照片"
        case .audio: return "音频"
        case .fullSizePhoto: return "全尺寸照片"
        case .fullSizePairedVideo: return "全尺寸配套视频"
        case .adjustmentData: return "编辑参数"
        }
    }
}

enum ResourceStatus: String, Codable {
    case pending, uploading, ready, failed
}

/// GET /assets 与 /assets/{id} 共用的资产模型。
struct Asset: Codable, Identifiable, Hashable {
    let id: String
    let deviceId: String
    var localIdentifier: String?
    var status: AssetStatus
    var isLive: Bool
    var creationDate: Date?
    var location: String?
    var exifJson: String?
    var contentIdentifier: String?
    var sha256: String?
    var updatedAt: Date?
    /// 上传该资产的设备名（家庭共享库用于区分“谁传的”）；旧服务端不返回时为 nil。
    var ownerName: String?

    enum CodingKeys: String, CodingKey {
        case id, deviceId, localIdentifier, status, isLive
        case creationDate, location, exifJson, contentIdentifier, sha256, updatedAt
        case ownerName
    }

    /// 显式成员初始化器（自定义 decoder init 会抑制编译器合成）。
    init(
        id: String,
        deviceId: String,
        localIdentifier: String?,
        status: AssetStatus,
        isLive: Bool,
        creationDate: Date?,
        location: String?,
        exifJson: String?,
        contentIdentifier: String?,
        sha256: String?,
        updatedAt: Date?,
        ownerName: String? = nil
    ) {
        self.id = id
        self.deviceId = deviceId
        self.localIdentifier = localIdentifier
        self.status = status
        self.isLive = isLive
        self.creationDate = creationDate
        self.location = location
        self.exifJson = exifJson
        self.contentIdentifier = contentIdentifier
        self.sha256 = sha256
        self.updatedAt = updatedAt
        self.ownerName = ownerName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        deviceId = try c.decode(String.self, forKey: .deviceId)
        localIdentifier = try c.decodeIfPresent(String.self, forKey: .localIdentifier)
        status = try c.decode(AssetStatus.self, forKey: .status)
        isLive = try c.decode(Bool.self, forKey: .isLive)
        creationDate = ISO8601DateFormatter.pp.decodeDate(forKey: .creationDate, from: c)
        exifJson = try c.decodeIfPresent(String.self, forKey: .exifJson)
        contentIdentifier = try c.decodeIfPresent(String.self, forKey: .contentIdentifier)
        sha256 = try c.decodeIfPresent(String.self, forKey: .sha256)
        updatedAt = ISO8601DateFormatter.pp.decodeDate(forKey: .updatedAt, from: c)
        ownerName = try c.decodeIfPresent(String.self, forKey: .ownerName)

        // location 在服务端是 JSON 字符串 {"lat":..,"lng":..}，原样保留用于还原回写。
        if let raw = try c.decodeIfPresent(String.self, forKey: .location) {
            location = raw
        } else {
            location = nil
        }
    }
}

/// GET /assets/{assetId}/resources 的单行资源。
struct Resource: Codable, Identifiable, Hashable {
    let id: String
    let assetId: String
    let type: ResourceType
    let size: Int64
    let sha256: String
    let status: ResourceStatus
    let offset: Int64
    let storagePath: String?
    let isRequired: Bool
}

extension Resource {
    /// 供测试夹具/适配层从 (status, isRequired, offset) 构造（QA TestFixtures 桥接用）。
    /// 放在 extension 中以保留编译器合成的成员初始化器。
    init(status: ResourceStatus, isRequired: Bool, offset: Int64) {
        self.init(
            id: "r-test", assetId: "a-test", type: .photo, size: 0,
            sha256: "", status: status, offset: offset, storagePath: nil,
            isRequired: isRequired
        )
    }
}

extension Asset {
    /// 供测试夹具/适配层从服务端四态构造最小资产（QA TestFixtures 桥接用）。
    init(status: AssetStatus, isLive: Bool = false) {
        self.init(
            id: "a-test", deviceId: "d-test", localIdentifier: nil,
            status: status, isLive: isLive, creationDate: nil, location: nil,
            exifJson: nil, contentIdentifier: nil, sha256: nil, updatedAt: nil
        )
    }
}

struct AssetListData: Decodable {
    let assets: [Asset]
    let nextCursor: String
}

struct ResourceListData: Decodable {
    let resources: [Resource]
}

struct PairData: Decodable {
    let token: String
    let deviceId: String
}

struct RegisterResult: Decodable {
    let resource: Resource
    let dedup: Bool
    let uploadUrl: String?
}

/// 资源登记请求。锁定三字段之外扩展服务端支持的元数据超集。
/// - isLive 为可选布尔（对应后端 *bool）：nil = 未传（服务端按 Live Photo 保守处理，
///   单 .photo 永远停在 partial）；false = 显式静态照片（单 .photo ready 后转 ready）；
///   true = 显式 Live Photo。静态照片必须显式传 false，否则 UI 永久“部分备份”。
/// - 编码用 encodeIfPresent，nil 字段完全省略，精确表达“未传”语义。
struct RegisterRequest: Encodable {
    let type: ResourceType
    let size: Int64
    let sha256: String
    var localIdentifier: String? = nil
    var isLive: Bool? = nil
    var creationDate: String? = nil
    var location: String? = nil
    var exifJson: String? = nil
    var contentIdentifier: String? = nil
    /// 本地照片指纹（修改时间+尺寸+资源类型），供服务端对账识别内容变化；可选。
    var fingerprint: String? = nil

    enum CodingKeys: String, CodingKey {
        case type, size, sha256, localIdentifier, isLive
        case creationDate, location, exifJson, contentIdentifier, fingerprint
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(type, forKey: .type)
        try c.encode(size, forKey: .size)
        try c.encode(sha256, forKey: .sha256)
        try c.encodeIfPresent(localIdentifier, forKey: .localIdentifier)
        try c.encodeIfPresent(isLive, forKey: .isLive)
        try c.encodeIfPresent(creationDate, forKey: .creationDate)
        try c.encodeIfPresent(location, forKey: .location)
        try c.encodeIfPresent(exifJson, forKey: .exifJson)
        try c.encodeIfPresent(contentIdentifier, forKey: .contentIdentifier)
        try c.encodeIfPresent(fingerprint, forKey: .fingerprint)
    }
}

struct CompleteRequest: Encodable {
    let uploadedSize: Int64
    let checksum: String
}

struct PairRequest: Encodable {
    let pairCode: String
    let deviceName: String
    /// 已有设备身份时带上，服务端沿用同一设备并轮换 token，重新配对不会丢历史备份。
    let deviceId: String?
}

extension ISO8601DateFormatter {
    static let pp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    func decodeDate<C: CodingKey>(forKey key: C, from container: KeyedDecodingContainer<C>) -> Date? {
        guard let s = try? container.decodeIfPresent(String.self, forKey: key) else { return nil }
        return date(from: s) ?? ISO8601DateFormatter.loose.date(from: s)
    }

    static let loose: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
}
