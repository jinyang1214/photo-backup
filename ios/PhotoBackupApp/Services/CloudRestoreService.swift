import Foundation
import Photos
import CoreLocation

/// 从当前活动云端（主机或家中备机）下载一个云备份资产并按原始字节还原写入 iPhone 相册。
/// 单张详情「下载原图」与网格批量下载共用：只读云端，写回前逐资源校验 SHA-256（零丢失红线）。
enum CloudRestoreService {
    enum RestoreError: LocalizedError {
        case incomplete
        case missingPhoto
        case missingVideo

        var errorDescription: String? {
            switch self {
            case .incomplete: return "云端备份不完整（有资源尚未就绪），无法下载还原"
            case .missingPhoto: return "云端缺少照片原文件，无法下载还原"
            case .missingVideo: return "云端缺少视频原文件，无法下载还原"
            }
        }
    }

    /// 下载并还原一个资产到相册；返回完成提示文案（与单张详情原有文案一致）。
    @discardableResult
    static func restoreAsset(
        assetID: String,
        baseURL: String,
        token: String? = nil
    ) async throws -> String {
        let network = NetworkService.shared
        let detail: Asset = try await network.request(
            baseURL: baseURL, path: "/assets/\(assetID)", token: token
        )
        let list: ResourceListData = try await network.request(
            baseURL: baseURL, path: "/assets/\(assetID)/resources", token: token
        )
        let resources = list.resources
        let needed = resources.filter { $0.isRequired && $0.status == .ready }
        guard !needed.isEmpty else { throw RestoreError.incomplete }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("restore-\(assetID)", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var photoURL: URL?
        var videoURL: URL?
        var movieURL: URL?
        var photoSHA = ""
        var videoSHA: String?
        var movieSHA = ""

        for resource in needed {
            let file = dir.appendingPathComponent(resource.type.rawValue + ".bin")
            try await DownloadService.shared.download(
                baseURL: baseURL,
                resourceID: resource.id,
                expectedSHA: resource.sha256,
                expectedSize: resource.size,
                to: file,
                token: token,
                onProgress: { _ in },
                shouldPause: { false }
            )
            switch resource.type {
            case .photo:
                photoURL = file
                photoSHA = resource.sha256
            case .pairedVideo:
                videoURL = file
                videoSHA = resource.sha256
            case .video:
                movieURL = file
                movieSHA = resource.sha256
            default:
                break
            }
        }

        let location = decodeLocation(detail.location)
        let isVideo = resources.contains { $0.type == .video }
        if isVideo {
            guard let movieURL else { throw RestoreError.missingVideo }
            _ = try await PhotoRestorer.restoreVideo(PhotoRestorer.VideoRestoreInput(
                videoURL: movieURL,
                creationDate: detail.creationDate,
                location: location,
                expectedVideoSHA: movieSHA
            ))
            return "视频 / 拍摄时间 / 地点完整还原"
        }

        guard let photoURL else { throw RestoreError.missingPhoto }
        _ = try await PhotoRestorer.restore(PhotoRestorer.RestoreInput(
            photoURL: photoURL,
            pairedVideoURL: detail.isLive ? videoURL : nil,
            creationDate: detail.creationDate,
            location: location,
            expectedPhotoSHA: photoSHA,
            expectedVideoSHA: videoSHA
        ))
        return "实况 / EXIF / 原图完整还原"
    }

    private static func decodeLocation(_ raw: String?) -> CLLocation? {
        guard let raw, let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Double],
              let lat = json["lat"], let lng = json["lng"] else { return nil }
        return CLLocation(latitude: lat, longitude: lng)
    }
}
