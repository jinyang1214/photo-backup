import Foundation
import Photos
import UIKit

/// 清理功能的数据层：只识别"已完整备份"的本机原片，绝不建议删除未备份/部分备份的照片。
/// 安全红线：候选集合 = 本机相册 ∩ 云端 status=ready 的资产（按 localIdentifier 匹配）；
/// 删除动作统一走 AppState.deleteLocalPhotos（系统相册删除，云端备份保留）。
enum CleanupService {

    /// 一条可清理候选。只由 PHAsset 元数据构造，不含图像字节。
    struct Candidate: Identifiable, Hashable, Sendable {
        let id: String              // localIdentifier
        let creationDate: Date?
        let isLive: Bool
        let isVideo: Bool
        let isScreenshot: Bool
        let byteSize: Int64         // 估算大小（本机原片字节），用于"可释放空间"
    }

    /// 清理设备页的四个分组（对应案例图2）。
    enum Group: String, CaseIterable, Identifiable {
        case photo, screenshot, live, video

        var id: String { rawValue }

        var title: String {
            switch self {
            case .photo: return "已备份的设备照片"
            case .screenshot: return "已备份的设备截图"
            case .live: return "已备份的设备 LivePhoto"
            case .video: return "已备份的设备视频"
            }
        }

        var symbol: String {
            switch self {
            case .photo: return "photo"
            case .screenshot: return "camera.viewfinder"
            case .live: return "livephoto"
            case .video: return "video"
            }
        }

        func contains(_ c: Candidate) -> Bool {
            switch self {
            case .photo: return !c.isVideo && !c.isLive && !c.isScreenshot
            case .screenshot: return c.isScreenshot
            case .live: return c.isLive
            case .video: return c.isVideo
            }
        }
    }

    /// 云端已 ready 的 localIdentifier 集合（去重）。只有命中这里的本机照片才允许清理。
    static func readyLocalIdentifiers(assets: [Asset]) -> Set<String> {
        Set(assets.compactMap { $0.status == .ready ? $0.localIdentifier : nil })
    }

