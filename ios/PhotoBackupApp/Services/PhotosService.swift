import Foundation
import Photos
import UIKit
import CoreLocation

/// 照片库访问入口：权限、资产枚举、元数据读取。
/// 注意：此类只提供"原始字节"给 PhotoExporter，不提供任何解码后的图像产物给上传链路。
@MainActor
final class PhotosService: ObservableObject {
    @Published private(set) var authorizationStatus: PHAuthorizationStatus = .notDetermined
    @Published private(set) var isLimited: Bool = false

    /// 有限权限（AC-12）：必须提示覆盖不全并给跳转设置入口。
    var needsFullAccess: Bool {
        authorizationStatus == .limited || authorizationStatus == .denied || authorizationStatus == .restricted
    }

    func refreshAuthorization() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        authorizationStatus = status
        isLimited = (status == .limited)
    }

    /// 首次请求"所有照片"权限。有限权限下只能覆盖用户选中的照片。
    func requestFullAccess() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        authorizationStatus = status
        isLimited = (status == .limited)
    }

    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    /// 全量枚举照片与视频（MVP 不做按相册/日期选择性备份）。
    /// 按 creationDate 倒序，供时间线分组与增量备份基准。
    func fetchAllAssets() -> [PHAsset] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.includeHiddenAssets = false
        let result = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
        assets.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in assets.append(asset) }
        return assets
    }

    func asset(withLocalIdentifier id: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    /// 只取 Live Photo，用于"实况优先"备份与 P3 智能分类。
    func fetchLiveAssets() -> [PHAsset] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "mediaSubtype & %d != 0", PHAssetMediaSubtype.photoLive.rawValue
        )
        let result = PHAsset.fetchAssets(with: .image, options: options)
        var assets: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in assets.append(asset) }
        return assets
    }

    /// 从系统相册删除照片/视频（系统会弹确认框）。只删本机原片，不影响云空间备份。
    static func deleteFromLibrary(localIdentifier: String) async throws {
        guard let phAsset = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil).firstObject else {
            throw DeleteError.notFound
        }
        try await deleteFromLibrary(assets: [phAsset])
    }

    /// 批量从系统相册删除（系统只弹一次确认框）。只删本机原片，不影响云空间备份。
    static func deleteFromLibrary(assets: [PHAsset]) async throws {
        guard !assets.isEmpty else { throw DeleteError.notFound }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets as NSArray)
        }
    }

    enum DeleteError: LocalizedError {
        case notFound

        var errorDescription: String? {
            switch self {
            case .notFound: return "相册里找不到这张照片（可能已被删除）"
            }
        }
    }

    /// 资产级元数据：写入服务端用于还原时显式回写 creationDate / location。
    func metadata(for asset: PHAsset) -> AssetMetadata {
        AssetMetadata(
            localIdentifier: asset.localIdentifier,
            isLive: asset.mediaSubtypes.contains(.photoLive),
            creationDate: asset.creationDate,
            location: asset.location,
            favorite: asset.isFavorite,
            burstIdentifier: asset.burstIdentifier
        )
    }
}

struct AssetMetadata {
    let localIdentifier: String
    let isLive: Bool
    let creationDate: Date?
    let location: CLLocation?
    let favorite: Bool
    let burstIdentifier: String?
}

// MARK: - 本地指纹（备份对账用）

/// 本地照片指纹与必需资源类型：纯元数据计算，不导出原图、不读字节。
/// 上传前用于向服务端 /backup/plan 对账：内容未变的照片服务端直接说 skip，客户端零导出零哈希。
enum PhotoFingerprint {
    /// 一张 PHAsset 备份时必须导出的资源类型（与服务端 ResourceType 字符串一致）。
    static func requiredTypes(for asset: PHAsset) -> [String] {
        if asset.mediaSubtypes.contains(.photoLive) {
            return ["photo", "pairedVideo"]
        }
        if asset.mediaType == .video { return ["video"] }
        return ["photo"]
    }

    static func isLive(_ asset: PHAsset) -> Bool {
        asset.mediaSubtypes.contains(.photoLive)
    }

    /// 纯元数据指纹：修改时间（编辑/替换会变）+ 尺寸 + 时长 + 媒体子类型 + 必需资源类型。
    static func make(for asset: PHAsset) -> String {
        let modifiedMs = Int64(((asset.modificationDate ?? .distantPast).timeIntervalSince1970 * 1000).rounded())
        let durationMs = Int64((asset.duration * 1000).rounded())
        let types = requiredTypes(for: asset).joined(separator: ",")
        return "\(modifiedMs)|\(asset.pixelWidth)x\(asset.pixelHeight)|\(durationMs)|\(asset.mediaSubtypes.rawValue)|\(types)"
    }
}

