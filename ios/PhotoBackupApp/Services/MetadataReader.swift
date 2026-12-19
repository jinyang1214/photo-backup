import Foundation
import ImageIO
import AVFoundation
import CoreMedia

/// 只读元数据提取层：从 PhotoExporter 已导出的原始字节文件中读取 EXIF 与实况配对标识，
/// 供资源登记时上报给服务端，供 F3 完整性校验（AC-01/AC-02）使用。
///
/// 硬约束：
/// - 本文件只做“读”，绝不生成、修改、重新编码任何图像字节
/// - 上传源始终是 PhotoExporter 导出的原始文件，与本层输出无任何数据依赖
/// - 不使用任何图像或视频编码器，字节无写回路径，禁用 API 清单零命中，可独立 grep 审计
enum MetadataReader {

    struct Metadata {
        let exifJson: String?
        let contentIdentifier: String?
    }

    enum MetadataError: LocalizedError {
        /// 静态图与配套视频的配对标识不一致：这不是一张真正的 Live Photo，
        /// 继续上传会被服务端 409 拒绝，更糟的是会还原出断裂的实况照片。
        case pairingMismatch(photo: String, video: String)

        var errorDescription: String? {
            switch self {
            case .pairingMismatch(let photo, let video):
                return "静态图与配套视频的实况配对标识不一致（\(photo) / \(video)），已停止上传以免还原出断裂的实况照片"
            }
        }
    }

    /// 从导出结果中读取元数据。EXIF 读取失败降级 nil；
    /// 但配对标识不一致是零丢失红线，必须在上传前抛出，不能静默上报。
    static func read(from exported: PhotoExporter.ExportResult) async throws -> Metadata {
        // 独立视频资产（mediaType == .video）：唯一必需资源 .video，没有图像 EXIF、
        // 也没有实况配对编号。改读只读 QuickTime 元数据，禁止把 CGImageSource 的
        // 空结果上报成"元数据缺失"（ADR-012）。
        if !exported.isLive, let video = exported.resources.first(where: { $0.type == .video }) {
            return Metadata(
                exifJson: await readVideoMetadataJSON(video.fileURL),
                contentIdentifier: nil
            )
        }
        let photo = exported.resources.first { $0.type == .photo }
            ?? exported.resources.first { $0.type == .fullSizePhoto }

        var exif: String?
        var photoCID: String?
        if let photo {
            exif = readEXIFJSON(photo.fileURL)
            // 静态图 MakerNote 17 是 Apple 实况配对的权威标识（随原始字节保留）。
            photoCID = readMakerNoteIdentifier(photo.fileURL)
        }

        // 两侧都读：仅在 photo 缺失时才回退会漏掉「图 + 无关视频」的错配。
        var pairedCID: String?
        if let video = exported.resources.first(where: {
            $0.type == .pairedVideo || $0.type == .fullSizePairedVideo
        }) {
            pairedCID = await readQuickTimeIdentifier(video.fileURL)
        }

        let cid = try resolveContentIdentifier(photo: photoCID, pairedVideo: pairedCID)
        return Metadata(exifJson: exif, contentIdentifier: cid)
    }

    /// 纯函数：两侧配对标识必须一致，否则抛错。抽出来便于单测锁定零丢失口径。
    /// 返回的单一值会用于该资产全部资源登记，保证服务端不会收到不一致的 contentIdentifier。
    static func resolveContentIdentifier(photo: String?, pairedVideo: String?) throws -> String? {
        if let photo, let pairedVideo, photo != pairedVideo {
            throw MetadataError.pairingMismatch(photo: photo, video: pairedVideo)
        }
        return photo ?? pairedVideo
    }

    // MARK: - EXIF JSON

    private static func readEXIFJSON(_ url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let safe = jsonSafe(props) as? [String: Any],
              JSONSerialization.isValidJSONObject(safe),
              let data = try? JSONSerialization.data(withJSONObject: safe, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return json
    }

    /// 把 ImageIO 的 CFString 键字典递归转成 JSONSerialization 可接受的 String 键结构。
    private static func jsonSafe(_ value: Any) -> Any? {
        if let dict = value as? [CFString: Any] {
            var out: [String: Any] = [:]
            for (key, val) in dict {
                if let safe = jsonSafe(val) { out[String(key)] = safe }
            }
            return out
        }
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (key, val) in dict {
                if let safe = jsonSafe(val) { out[key] = safe }
            }
            return out
        }
        if let array = value as? [Any] {
            return array.compactMap { jsonSafe($0) }
        }
        if let number = value as? NSNumber { return number }
        if let string = value as? String { return string }
        return nil // Data / 自定义对象不写入 JSON，静默丢弃
    }

    /// 视频只读元数据：时长 + QuickTime metadata 键值，产出 JSON 字符串上报服务端。
    /// 严格只读 AVAsset 属性，不生成、不修改、不重编码任何视频字节。
    private static func readVideoMetadataJSON(_ url: URL) async -> String? {
        let asset = AVAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return nil }
        var payload: [String: Any] = ["durationSeconds": duration.seconds]
        if let items = try? await asset.loadMetadata(for: .quickTimeMetadata) {
            var fields: [String: String] = [:]
            for item in items {
                guard let key = item.identifier?.rawValue,
                      let value = try? await item.load(.stringValue),
                      let value else { continue }
                fields[key] = value
            }
            if !fields.isEmpty { payload["quickTimeMetadata"] = fields }
        }
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return json
    }

    // MARK: - 配对标识

    private static func readMakerNoteIdentifier(_ url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let maker = props[kCGImagePropertyMakerAppleDictionary] else { return nil }
        var value: Any?
        if let dict = maker as? [CFString: Any] {
            value = dict["17" as CFString]
        } else if let dict = maker as? [String: Any] {
            value = dict["17"]
        }
        return value as? String
    }

    private static func readQuickTimeIdentifier(_ url: URL) async -> String? {
        let asset = AVAsset(url: url)
        guard let metadata = try? await asset.loadMetadata(for: .quickTimeMetadata) else { return nil }
        for item in metadata where item.commonKey?.rawValue == "identifier" {
            // AVMetadataItem 的 .stringValue 是 AVAsyncProperty<Root, String?>。
            if let string = try? await item.load(.stringValue) { return string }
        }
        return nil
    }
}
