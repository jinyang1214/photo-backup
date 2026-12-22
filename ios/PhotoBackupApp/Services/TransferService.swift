import Foundation
import CryptoKit
import CoreLocation

/// tus 2.0 上传编排：登记 → HEAD 查 offset → PATCH 分片 → complete 触发校验。
/// 备份由用户手动触发、前台运行、可暂停续跑（AC-14），不声明后台全量上传。
final class TransferService {
    static let shared = TransferService()

    private let network: NetworkService
    /// 分片大小按链路自适应（只调传输参数，不改 tus 协议/校验/暂停/续传逻辑）：
    /// - 局域网直连（RFC1918 / .local）：512KB。LAN 带宽充足，固定 32KB 会让每秒上百次 HTTP 往返成为瓶颈。
    /// - Tailscale 中继：32KB。中继吞吐仅 10–20KB/s 且数秒就断，小分片断线只丢 32KB，可凭 offset 续传。
    private static let lanChunkSize: Int64 = 512 * 1024
    private static let relayChunkSize: Int64 = 32 * 1024

    /// 纯函数判断 LAN 地址（不复用 AuthService.isLANAddress——那是 @MainActor 隔离的静态方法，
    /// 无法在同步非隔离上下文调用）。规则与 AuthService 一致：RFC1918 私有段 / .local 主机名。
    private static func isLANAddress(_ raw: String) -> Bool {
        guard let host = URL(string: raw)?.host?.lowercased() else { return false }
        if host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        if parts[0] == 10 { return true }
        if parts[0] == 192 && parts[1] == 168 { return true }
        if parts[0] == 172 && (16...31).contains(parts[1]) { return true }
        return false
    }

    private func chunkSize(for baseURL: String) -> Int64 {
        Self.isLANAddress(baseURL) ? Self.lanChunkSize : Self.relayChunkSize
    }

    init(network: NetworkService = .shared) {
        self.network = network
    }

    struct UploadProgress {
        let resourceIndex: Int
        let resourceCount: Int
        let offset: Int64
        let total: Int64
        /// 本次回调新写入服务端的字节数；去重跳过/对齐偏移时为 0（用于计算真实上传速度）。
        let deltaBytes: Int64
        var fraction: Double { total > 0 ? Double(offset) / Double(total) : 0 }
    }

    enum TransferError: LocalizedError {
        case missingUploadURL
        case offsetMismatch
        case sessionExpired
        case checksumUnavailable
        case uploadFailed(Int)
        case backupNotConfigured

        var errorDescription: String? {
            switch self {
            case .missingUploadURL: return "服务端未返回 tus 上传地址"
            case .offsetMismatch: return "上传偏移量冲突"
            case .sessionExpired: return "上传会话已过期，请重新登记资源"
            case .checksumUnavailable: return "无法计算文件校验和"
            case .uploadFailed(let code): return "上传失败（HTTP \(code)）"
            case .backupNotConfigured: return "备机（家中电脑）凭证不可用，请到设置重新添加备机"
            }
        }
    }

