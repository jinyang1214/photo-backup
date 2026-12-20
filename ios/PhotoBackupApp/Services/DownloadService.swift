import Foundation
import CryptoKit

/// HTTP Range 下载：分片续传、逐字节 SHA-256 校验，供 PHAssetCreationRequest 还原使用。
/// 服务端不做任何转码，客户端下载后哈希校验，不一致即报错，绝不静默通过。
final class DownloadService {
    static let shared = DownloadService()

    private let network: NetworkService
    private let chunkSize: Int64 = 4 * 1024 * 1024 // 4MB 区间

    init(network: NetworkService = .shared) {
        self.network = network
    }

    struct DownloadProgress {
        let resourceID: String
        let offset: Int64
        let total: Int64
        var fraction: Double { total > 0 ? Double(offset) / Double(total) : 0 }
    }

    enum DownloadError: LocalizedError {
        case invalidRange
        case checksumMismatch(expected: String, actual: String)
        case unsupportedResponse
        case tooLarge(Int64)

        var errorDescription: String? {
            switch self {
            case .invalidRange: return "下载区间无效"
            case .checksumMismatch(let e, let a): return "下载校验失败：期望 \(e.prefix(12))…，实际 \(a.prefix(12))…"
            case .unsupportedResponse: return "下载响应格式不支持"
            case .tooLarge(let bytes): return "文件过大（\(bytes) 字节），请确认存储空间"
            }
        }
    }

    /// 单资源下载到沙盒文件，支持断点续传（本地已存在字节数即 offset）。
    /// - Parameter token: 显式凭证（仅备机模式为家中电脑）；nil 用主云端 Keychain 凭证。
    func download(
        baseURL: String,
        resourceID: String,
        expectedSHA: String,
        expectedSize: Int64,
        to fileURL: URL,
        token: String? = nil,
        onProgress: @escaping (DownloadProgress) -> Void,
        shouldPause: @escaping () -> Bool
    ) async throws {
        var offset: Int64 = 0
        if FileManager.default.fileExists(atPath: fileURL.path) {
            offset = (try PhotoExporter.hashFile(fileURL)).size
        }

        var handle: FileHandle
        if offset > 0 {
            handle = try FileHandle(forWritingTo: fileURL)
            try handle.seekToEnd()
        } else {
            FileManager.default.createFile(atPath: fileURL.path, contents: nil)
            handle = try FileHandle(forWritingTo: fileURL)
        }
        defer { try? handle.close() }

        while offset < expectedSize {
            if shouldPause() { throw CancellationError() }
            let end = min(offset + chunkSize - 1, expectedSize - 1)
            let range = "bytes=\(offset)-\(end)"

            let (data, response) = try await network.tusRequest(
                absoluteURL: URL(string: baseURL + "/api/v1/resources/\(resourceID)/content")!,
                method: "GET",
                headers: ["Range": range],
                body: nil,
                token: token
            )
            guard response.statusCode == 206 else {
                throw DownloadError.invalidRange
            }
            guard !data.isEmpty else { break }
            try handle.write(contentsOf: data)
            offset += Int64(data.count)
            onProgress(DownloadProgress(resourceID: resourceID, offset: offset, total: expectedSize))
        }

        let hash = try PhotoExporter.hashFile(fileURL)
        guard hash.sha == expectedSHA else {
            throw DownloadError.checksumMismatch(expected: expectedSHA, actual: hash.sha)
        }
    }
}