// MARK: - 系统相册（本机「按相册」）

/// 系统相册的轻量视图模型：相册名 + 资产数 + 封面 localIdentifier（最多 4 张）。
/// 只由 PHAssetCollection / PHAsset 元数据构造，供首页展示；不含任何图像字节，
/// 缩略图仍由 ThumbnailLoader 按 localIdentifier 取，绝不参与上传/还原链路。
struct SystemAlbum: Identifiable, Hashable {
    /// 智能相册用 PHAssetCollection.localIdentifier；「全部照片」用固定 id。
    let id: String
    let title: String
    let count: Int
    /// 封面资产（最多 4 张，最新在前），用于 1 张大图 / 2x2 拼贴。
    let coverIdentifiers: [String]
    /// true = 全部照片（虚拟相册，非 PHAssetCollection）。
    let isAllPhotos: Bool

    /// 智能相册成员的真实 localIdentifier（取全部，按创建日期倒序）。
    /// 「全部照片」为空表示使用 app.localPhotos 全量。
    let memberIdentifiers: [String]
}

/// 读取系统真实相册（智能相册 + 用户相册），只读元数据。
/// 注意：全部方法为同步、线程安全；PHAssetCollection/PHAsset 的 fetch 仅取元数据，
/// 不做图像解码（缩略图统一走 ThumbnailLoader），不影响上传/备份底层。
enum SystemAlbumLoader {
    /// 取最多 N 张封面 + 全部成员 id（按创建日期倒序）。
    private static func members(of collection: PHAssetCollection, limit: Int) -> (covers: [String], all: [String], count: Int) {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.includeHiddenAssets = false
        let result = PHAsset.fetchAssets(in: collection, options: options)
        var covers: [String] = []
        var all: [String] = []
        all.reserveCapacity(result.count)
        result.enumerateObjects { asset, index, _ in
            let id = asset.localIdentifier
            all.append(id)
            if index < limit { covers.append(id) }
        }
        return (covers, all, result.count)
    }

    /// 全部照片（虚拟相册）：用全量 PHAsset，与本机照片流同一口径。
    private static func allPhotos(coverLimit: Int) -> SystemAlbum {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.includeHiddenAssets = false
        let result = PHAsset.fetchAssets(with: options)
        var covers: [String] = []
        result.enumerateObjects { asset, index, _ in
            if index < coverLimit { covers.append(asset.localIdentifier) }
        }
        return SystemAlbum(
            id: "system-all-photos", title: "全部照片", count: result.count,
            coverIdentifiers: covers, isAllPhotos: true, memberIdentifiers: []
        )
    }

    /// 读取系统相册列表：全部照片 + 智能相册 + 用户相册，过滤空相册。
    /// 排序：全部照片置顶，其余按数量降序（与 iOS 照片 App 观感一致）。
    static func fetchSystemAlbums(coverLimit: Int = 4) -> [SystemAlbum] {
        var albums: [SystemAlbum] = [allPhotos(coverLimit: coverLimit)]

        let smart = PHAssetCollection.fetchAssetCollections(
            with: .smartAlbum, subtype: .any, options: nil
        )
        smart.enumerateObjects { collection, _, _ in
            let m = members(of: collection, limit: coverLimit)
            guard m.count > 0 else { return }
            albums.append(SystemAlbum(
                id: collection.localIdentifier,
                title: collection.localizedTitle ?? "相册",
                count: m.count,
                coverIdentifiers: m.covers,
                isAllPhotos: false,
                memberIdentifiers: m.all
            ))
        }

        let user = PHAssetCollection.fetchAssetCollections(
            with: .album, subtype: .any, options: nil
        )
        user.enumerateObjects { collection, _, _ in
            let m = members(of: collection, limit: coverLimit)
            guard m.count > 0 else { return }
            albums.append(SystemAlbum(
                id: collection.localIdentifier,
                title: collection.localizedTitle ?? "相册",
                count: m.count,
                coverIdentifiers: m.covers,
                isAllPhotos: false,
                memberIdentifiers: m.all
            ))
        }

        // 去重（同一相册可能被多个 subtype 返回）：按 id 保留第一条。
        var seen = Set<String>()
        albums = albums.filter { seen.insert($0.id).inserted }

        // 排序：全部照片置顶，其余按数量降序；数量相同按标题稳定排序。
        let rest = albums.dropFirst().sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.title < $1.title
        }
        return [albums[0]] + rest
    }

    /// 按相册 id 找到系统相册（用于详情页取成员）。
    static func album(withIdentifier id: String, coverLimit: Int = 4) -> SystemAlbum? {
        fetchSystemAlbums(coverLimit: coverLimit).first { $0.id == id }
    }
}