    /// 上传一个资产的必需资源（原样字节，来自 PhotoExporter）。
    /// - Parameter token: 显式凭证（备用云端 token）；nil 用主云端 Keychain token。
    /// - Parameter onlyTypes: 资源级差集：只上传这些类型（plan 给出的 missingTypes）；
    ///   nil/空 = 导出结果里的全部资源。
    /// - Parameter fingerprint: 本地指纹，随登记写入服务端供后续对账检测内容变化。
    /// - Returns: 上传完成后服务端返回的最新资产汇总态。
    func upload(
        baseURL: String,
        assetId: String,
        exported: PhotoExporter.ExportResult,
        token: String? = nil,
        onlyTypes: Set<String>? = nil,
        fingerprint: String = "",
        onProgress: @escaping (UploadProgress) -> Void,
        shouldPause: @escaping () -> Bool
    ) async throws -> Asset {
        // 元数据只读提取：EXIF 失败降级 nil（F3 尽力而为）；
        // 但配对标识错配必须抛错，在登记前拦截，避免服务端 409 打断批量或还原出断裂实况。
        let metadata = try await MetadataReader.read(from: exported)
        let creationDate = Self.isoString(exported.creationDate)
        let location = Self.locationJSON(exported.location)

        // 计划说只缺某几类资源时，只处理这几类；类型为空/不匹配时退回导出结果全集。
        let resources: [PhotoExporter.ExportedResource] = { () -> [PhotoExporter.ExportedResource] in
            guard let onlyTypes, !onlyTypes.isEmpty else { return exported.resources }
            let filtered = exported.resources.filter { onlyTypes.contains($0.type.rawValue) }
            return filtered.isEmpty ? exported.resources : filtered
        }()
        let total = resources.count
        let activeChunkSize = chunkSize(for: baseURL)
        for (index, resource) in resources.enumerated() {
            // 暂停时等待继续（不要抛 CancellationError，否则会中断整轮备份）。
            try await waitWhilePaused(shouldPause)

            // isLive 必须显式传值：静态照片 false 才能从 partial 转 ready；
            // Live Photo true 时缺 pairedVideo 则服务端保守停在 partial（零丢失红线）。
            let register = RegisterRequest(
                type: resource.type,
                size: resource.size,
                sha256: resource.sha256,
                localIdentifier: exported.localIdentifier,
                isLive: exported.isLive,
                creationDate: creationDate,
                location: location,
                exifJson: metadata.exifJson,
                contentIdentifier: metadata.contentIdentifier,
                fingerprint: fingerprint.isEmpty ? nil : fingerprint
            )
            let result: RegisterResult = try await network.request(
                baseURL: baseURL,
                path: "/assets/\(assetId)/resources",
                method: "POST",
                body: register,
                token: token
            )

            // 只有服务端资源已 ready 才可跳过；pending/uploading 的幂等命中必须继续续传并 complete，
            // 否则中断的上传永远卡在 9/11（服务端幂等返回 dedup=true + 现有会话地址）。
            if result.dedup && result.resource.status == .ready {
                onProgress(UploadProgress(
                    resourceIndex: index + 1, resourceCount: total,
                    offset: resource.size, total: resource.size, deltaBytes: 0
                ))
                continue
            }
            guard let uploadPath = result.uploadUrl else { throw TransferError.missingUploadURL }
            let uploadURL = URL(string: uploadPath, relativeTo: URL(string: baseURL))?.absoluteURL
                ?? URL(string: baseURL + uploadPath)!
            // 导出时已流式计算过 SHA-256（resource.sha256），这里直接复用，不再整文件重读一遍。
            guard !resource.sha256.isEmpty else { throw TransferError.checksumUnavailable }

            try await uploadChunks(
                uploadURL: uploadURL,
                fileURL: resource.fileURL,
                size: resource.size,
                chunkSize: activeChunkSize,
                resourceIndex: index,
                resourceCount: total,
                token: token,
                onProgress: onProgress,
                shouldPause: shouldPause
            )

            let complete = CompleteRequest(uploadedSize: resource.size, checksum: resource.sha256)
            let updated: Asset = try await network.request(
                baseURL: baseURL,
                path: "/resources/\(result.resource.id)/complete",
                method: "PATCH",
                body: complete,
                token: token
            )
            _ = updated // 循环结束返回最后一次汇总态，调用方刷新列表即可
        }

        let final: Asset = try await network.request(
            baseURL: baseURL, path: "/assets/\(assetId)", method: "GET", token: token
        )
        return final
    }

    private func uploadChunks(
        uploadURL: URL,
        fileURL: URL,
        size: Int64,
        chunkSize: Int64,
        resourceIndex: Int,
        resourceCount: Int,
        token: String? = nil,
        onProgress: @escaping (UploadProgress) -> Void,
        shouldPause: @escaping () -> Bool
    ) async throws {
        var offset = try await queryOffset(uploadURL, token: token)
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            throw TransferError.checksumUnavailable
        }
        defer { try? handle.close() }

        // 连续失败计数：链路断开时快速重试；只有连续多次无进展才对外报错，避免无限转圈。
        var consecutiveFailures = 0
        while offset < size {
            // 暂停时原地等待；只有任务真正被取消（关闭/重启备份）才抛 CancellationError。
            try await waitWhilePaused(shouldPause)
            try handle.seek(toOffset: UInt64(offset))
            let length = Int(min(chunkSize, size - offset))
            guard let chunk = try handle.read(upToCount: length), !chunk.isEmpty else {
                throw TransferError.checksumUnavailable
            }
            var transferred: Int64 = 0

            do {
                let (_, response) = try await network.tusRequest(
                    absoluteURL: uploadURL,
                    method: "PATCH",
                    headers: [
                        "Upload-Offset": String(offset),
                        "Content-Type": "application/offset+octet-stream",
                        "Tus-Resumable": "2.0.0"
                    ],
                    body: chunk,
                    token: token
                )
                switch response.statusCode {
                case 204:
                    guard let newOffset = Int64(response.value(forHTTPHeaderField: "Upload-Offset") ?? "") else {
                        throw TransferError.offsetMismatch
                    }
                    transferred = max(0, newOffset - offset)
                    offset = newOffset
                    consecutiveFailures = 0
                case 409:
                    // 409：重新 HEAD 对齐后重试，不覆盖已传字节。持续 409 说明状态异常，避免空转。
                    consecutiveFailures += 1
                    if consecutiveFailures > 8 { throw TransferError.offsetMismatch }
                    offset = try await queryOffset(uploadURL, token: token)
                case 404:
                    throw TransferError.sessionExpired
                default:
                    throw APIError.server("HTTP \(response.statusCode)")
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                let api = error as? APIError
                let retryable = api?.isRetryable ?? false
                guard retryable else { throw error }
                consecutiveFailures += 1
                guard consecutiveFailures <= 8 else { throw error }
                // 短退避后以 HEAD 权威 offset 重新对齐：服务端没推进就重传同一分片，推进了就继续下一片。
                // HEAD 本身也可能被断线打断，失败时保留旧 offset 交给下一轮（PATCH 会得到 409 再对齐）。
                let backoff = UInt64(min(consecutiveFailures, 3)) * 600_000_000
                try? await Task.sleep(nanoseconds: backoff)
                if let aligned = try? await queryOffset(uploadURL, token: token) { offset = aligned }
            }

            onProgress(UploadProgress(
                resourceIndex: resourceIndex, resourceCount: resourceCount,
                offset: offset, total: size, deltaBytes: transferred
            ))
        }
    }

