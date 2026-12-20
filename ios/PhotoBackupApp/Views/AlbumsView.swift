import SwiftUI
import UIKit

/// P3 相簿 / 智能相册：分类 chips + 九宫格封面列表 → 相簿详情网格 → P4 详情。
struct AlbumsView: View {
    @ObservedObject var app: AppState
    @StateObject private var vm = AlbumsViewModel()
    @ScaledMetric(relativeTo: .body) private var thumb: CGFloat = 44

    @MainActor
    private var categories: [AlbumCategory] {
        vm.categories(from: app.assets, videoIDs: app.videoLocalIdentifiers)
    }

    /// chips 与相簿一一对应：全部显示 4 个相簿，其余只显示对应的那一个。
    @MainActor
    private var visibleCategories: [AlbumCategory] {
        guard vm.filter != .all else { return categories }
        return categories.filter { $0.id == vm.filter.rawValue }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    filterChips
                    if app.assets.isEmpty {
                        StatePlaceholder(
                            symbol: "rectangle.stack",
                            title: "还没有相簿",
                            message: "导入照片后，相簿会按实况、时间自动生成。"
                        )
                    } else {
                        ForEach(visibleCategories) { album in
                            NavigationLink(value: album) {
                                albumRow(album)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(album.title)，\(album.count) 张")
                            .accessibilityHint("打开相簿")
                        }
                    }
                }
                .padding(16)
            }
            .background(DSColor.background)
            .navigationTitle("相簿")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: AlbumCategory.self) { album in
                AlbumDetailView(app: app, album: album)
            }
        }
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AlbumsViewModel.Filter.allCases, id: \.self) { filter in
                    Button {
                        vm.filter = filter
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: filter.symbol).font(.system(size: 16))
                            Text(filter.title).font(.callout)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(vm.filter == filter ? DSColor.accent.opacity(0.15) : DSColor.surface,
                                    in: Capsule())
                        .foregroundStyle(vm.filter == filter ? DSColor.accent : DSColor.fg)
                    }
                    .accessibilityAddTraits(vm.filter == filter ? .isSelected : [])
                }
            }
        }
    }

    private func albumRow(_ album: AlbumCategory) -> some View {
        HStack(spacing: 12) {
            coverGrid(album.coverIdentifiers)
            VStack(alignment: .leading, spacing: 4) {
                Text(album.title).font(.headline).foregroundStyle(DSColor.fg)
                Text(album.count > 9999 ? "1.2万+" : "\(album.count) 张")
                    .font(.caption).foregroundStyle(DSColor.meta)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(DSColor.fg2)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    /// 九宫格封面：最多 9 张真实缩略图，由本机 PHAsset 取（仅显示用途）。
    private func coverGrid(_ identifiers: [String]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(thumb), spacing: 2), count: 3), spacing: 2) {
            ForEach(identifiers.prefix(9), id: \.self) { identifier in
                AlbumCoverTile(localIdentifier: identifier, size: thumb)
            }
        }
    }
}

/// 相簿封面小格：与 PhotoTile 同一缩略图加载器（只显示，不参与上传/还原）。
/// 首页「按相册」也复用此格。
struct AlbumCoverTile: View {
    let localIdentifier: String
    let size: CGFloat
    @State private var thumbnail: UIImage?

    var body: some View {
        Group {
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            } else {
                DSColor.placeholder
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .task(id: localIdentifier) { await load() }
    }

    @MainActor
    private func load() async {
        guard thumbnail == nil else { return }
        thumbnail = await ThumbnailLoader.load(
            localIdentifier: localIdentifier,
            target: CGSize(width: 120, height: 120)
        )
    }
}

/// 相簿详情：该分类下全部照片的网格（固定 3 列、1:1 方格），点按进入 P4 详情（ContentView 的 fullScreenCover）。
struct AlbumDetailView: View {
    @ObservedObject var app: AppState
    let album: AlbumCategory

    /// 与相簿封面同一口径：实况 / 视频 / 最近添加各自筛选，未知 id 回退全部。
    @MainActor
    private var items: [Asset] {
        switch album.id {
        case "live": return app.assets.filter(\.isLive)
        case "video": return app.assets.filter { app.isVideo($0) }
        case "recent": return Array(app.assets.prefix(30))
        default: return app.assets
        }
    }

    var body: some View {
        GeometryReader { geo in
            let side = PhotoGridSpec.side(for: geo.size.width)
            ScrollView {
                if items.isEmpty {
                    StatePlaceholder(
                        symbol: album.symbol,
                        title: "这里还没有照片",
                        message: "备份完成后，\(album.title)会出现在这里。"
                    )
                    .padding(.top, 48)
                } else {
                    LazyVGrid(columns: PhotoGridSpec.columns(side: side), spacing: PhotoGridSpec.spacing) {
                        ForEach(items) { asset in
                            PhotoTile(
                                asset: asset,
                                state: app.state(for: asset),
                                isVideo: app.isVideo(asset),
                                side: side
                            ) {
                                let viewerItems = items.map {
                                    PhotoViewerItem(asset: $0, isVideo: app.isVideo($0))
                                }
                                NotificationCenter.default.post(
                                    name: .openAssetDetail,
                                    object: AssetDetailTarget(items: viewerItems, assetID: asset.id)
                                )
                            }
                        }
                    }
                    .padding(PhotoGridSpec.padding)
                }
            }
        }
        .background(DSColor.background)
        .navigationTitle(album.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
