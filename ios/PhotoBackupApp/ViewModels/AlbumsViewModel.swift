import Foundation

struct AlbumCategory: Identifiable, Hashable {
    let id: String
    let title: String
    let symbol: String
    let count: Int
    /// 封面用本机 PHAsset 的 localIdentifier（取真实缩略图）；服务端 id 不参与封面渲染。
    let coverIdentifiers: [String]
    /// 家庭共享库上传者筛选（nil=全部）：云空间按人筛选时，详情页沿用同一设备过滤。
    var ownerDeviceID: String? = nil
}

@MainActor
final class AlbumsViewModel: ObservableObject {
    enum Filter: String, CaseIterable {
        case all, live, video, recent

        var title: String {
            switch self {
            case .all: return "全部"
            case .live: return "实况"
            case .video: return "视频"
            case .recent: return "最近添加"
            }
        }

        var symbol: String {
            switch self {
            case .all: return "rectangle.stack"
            case .live: return "livephoto"
            case .video: return "video"
            case .recent: return "clock"
            }
        }
    }

    @Published var filter: Filter = .all

    /// 视频身份由本机 PHAsset 元数据判定（ADR-012），不依赖服务端新增字段。
    /// 默认空集合保证既有调用点行为不变。
    func categories(from assets: [Asset], videoIDs: Set<String> = []) -> [AlbumCategory] {
        let live = assets.filter(\.isLive)
        let videos = assets.filter { videoAsset($0, in: videoIDs) }
        let recent = Array(assets.prefix(30))
        let covers: ([Asset]) -> [String] = { list in
            Array(list.compactMap(\.localIdentifier).prefix(9))
        }
        return [
            AlbumCategory(id: "all", title: "全部照片", symbol: "rectangle.stack",
                          count: assets.count, coverIdentifiers: covers(assets)),
            AlbumCategory(id: "live", title: "实况照片", symbol: "livephoto",
                          count: live.count, coverIdentifiers: covers(live)),
            AlbumCategory(id: "video", title: "视频", symbol: "video",
                          count: videos.count, coverIdentifiers: covers(videos)),
            AlbumCategory(id: "recent", title: "最近添加", symbol: "clock",
                          count: recent.count, coverIdentifiers: covers(recent))
        ]
    }

    func filtered(_ assets: [Asset], videoIDs: Set<String> = []) -> [Asset] {
        switch filter {
        case .all: return assets
        case .live: return assets.filter(\.isLive)
        case .video: return assets.filter { videoAsset($0, in: videoIDs) }
        case .recent: return Array(assets.prefix(30))
        }
    }

    /// 与 AppState.isVideo 同一口径：localIdentifier 命中本机视频集合即为视频资产。
    private func videoAsset(_ asset: Asset, in videoIDs: Set<String>) -> Bool {
        guard let id = asset.localIdentifier else { return false }
        return videoIDs.contains(id)
    }
}
