import Foundation

struct AlbumCategory: Identifiable, Hashable {
    let id: String
    let title: String
    let symbol: String
    let count: Int
    let coverIDs: [String]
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
        return [
            AlbumCategory(id: "all", title: "全部照片", symbol: "rectangle.stack",
                          count: assets.count, coverIDs: Array(assets.prefix(9).map(\.id))),
            AlbumCategory(id: "live", title: "实况照片", symbol: "livephoto",
                          count: live.count, coverIDs: Array(live.prefix(9).map(\.id))),
            AlbumCategory(id: "video", title: "视频", symbol: "video",
                          count: videos.count, coverIDs: Array(videos.prefix(9).map(\.id))),
            AlbumCategory(id: "recent", title: "最近添加", symbol: "clock",
                          count: recent.count, coverIDs: Array(recent.prefix(9).map(\.id)))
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
