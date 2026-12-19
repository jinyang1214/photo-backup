import Foundation
import Photos
import CoreLocation

/// 还原层：把服务端取回的原始字节用 PHAssetCreationRequest 原样写回相册。
/// 不解码、不重编码、不生成新配对 UUID —— 配对标识随字节原样恢复。
enum PhotoRestorer {

    struct RestoreInput {
        let photoURL: URL
        let pairedVideoURL: URL?     // Live Photo 必填；普通照片为 nil
        let creationDate: Date?
        let location: CLLocation?
        let expectedPhotoSHA: String
        let expectedVideoSHA: String?
    }

    enum RestoreError: LocalizedError {
        case unsupportedCombination
        case checksumMismatch(String)
        case missingPairedVideo
        case denied
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedCombination: return "当前系统不支持该资源组合的还原"
            case .checksumMismatch(let m): return "还原前校验失败：\(m)，拒绝写回"
            case .missingPairedVideo: return "缺少配套视频，无法保证还原为实况（AC-11）"
            case .denied: return "没有照片库写入权限"
            case .failed(let m): return "写入相册失败：\(m)"
            }
        }
    }

    /// 独立视频还原入参（mediaType == .video 的资产，唯一必需资源为 .video）。
    /// 与 RestoreInput 分开定义，Live Photo 还原路径逐字不变。
    struct VideoRestoreInput {
        let videoURL: URL
        let creationDate: Date?
        let location: CLLocation?
        let expectedVideoSHA: String
    }

    /// 前置检查：调用苹果官方 supportsAssetResourceTypes，避免读到贵的资源后发现类型组合无效。
    static func canRestoreAsLivePhoto() -> Bool {
        let types: [NSNumber] = [
            NSNumber(value: PHAssetResourceType.photo.rawValue),
            NSNumber(value: PHAssetResourceType.pairedVideo.rawValue)
        ]
        return PHAssetCreationRequest.supportsAssetResourceTypes(types)
    }

    /// 独立视频还原的类型支持检查（ADR-012）。
    static func canRestoreAsVideo() -> Bool {
        let types: [NSNumber] = [NSNumber(value: PHAssetResourceType.video.rawValue)]
        return PHAssetCreationRequest.supportsAssetResourceTypes(types)
    }

    /// 还原一个资产。写回前逐个校验 SHA-256，校验不过绝不写回（防止静默生成静态图冒充成功）。
    static func restore(_ input: RestoreInput) async throws -> String {
        let photoHash = try PhotoExporter.hashFile(input.photoURL)
        guard photoHash.sha == input.expectedPhotoSHA else {
            throw RestoreError.checksumMismatch("静态图 SHA-256 不符")
        }

        var videoHash: (size: Int64, sha: String)?
        if let videoURL = input.pairedVideoURL {
            guard let expected = input.expectedVideoSHA else {
                throw RestoreError.missingPairedVideo
            }
            videoHash = try PhotoExporter.hashFile(videoURL)
            guard videoHash?.sha == expected else {
                throw RestoreError.checksumMismatch("配套视频 SHA-256 不符")
            }
        }

        let isLive = input.pairedVideoURL != nil
        if isLive && !canRestoreAsLivePhoto() {
            throw RestoreError.unsupportedCombination
        }

        let creationDate = input.creationDate
        let location = input.location
        let photoFile = input.photoURL
        let videoFile = input.pairedVideoURL

        final class PlaceholderBox { var id: String? }
        let box = PlaceholderBox()

        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()

                // 资产级属性显式回写（双保险：资源字节已含 EXIF，这里再写一次结构化元数据）。
                request.creationDate = creationDate
                request.location = location

                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false // 保留沙盒原件，失败可重试
                request.addResource(with: .photo, fileURL: photoFile, options: options)

                if let videoFile {
                    request.addResource(with: .pairedVideo, fileURL: videoFile, options: options)
                }
                box.id = request.placeholderForCreatedAsset?.localIdentifier
            } completionHandler: { success, error in
                if let error {
                    c.resume(throwing: RestoreError.failed(error.localizedDescription))
                } else if !success {
                    c.resume(throwing: RestoreError.denied)
                } else {
                    c.resume()
                }
            }
        }

        _ = videoHash // 视频哈希已校验，此处仅保留变量供审计
        return box.id ?? ""
    }

    /// 还原一个独立视频资产：把服务端取回的 .video 原始字节用 .video 资源类型写回相册。
    /// 与 Live Photo 一样走原始字节、不解码不重编码；写回前先校验 SHA-256，
    /// 并显式回写 creationDate / location（AC-02 资产级元数据口径）。
    /// 注意：**不能**复用 .pairedVideo 写回，否则系统会把它当成实况组件而还原失败。
    static func restoreVideo(_ input: VideoRestoreInput) async throws -> String {
        let hash = try PhotoExporter.hashFile(input.videoURL)
        guard hash.sha == input.expectedVideoSHA else {
            throw RestoreError.checksumMismatch("视频 SHA-256 不符")
        }
        guard canRestoreAsVideo() else { throw RestoreError.unsupportedCombination }

        let creationDate = input.creationDate
        let location = input.location
        let videoFile = input.videoURL

        final class PlaceholderBox { var id: String? }
        let box = PlaceholderBox()

        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = creationDate
                request.location = location
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false // 保留沙盒原件，失败可重试
                request.addResource(with: .video, fileURL: videoFile, options: options)
                box.id = request.placeholderForCreatedAsset?.localIdentifier
            } completionHandler: { success, error in
                if let error {
                    c.resume(throwing: RestoreError.failed(error.localizedDescription))
                } else if !success {
                    c.resume(throwing: RestoreError.denied)
                } else {
                    c.resume()
                }
            }
        }
        return box.id ?? ""
    }
}