    /// 构造可清理候选：本机相册 ∩ 云端 ready；并估算每条字节大小。
    /// - Parameters:
    ///   - allAssets: 本机全量 PHAsset（photos.fetchAllAssets()）
    ///   - readyIDs: 云端已完整备份的 localIdentifier 集合
    ///   - keepRecentDays: >0 时排除最近 N 天内的照片（保留最近内容）
    static func candidates(
        allAssets: [PHAsset],
        readyIDs: Set<String>,
        keepRecentDays: Int = 0
    ) -> [Candidate] {
        let cutoff: Date? = keepRecentDays > 0
            ? Calendar.current.date(byAdding: .day, value: -keepRecentDays, to: Date())
            : nil
        var result: [Candidate] = []
        result.reserveCapacity(readyIDs.count)
        for asset in allAssets {
            guard readyIDs.contains(asset.localIdentifier) else { continue }
            if let cutoff, let created = asset.creationDate, created > cutoff { continue }
            result.append(Candidate(
                id: asset.localIdentifier,
                creationDate: asset.creationDate,
                isLive: asset.mediaSubtypes.contains(.photoLive),
                isVideo: asset.mediaType == .video,
                isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot),
                byteSize: estimateByteSize(asset)
            ))
        }
        return result
    }

    /// 估算单条 PHAsset 的本机字节大小（原始资源之和，包含实况配对视频）。
    /// PHAssetResource.fileSize 是稳定可用的 KVC；取不到时返回 0，仅影响"可释放空间"展示，不影响安全判定。
    static func estimateByteSize(_ asset: PHAsset) -> Int64 {
        let resources = PHAssetResource.assetResources(for: asset)
        var total: Int64 = 0
        for resource in resources {
            if let number = resource.value(forKey: "fileSize") as? NSNumber {
                total += number.int64Value
            }
        }
        return total
    }

    static func totalBytes(_ list: [Candidate]) -> Int64 {
        list.reduce(0) { $0 + $1.byteSize }
    }

    /// 相似图分组：组内至少 2 张，按感知哈希聚类。
    struct SimilarGroup: Identifiable, Sendable {
        let id: String
        let candidates: [Candidate]
        /// 组内每张的感知哈希，供 UI 展示相似度。
        let hashes: [UInt64]
    }

    /// 计算一张缩略图的差值哈希（dHash，64 位）。
    /// 缩到 9×8 灰度，逐行比较相邻像素明暗，得到 64 bit 指纹；对亮度/尺寸变化不敏感。
    static func dHash(_ image: UIImage) -> UInt64? {
        let w = 9, h = 8
        guard let cg = image.cgImage else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = context.data else { return nil }
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var hash: UInt64 = 0
        for y in 0..<h {
            for x in 0..<(w - 1) {
                let left = pixels[y * w + x]
                let right = pixels[y * w + x + 1]
                hash <<= 1
                if left < right { hash |= 1 }
            }
        }
        return hash
    }

    /// 两个 64 位哈希的汉明距离。
    static func hamming(_ a: UInt64, _ b: UInt64) -> Int {
        (a ^ b).nonzeroBitCount
    }

    /// 相似度百分比：距离越小越相似（0 距离 = 100%）。
    static func similarity(_ a: UInt64, _ b: UInt64) -> Int {
        let dist = hamming(a, b)
        let percent = ((Double(dist) / 64.0) * 100.0).rounded()
        return max(0, 100 - Int(percent))
    }

    /// 按感知哈希把候选聚类为相似组。
    /// 阈值 distance <= 4 视为相似（64 位中最多 4 位不同，较严格，减少误判）。
    /// 采用"代表元"贪心聚类：O(n·k)，k 为组数，几千张照片可在后台快速完成。
    static func cluster(
        candidates: [Candidate],
        hashes: [UInt64],
        threshold: Int = 4
    ) -> [SimilarGroup] {
        precondition(candidates.count == hashes.count)
        var buckets: [(representative: UInt64, items: [(Candidate, UInt64)])] = []
        for (candidate, hash) in zip(candidates, hashes) {
            if let index = buckets.firstIndex(where: { hamming($0.representative, hash) <= threshold }) {
                buckets[index].items.append((candidate, hash))
            } else {
                buckets.append((hash, [(candidate, hash)]))
            }
        }
        return buckets
            .filter { $0.items.count >= 2 }
            .map { bucket in
                SimilarGroup(
                    id: bucket.items[0].0.id,
                    candidates: bucket.items.map(\.0),
                    hashes: bucket.items.map(\.1)
                )
            }
            .sorted { $0.candidates.count > $1.candidates.count }
    }
}

// MARK: - 相似图后台扫描

extension CleanupService {
    /// 后台扫描相似图：分批并发加载小缩略图 → 计算 dHash → 聚类。
    /// 缩略图仅用于生成指纹，不参与任何上传/还原链路。
    /// - progress: 主线程回调 (已完成张数, 总张数)。
    static func scanSimilarGroups(
        candidates: [Candidate],
        progress: @escaping @MainActor (Int, Int) -> Void
    ) async -> [SimilarGroup] {
        guard !candidates.isEmpty else { return [] }
        let batchSize = 12
        var hashes: [UInt64?] = Array(repeating: nil, count: candidates.count)
        var cursor = 0
        while cursor < candidates.count {
            let end = min(cursor + batchSize, candidates.count)
            await withTaskGroup(of: (Int, UInt64?).self) { group in
                for i in cursor..<end {
                    group.addTask {
                        let image = await ThumbnailLoader.load(
                            localIdentifier: candidates[i].id,
                            target: CGSize(width: 96, height: 96),
                            contentMode: .aspectFill
                        )
                        guard let image else { return (i, nil) }
                        return (i, CleanupService.dHash(image))
                    }
                }
                for await (index, hash) in group {
                    hashes[index] = hash
                }
            }
            cursor = end
            await progress(end, candidates.count)
        }
        let valid = zip(candidates, hashes).compactMap { candidate, hash -> (Candidate, UInt64)? in
            guard let hash else { return nil }
            return (candidate, hash)
        }
        return cluster(candidates: valid.map(\.0), hashes: valid.map(\.1))
    }
}
