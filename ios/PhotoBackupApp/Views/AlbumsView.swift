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

    /// 九宫格封面：最多 9 张真实缩略图；本机原片已删时回退云端缩略图（仅显示用途）。
    private func coverGrid(_ identifiers: [String]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(thumb), spacing: 2), count: 3), spacing: 2) {
            ForEach(identifiers.prefix(9), id: \.self) { identifier in
                AlbumCoverTile(
                    localIdentifier: identifier,
                    size: thumb,
                    remoteThumbnail: remoteCover(for: identifier)
                )
            }
        }
    }

    /// 用 localIdentifier 在当前云空间资产里找到 assetID，提供云端缩略图兜底。
    private func remoteCover(for identifier: String) -> (@MainActor () async -> UIImage?)? {
        guard let assetID = app.assets.first(where: { $0.localIdentifier == identifier })?.id else {
            return nil
        }
        return {
            await CloudThumbnailLoader.shared.thumbnail(
                assetID: assetID, baseURL: app.baseURL, token: app.activeToken
            )
        }
    }
}

/// 相簿封面小格：与 PhotoTile 同一缩略图加载器（只显示，不参与上传/还原）。
/// 首页「按相册」也复用此格。
struct AlbumCoverTile: View {
    let localIdentifier: String
    let size: CGFloat
    /// 本机原片已删/取不到时的云端缩略图兜底。
    var remoteThumbnail: (@MainActor () async -> UIImage?)? = nil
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
        let px = max(160, ceil(size * UIScreen.main.scale))
        if let image = await ThumbnailLoader.load(
            localIdentifier: localIdentifier,
            target: CGSize(width: px, height: px)
        ) {
            thumbnail = image
            return
        }
        if let remoteThumbnail, let image = await remoteThumbnail() {
            thumbnail = image
        }
    }
}

/// 相簿详情：该分类下全部照片的网格（固定 3 列、1:1 方格），点按进入 P4 详情（ContentView 的 fullScreenCover）。
struct AlbumDetailView: View {
    @ObservedObject var app: AppState
    let album: AlbumCategory

    /// 与相簿封面同一口径：实况 / 视频 / 最近添加各自筛选，未知 id 回退全部。
    /// 家庭共享库：先按上传者筛选（album.ownerDeviceID）再分类。
    @MainActor
    private var items: [Asset] {
        let base: [Asset]
        if let owner = album.ownerDeviceID {
            base = app.assets.filter { $0.deviceId == owner }
        } else {
            base = app.assets
        }
        switch album.id {
        case "live": return base.filter(\.isLive)
        case "video": return base.filter { app.isVideo($0) }
        case "recent": return Array(base.prefix(30))
        default: return base
        }
    }

    var body: some View {
        CloudAssetGrid(
            app: app,
            assets: items,
            emptySymbol: album.symbol,
            emptyTitle: "这里还没有照片",
            emptyMessage: "备份完成后，\(album.title)会出现在这里。"
        )
        .navigationTitle(album.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