    /// 用户暂停备份时挂起等待（每 200ms 检查一次），恢复后原地继续；任务取消才真正退出。
    private func waitWhilePaused(_ shouldPause: @escaping () -> Bool) async throws {
        while shouldPause() {
            if Task.isCancelled { throw CancellationError() }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        if Task.isCancelled { throw CancellationError() }
    }

    private func queryOffset(_ url: URL, token: String? = nil) async throws -> Int64 {
        let (_, response) = try await network.tusRequest(
            absoluteURL: url, method: "HEAD", headers: ["Tus-Resumable": "2.0.0"], body: nil, token: token
        )
        guard response.statusCode == 200,
              let offset = Int64(response.value(forHTTPHeaderField: "Upload-Offset") ?? "") else {
            throw TransferError.sessionExpired
        }
        return offset
    }

    // MARK: - 元数据序列化

    /// 固定 9 位小数 UTC ISO8601，与后端 utils.FormatISO 的
    /// "2006-01-02T15:04:05.000000000Z" 逐字一致（字典序 == 时间序）。
    private static func isoString(_ date: Date?) -> String? {
        guard let date else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSSSSSSS'Z'"
        return formatter.string(from: date)
    }

    /// location 与 DetailViewModel.decodeLocation 的 {"lat":..,"lng":..} 格式双向对齐。
    private static func locationJSON(_ location: CLLocation?) -> String? {
        guard let location else { return nil }
        let payload: [String: Double] = [
            "lat": location.coordinate.latitude,
            "lng": location.coordinate.longitude
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let string = String(data: data, encoding: .utf8) else { return nil }
        return string
    }

    /// assetId：由 PHAsset.localIdentifier 派生的确定性 UUID（幂等键，跨启动稳定）。
    static func deterministicAssetID(for localIdentifier: String) -> String {
        let digest = SHA256.hash(data: Data(localIdentifier.utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50 // version 5
        bytes[8] = (bytes[8] & 0x3F) | 0x80 // variant RFC4122
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        return "\(hex.prefix(8))-\(hex.dropFirst(8).prefix(4))-\(hex.dropFirst(12).prefix(4))-\(hex.dropFirst(16).prefix(4))-\(hex.dropFirst(20))"
    }
}

// MARK: - 备份计划（服务端权威对账）

/// POST /api/v1/backup/plan 的单条本地元数据（只发指纹/类型，不导出原图）。
struct BackupPlanItem: Encodable {
    let assetId: String
    /// 本地指纹（修改时间/尺寸/时长/资源类型摘要）。字段名用服务端短名 `fp` 省流量。
    let fp: String
    let live: Bool
    let types: [String]
}

struct BackupPlanRequest: Encodable { let items: [BackupPlanItem] }
struct BackupPlanUpload: Decodable {
    let assetId: String
    let missingTypes: [String]
}
struct BackupPlanResponse: Decodable {
    let checked: Int
    let skipped: Int
    let uploads: [BackupPlanUpload]
}

/// 备份计划客户端：分批向服务端问「哪些要传、缺哪些资源类型」。
/// 服务端以自身资产/资源/blob 为准：已就绪的整张跳过（客户端零导出零哈希）；
/// 指纹变化的判为重传；对账不合约定/失败时抛错，让上层回退全量流程。
enum BackupPlanService {
    /// 单批最多 400 条：每条约百字节，单请求 ≤ 50KB，慢链路也不至于超时。
    static let batchSize = 400

    enum PlanError: Error { case incompleteResponse }

    /// 返回 assetId → 缺失必需资源类型（空数组=全部类型都要）。未出现在结果中的资产 = 已完整备份。
    static func plan(
        baseURL: String,
        token: String?,
        items: [BackupPlanItem],
        network: NetworkService = .shared
    ) async throws -> [String: [String]] {
        guard !items.isEmpty else { return [:] }
        var need: [String: [String]] = [:]
        var index = 0
        while index < items.count {
            let end = min(index + batchSize, items.count)
            let batch = Array(items[index..<end])
            let resp: BackupPlanResponse = try await network.request(
                baseURL: baseURL,
                path: "/backup/plan",
                method: "POST",
                body: BackupPlanRequest(items: batch),
                token: token
            )
            // 响应完整性：checked==批次条数 且 skipped+uploads==checked，否则视为不可信 → 回退全量。
            guard resp.checked == batch.count,
                  resp.skipped + resp.uploads.count == resp.checked else {
                throw PlanError.incompleteResponse
            }
            for upload in resp.uploads {
                need[upload.assetId] = upload.missingTypes
            }
            index = end
        }
        return need
    }
}
