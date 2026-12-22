import Foundation
import Photos
import CryptoKit
import CoreLocation

/// 零丢失导出层：只走 PHAssetResourceManager 原始字节流。
///
/// 硬约束（ADR-002 / SPEC AC-13 / technical-research 7.1）：
/// - 禁止任何渲染/解码后的图像对象作为上传源，只使用底层原始字节
/// - 禁止解码再编码、禁止生成新配对 UUID
/// - 静态图用 requestData 流式落盘；视频（可能 >4GB）必须用 writeData(toFile:) 直接落盘，禁止累积到内存
/// 本文件不含任何上述被禁 API，可用 grep 独立审计。
enum PhotoExporter {

    struct ExportedResource {
        let type: ResourceType
        let fileURL: URL
        let size: Int64
        let sha256: String
        let uti: String?
        let originalFilename: String
    }

    struct ExportResult {
        let localIdentifier: String
        let resources: [ExportedResource]
        let isLive: Bool
        let creationDate: Date?
        let location: CLLocation?
        let mediaSubtypes: PHAssetMediaSubtype
    }

    enum ExportError: LocalizedError {
        case noRequiredResource(String)
        case unsupportedType(String)
        case writeFailed(String)
        case hashMismatch
        case cancelled

        var errorDescription: String? {
            switch self {
            case .noRequiredResource(let id): return "资产缺少必需资源，无法零丢失导出：\(id)"
            case .unsupportedType(let t): return "不支持的资源类型：\(t)"
            case .writeFailed(let m): return "原始字节落盘失败：\(m)"
            case .hashMismatch: return "导出后 SHA-256 与流式摘要不一致"
            case .cancelled: return "导出已取消"
            }
        }
    }

    /// 把一个 PHAsset 的全部必需资源按原始字节流式导出到沙盒临时目录。
    /// 一个字节不改：配对标识（MakerNote 17 / QuickTime content.identifier）随字节原样保留。
    /// - Parameter types: 资源级差集（plan 的 missingTypes，如只缺 pairedVideo）：只导出这些类型；
    ///   nil/空/不匹配时导出全部必需资源（绝不因差集漏掉应传资源）。
    static func export(asset: PHAsset, into directory: URL, types: Set<String>? = nil) async throws -> ExportResult {
        let resources = PHAssetResource.assetResources(for: asset)
        let isLive = asset.mediaSubtypes.contains(.photoLive)

        // 必需资源集合：Live Photo = .photo + .pairedVideo；普通照片 = .photo；视频 = .video。
        var required: [PHAssetResource] = []
        if isLive {
            required = resources.filter { $0.type == .photo || $0.type == .pairedVideo }
            guard required.count == 2 else {
                throw ExportError.noRequiredResource(asset.localIdentifier)
            }
        } else if asset.mediaType == .image {
            guard let photo = resources.first(where: { $0.type == .photo }) else {
                throw ExportError.noRequiredResource(asset.localIdentifier)
            }
            required = [photo]
        } else if asset.mediaType == .video {
            guard let video = resources.first(where: { $0.type == .video }) else {
                throw ExportError.noRequiredResource(asset.localIdentifier)
            }
            required = [video]
        }

        guard !required.isEmpty else {
            throw ExportError.unsupportedType(asset.localIdentifier)
        }

        // 资源级差集：只导出服务端缺的资源类型（plan 的 missingTypes）；过滤后为空则退回全部必需资源。
        if let types, !types.isEmpty {
            let filtered = required.filter { types.contains(map($0.type).rawValue) }
            if !filtered.isEmpty {
                required = filtered
            }
        }

        var exported: [ExportedResource] = []
        for resource in required {
            let type = map(resource.type)
            let file = directory.appendingPathComponent(
                "\(sanitize(asset.localIdentifier))-\(resource.type.rawValue).bin"
            )
            let result = try await writeRaw(resource, to: file)
            exported.append(ExportedResource(
                type: type,
                fileURL: file,
                size: result.size,
                sha256: result.sha,
                uti: resource.uniformTypeIdentifier,
                originalFilename: resource.originalFilename
            ))
        }

        return ExportResult(
            localIdentifier: asset.localIdentifier,
            resources: exported,
            isLive: isLive,
            creationDate: asset.creationDate,
            location: asset.location,
            mediaSubtypes: asset.mediaSubtypes
        )
    }

    // MARK: - 原始字节落盘

    private static func writeRaw(
        _ resource: PHAssetResource,
        to fileURL: URL
    ) async throws -> (size: Int64, sha: String) {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true // iCloud 未本地化原图：拉原图，不拿缩略图

        if resource.type == .pairedVideo || resource.type == .video {
            // 大视频：直接写文件，禁止 requestData 累积到 NSMutableData（OOM）。
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                PHAssetResourceManager.default().writeData(
                    for: resource,
                    toFile: fileURL,
                    options: options
                ) { error in
                    if let error { c.resume(throwing: error) } else { c.resume() }
                }
            }
        } else {
            // 静态图：流式回调逐块写盘，内存恒定不随文件大小增长。
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            FileManager.default.createFile(atPath: fileURL.path, contents: nil)
            guard let handle = try? FileHandle(forWritingTo: fileURL) else {
                throw ExportError.writeFailed("无法打开目标文件")
            }
            defer { try? handle.close() }

            var streamError: Error?
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                PHAssetResourceManager.default().requestData(
                    for: resource,
                    options: options,
                    dataReceivedHandler: { chunk in
                        guard streamError == nil else { return }
                        do { try handle.write(contentsOf: chunk) }
                        catch { streamError = error }
                    },
                    completionHandler: { error in
                        if let error { c.resume(throwing: error) }
                        else if let streamError { c.resume(throwing: streamError) }
                        else { c.resume() }
                    }
                )
            }
        }

        return try hashFile(fileURL)
    }

    /// 流式 SHA-256：不把整个文件读进内存，>4GB 亦安全。
    static func hashFile(_ url: URL) throws -> (size: Int64, sha: String) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        var total: Int64 = 0
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
            total += Int64(chunk.count)
        }
        guard total > 0 else { throw ExportError.hashMismatch }
        let digest = hasher.finalize()
        return (total, digest.map { String(format: "%02x", $0) }.joined())
    }

    // MARK: - 映射

    private static func map(_ t: PHAssetResourceType) -> ResourceType {
        switch t {
        case .photo: return .photo
        case .pairedVideo: return .pairedVideo
        case .video: return .video
        case .alternatePhoto: return .alternatePhoto
        case .audio: return .audio
        case .fullSizePhoto: return .fullSizePhoto
        case .fullSizePairedVideo: return .fullSizePairedVideo
        case .adjustmentData: return .adjustmentData
        @unknown default: return .alternatePhoto
        }
    }

    private static func sanitize(_ id: String) -> String {
        id.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
    }
}
