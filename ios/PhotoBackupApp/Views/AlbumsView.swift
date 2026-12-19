import SwiftUI

/// P3 相簿 / 智能相册：分类 chips + 九宫格封面列表。
struct AlbumsView: View {
    @ObservedObject var app: AppState
    @StateObject private var vm = AlbumsViewModel()
    @ScaledMetric(relativeTo: .body) private var thumb: CGFloat = 44

    private var categories: [AlbumCategory] {
        vm.categories(from: app.assets, videoIDs: app.videoLocalIdentifiers)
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
                        ForEach(categories) { album in
                            albumRow(album)
                        }
                    }
                }
                .padding(16)
            }
            .background(DSColor.background)
            .navigationTitle("相簿")
            .navigationBarTitleDisplayMode(.large)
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
        Button {
            // 分类筛选：由 filterChips 驱动；相簿行点击切换到对应筛选。
            if let filter = AlbumsViewModel.Filter(rawValue: album.id) { vm.filter = filter }
        } label: {
            HStack(spacing: 12) {
                coverGrid(album.coverIDs)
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
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(album.title)，\(album.count) 张")
    }

    private func coverGrid(_ ids: [String]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(thumb), spacing: 2), count: 3), spacing: 2) {
            ForEach(ids.prefix(9), id: \.self) { _ in
                DSColor.placeholder
                    .frame(width: thumb, height: thumb)
                    .clipShape(RoundedRectangle(cornerRadius: 2))
            }
        }
    }
}
