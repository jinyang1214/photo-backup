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
