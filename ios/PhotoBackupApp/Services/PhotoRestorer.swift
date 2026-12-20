import Foundation
import Photos
import CoreLocation
import UniformTypeIdentifiers

/// 串行化相册写入：同一时刻只允许一个 performChanges。
/// 并发提交多个写入请求时 Photos 会随机返回 PHPhotosErrorDomain -1/3302。
actor PhotoLibraryWriteGate {
    static let shared = PhotoLibraryWriteGate()
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            waiters.append(c)
        }
    }

    func release() {
        if waiters.isEmpty {
            busy = false
        } else {
            let next = waiters.removeFirst()
            next.resume()
        }
    }
}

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

        // 关键修复：临时文件原本是 .bin，Photos 按扩展名判类型会把资源当成 public.data 拒绝
        // （报 PHPhotosErrorDomain -1）。写入前按文件头识别真实格式、改成正确后缀并显式带 UTI。
        let preparedPhoto = try prepareResourceFile(input.photoURL)
        var preparedVideo: (url: URL, uti: String)?
        if let videoURL = input.pairedVideoURL {
            preparedVideo = try prepareResourceFile(videoURL)
        }

        let creationDate = input.creationDate
        let location = input.location
        let photoFile = preparedPhoto.url
        let photoUTI = preparedPhoto.uti
        let videoFile = preparedVideo?.url
        let videoUTI = preparedVideo?.uti

        final class PlaceholderBox { var id: String? }
        let box = PlaceholderBox()

        await PhotoLibraryWriteGate.shared.acquire()
        do {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()

                    // 资产级属性显式回写（双保险：资源字节已含 EXIF，这里再写一次结构化元数据）。
                    request.creationDate = creationDate
                    request.location = location

                    let photoOptions = PHAssetResourceCreationOptions()
                    photoOptions.shouldMoveFile = false // 保留沙盒原件，失败可重试
                    photoOptions.uniformTypeIdentifier = photoUTI
                    request.addResource(with: .photo, fileURL: photoFile, options: photoOptions)

                    if let videoFile, let videoUTI {
                        let videoOptions = PHAssetResourceCreationOptions()
                        videoOptions.shouldMoveFile = false
                        videoOptions.uniformTypeIdentifier = videoUTI
                        request.addResource(with: .pairedVideo, fileURL: videoFile, options: videoOptions)
                    }
                    box.id = request.placeholderForCreatedAsset?.localIdentifier
                } completionHandler: { success, error in
                    if let error {
                        c.resume(throwing: RestoreError.failed(describe(error)))
                    } else if !success {
                        c.resume(throwing: RestoreError.denied)
                    } else {
                        c.resume()
                    }
                }
            }
            await PhotoLibraryWriteGate.shared.release()
        } catch {
            await PhotoLibraryWriteGate.shared.release()
            throw error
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

        let prepared = try prepareResourceFile(input.videoURL)
        let creationDate = input.creationDate
        let location = input.location
        let videoFile = prepared.url
        let videoUTI = prepared.uti

        final class PlaceholderBox { var id: String? }
        let box = PlaceholderBox()

        await PhotoLibraryWriteGate.shared.acquire()
        do {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    request.creationDate = creationDate
                    request.location = location
                    let options = PHAssetResourceCreationOptions()
                    options.shouldMoveFile = false // 保留沙盒原件，失败可重试
                    options.uniformTypeIdentifier = videoUTI
                    request.addResource(with: .video, fileURL: videoFile, options: options)
                    box.id = request.placeholderForCreatedAsset?.localIdentifier
                } completionHandler: { success, error in
                    if let error {
                        c.resume(throwing: RestoreError.failed(describe(error)))
                    } else if !success {
                        c.resume(throwing: RestoreError.denied)
                    } else {
                        c.resume()
                    }
                }
            }
            await PhotoLibraryWriteGate.shared.release()
        } catch {
            await PhotoLibraryWriteGate.shared.release()
            throw error
        }
        return box.id ?? ""
    }

    // MARK: - 文件格式识别与错误描述

    /// 按文件头识别真实类型：改名为正确后缀并返回显式 UTI（Photos 不再靠 .bin 猜类型）。
    private static func prepareResourceFile(_ url: URL) throws -> (url: URL, uti: String) {
        let fmt = detectFormat(url)
        var ext = url.pathExtension.lowercased()
        if ext == "jpeg" { ext = "jpg" }
        if ext == fmt.ext {
            return (url, fmt.uti)
        }
        let base = url.deletingPathExtension().lastPathComponent
        let dest = url.deletingLastPathComponent().appendingPathComponent(base + "." + fmt.ext)
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.moveItem(at: url, to: dest)
        return (dest, fmt.uti)
    }

    private static func detectFormat(_ url: URL) -> (uti: String, ext: String) {
        let header = readHeader(url)
        let b = [UInt8](header)
        if b.count >= 8, b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 {
            return (UTType.png.identifier, "png")
        }
        if b.count >= 3, b[0] == 0xFF, b[1] == 0xD8, b[2] == 0xFF {
            return (UTType.jpeg.identifier, "jpg")
        }
        if b.count >= 12, b[4] == 0x66, b[5] == 0x74, b[6] == 0x79, b[7] == 0x70 {
            let brand = String(bytes: b[8..<12], encoding: .ascii) ?? ""
            switch brand {
            case "qt  ":
                return (UTType.quickTimeMovie.identifier, "mov")
            case "heic", "heix", "hevc", "hevx":
                return (UTType.heic.identifier, "heic")
            case "mif1", "msf1":
                return (UTType.heif.identifier, "heif")
            default:
                return (UTType.mpeg4Movie.identifier, "mp4")
            }
        }
        return (UTType.data.identifier, "bin")
    }

    private static func readHeader(_ url: URL, count: Int = 16) -> Data {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? fh.close() }
        if let data = try? fh.read(upToCount: count) {
            return data ?? Data()
        }
        return Data()
    }

    /// 错误描述以系统域名+错误码开头，避免界面截断后看不到关键信息。
    private static func describe(_ error: Error) -> String {
        let ns = error as NSError
        var text = "\(ns.domain) \(ns.code) · \(ns.localizedDescription)"
        if let under = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            text += "（底层 \(under.domain) \(under.code)）"
        }
        return text
    }
}
