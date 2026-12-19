import SwiftUI

/// P1 照片时间线：日期分组网格 + 常驻状态条 + 七态角标 + Live 徽章。
struct TimelineView: View {
    @ObservedObject var app: AppState
    @ScaledMetric(relativeTo: .body) private var minTile: CGFloat = 96

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: minTile), spacing: 8)]
    }

    private var grouped: [(date: Date, assets: [Asset])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: app.assets) { asset in
            calendar.startOfDay(for: asset.creationDate ?? .distantPast)
        }
        return groups.sorted { $0.key > $1.key }.map { (date: $0.key, assets: $0.value) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if app.photos.needsFullAccess {
                        LimitedAccessBanner { app.photos.openSystemSettings() }
                    }
                    BackupStatusBar(stats: app.stats, errorMessage: app.errorMessage) {
                        NotificationCenter.default.post(name: .openBackupQueue, object: nil)
                    }
                    content
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
            }
            .background(DSColor.background)
            .navigationTitle("照片")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        app.startBackup()
                    } label: {
                        Image(systemName: "cloud.upload")
                            .font(.system(size: 20))
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("一键备份所有照片")
                }
            }
            .refreshable { await app.loadAssets(reset: true) }
            .task { await app.bootstrap() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if app.isLoading && app.assets.isEmpty {
            gridSkeleton
        } else if app.assets.isEmpty {
            StatePlaceholder(
                symbol: "photo.stack",
                title: "还没有照片可备份",
                message: "连接 NAS 后点击一键备份，照片会与实况配对一起原样保存。",
                actionTitle: "一键备份"
            ) { app.startBackup() }
        } else {
            ForEach(grouped, id: \.date) { group in
                Section {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(group.assets) { asset in
                            PhotoTile(asset: asset, state: app.state(for: asset), isVideo: app.isVideo(asset)) {
                                // 点按进入 P4 详情，由 ContentView 的 selection 驱动
                                NotificationCenter.default.post(
                                    name: .openAssetDetail, object: asset.id
                                )
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text(group.date.formatted(.dateTime.year().month().day()))
                            .font(.title2)
                            .foregroundStyle(DSColor.fg)
                        Text("\(group.assets.count) 张")
                            .font(.caption)
                            .foregroundStyle(DSColor.meta)
                        Spacer()
                    }
                    .padding(.top, 8)
                }
            }

            if app.hasMore {
                Button("加载更多") {
                    Task { await app.loadAssets(reset: false) }
                }
                .frame(minHeight: 44)
            }
        }
    }

    private var gridSkeleton: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(0..<12, id: \.self) { _ in
                DSColor.placeholder
                    .aspectRatio(1, contentMode: .fill)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

extension Notification.Name {
    static let openAssetDetail = Notification.Name("openAssetDetail")
    static let openBackupQueue = Notification.Name("openBackupQueue")
}
