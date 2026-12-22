import SwiftUI
import UIKit

/// P1 首页：本机 / 云空间 双空间。
/// 按时间 = 年度分组 → 月份卡片（封面 + 张数 + 月份）→ 月内网格 → P4 详情；
/// 按相册 = 全部/实况/视频/最近添加 分类相簿 → 相簿详情 → P4 详情。
struct TimelineView: View {
    enum Space: String, CaseIterable {
        case local, cloud

        var title: String { self == .local ? "本机" : "云空间" }
    }

    enum LayoutMode: String, CaseIterable {
        case time, album

        var title: String { self == .time ? "按时间" : "按相册" }
    }

    @ObservedObject var app: AppState
    @State private var space: Space = .local
    @State private var layoutMode: LayoutMode = .time
    @State private var showCleanup = false
    /// 本机系统相册列表（按相册视图用）：只读元数据，进入时/下拉刷新时加载。
    @State private var systemAlbums: [SystemAlbum] = []
    /// 云空间上传者筛选（家庭共享库）：默认看全部（两人合并）；可只看「我」或某台对方设备。
    @State private var cloudOwner: CloudOwnerFilter = .all

    /// 月份卡片边长：由容器实测宽度计算（GeometryReader 传入），不用 UIScreen.main.bounds。
    private static func cardSide(for width: CGFloat) -> CGFloat {
        let usable = width - 12 * 2 - 12
        return max(80, floor(usable / 2))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 备份状态条 + 有限权限提示 + 本机/云空间 + 按时间/按相册 固定在顶部，
                // 不随照片流滚动：保持点击手势链稳定，同时让照片流铺满剩余空间。
                pinnedHeader
                // 按时间 = iOS 图库风格 3 列照片流（复用月内网格组件：点开看图 / 长按多选）；
                // 按相册 = 保留原分类相簿列表。两者都不改数据流与看图底层。
                ZStack {
                    if layoutMode == .time {
                        photoStream
                    } else {
                        albumList
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(DSColor.background)
            .navigationTitle("图库")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 4) {
                        Button {
                            showCleanup = true
                        } label: {
                            Image(systemName: "sparkles")
                                .font(.system(size: 19))
                        }
                        .frame(minWidth: 40, minHeight: 44)
                        .accessibilityLabel("清理设备")
                        Button {
                            app.startBackup()
                        } label: {
                            Image(systemName: "cloud.upload")
                                .font(.system(size: 20))
                        }
                        .frame(minWidth: 40, minHeight: 44)
                        .accessibilityLabel("一键备份所有照片")
                    }
                }
            }
            .refreshable {
                app.refreshMediaTypes()
                loadSystemAlbums()
                await app.loadAssets(reset: true)
            }
            .task {
                await app.bootstrap()
                loadSystemAlbums()
            }
            .navigationDestination(isPresented: $showCleanup) {
                CleanupHomeView(app: app)
            }
            .navigationDestination(for: PhotoMonthGroup.self) { month in
                MonthDetailView(app: app, month: month)
            }
            .navigationDestination(for: AlbumCategory.self) { album in
                AlbumDetailView(app: app, album: album)
            }
            .navigationDestination(for: LocalAlbum.self) { album in
                LocalAlbumDetailView(app: app, album: album)
            }
            .navigationDestination(for: SystemAlbum.self) { album in
                SystemAlbumDetailView(app: app, album: album)
            }
        }
    }

    // MARK: - 顶部：备份状态条 + 本机 / 云空间

    private var pinnedHeader: some View {
        VStack(spacing: 10) {
            if app.photos.needsFullAccess {
                LimitedAccessBanner { app.photos.openSystemSettings() }
            }
            BackupStatusBar(stats: app.stats, errorMessage: app.errorMessage) {
                NotificationCenter.default.post(name: .openBackupQueue, object: nil)
            }
            HStack(spacing: 12) {
                spaceTabs
                    .frame(maxWidth: .infinity)
                layoutToggle
            }
            if space == .cloud && !cloudOwnerOptions.isEmpty {
                ownerFilterBar
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(DSColor.background)
    }

    // MARK: - 家庭共享库：上传者筛选（全部 / 我 / 对方设备名）

    /// 云空间出现两台及以上设备上传的照片时，显示上传者筛选胶囊。
    private var cloudOwnerOptions: [CloudOwnerOption] {
        let myID = app.auth.deviceId ?? ""
        var myName = ""
        var others: [(id: String, name: String)] = []
        var seen = Set<String>()
        for a in app.assets where a.status == .ready {
            let name = (a.ownerName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if a.deviceId == myID {
                if myName.isEmpty { myName = name }
                continue
            }
            if seen.insert(a.deviceId).inserted {
                others.append((a.deviceId, name))
            }
        }
        guard !others.isEmpty else { return [] }
        var opts: [CloudOwnerOption] = [
            CloudOwnerOption(id: "all", label: "全部", filter: .all)
        ]
        if !myID.isEmpty {
            opts.append(CloudOwnerOption(id: "mine", label: "我", filter: .mine))
        }
        for o in others {
            // iOS 16+ 未授权时 UIDevice.current.name 都是 "iPhone"，两台同名时对方显示为「对方」。
            var label = o.name.isEmpty ? "对方" : o.name
            if label == myName { label = "对方" }
            opts.append(CloudOwnerOption(id: "other-\(o.id)", label: label, filter: .device(o.id)))
        }
        return opts
    }

    /// 当前筛选对应的设备 id：nil=全部，否则按 device_id 过滤（本机用 auth.deviceId）。
    private var cloudOwnerDeviceID: String? {
        switch cloudOwner {
        case .all: return nil
        case .mine: return app.auth.deviceId
        case .device(let id): return id
        }
    }

    private var cloudAssetsForDisplay: [Asset] {
        switch cloudOwner {
        case .all: return app.assets
        case .mine: return app.assets.filter { $0.deviceId == app.auth.deviceId }
        case .device(let id): return app.assets.filter { $0.deviceId == id }
        }
    }

    private var ownerFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(cloudOwnerOptions) { opt in
                    let selected = cloudOwner == opt.filter
                    Button {
                        cloudOwner = opt.filter
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Text(opt.label)
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? DSColor.accent : DSColor.fg2)
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 30)
                            .background(Capsule().fill(selected ? DSColor.surface : Color.clear))
                            .overlay {
                                Capsule().strokeBorder(
                                    selected ? DSColor.accent.opacity(0.45) : DSColor.borderSoft,
                                    lineWidth: 0.5
                                )
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("只看\(opt.label)上传的照片")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    /// 本机 / 云空间切换：固定顶部、整块可点（原生 Button + 足够大的命中区域 + 优先级手势兜底）。
    /// 视觉升级为 iOS 分段控件；手势链（Button + highPriorityGesture + contentShape）原样保留，避免点击被吞。
    private var spaceTabs: some View {
        HStack(spacing: 2) {
            ForEach(Space.allCases, id: \.self) { item in
                SpaceTabButton(
                    title: item.title,
                    symbol: item == .local ? "iphone" : "cloud",
                    selected: space == item
                ) {
                    select(item)
                }
            }
        }
        .padding(3)
        .background(DSColor.surface, in: Capsule())
        .overlay {
            Capsule().strokeBorder(DSColor.borderSoft, lineWidth: 0.5)
        }
    }

    private func select(_ target: Space) {
        guard target != space else { return }
        space = target
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private var layoutToggle: some View {
        HStack(spacing: 2) {
            toggleButton(.time)
            toggleButton(.album)
        }
        .padding(3)
        .background(DSColor.surface, in: Capsule())
        .overlay {
            Capsule().strokeBorder(DSColor.borderSoft, lineWidth: 0.5)
        }
    }

    private func toggleButton(_ mode: LayoutMode) -> some View {
        let selected = layoutMode == mode
        return Button {
            layoutMode = mode
        } label: {
            Text(mode.title)
                .font(.caption.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? DSColor.accent : DSColor.fg2)
                .padding(.horizontal, 12)
                .frame(minHeight: 28)
                .background(Capsule().fill(selected ? DSColor.background : Color.clear))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - 内容

    @ViewBuilder
    private func content(side: CGFloat) -> some View {
        switch space {
        case .cloud:
            if app.isLoading && app.assets.isEmpty {
                gridSkeleton(side: side)
            } else if app.assets.isEmpty {
                StatePlaceholder(
                    symbol: "photo.stack",
                    title: "云空间还没有照片",
                    message: "点击一键备份，照片会与实况配对一起原样保存到 NAS。",
                    actionTitle: "一键备份"
                ) { app.startBackup() }
            } else if layoutMode == .time {
                timeContent(cloudSections, side: side)
            } else {
                cloudAlbumContent
            }
        case .local:
            if app.localPhotos.isEmpty {
                StatePlaceholder(
                    symbol: "photo.on.rectangle",
                    title: "本机还没有照片",
                    message: "系统相册中没有可显示的照片或视频，或尚未授予相册访问权限。"
                )
            } else if layoutMode == .time {
                timeContent(localSections, side: side)
            } else {
                localAlbumContent
            }
        }
    }

    // MARK: - 首页内容：按月卡片（按时间）/ 相簿列表（按相册）

    /// 按时间：参考「一刻相册」标准——年份分组 + 2 列 1:1 方形月份卡片（封面大图 + 左下角张数/月份）。
    /// 点月份卡片进入该月照片列表（MonthDetailView，内部仍是 3 列网格：看图/多选/备份复用既有组件），
    /// 不碰数据流与看图底层。
    @ViewBuilder
    private var photoStream: some View {
        switch space {
        case .local:
            if app.localPhotos.isEmpty {
                centeredPlaceholder(
                    symbol: "photo.on.rectangle",
                    title: "本机还没有照片",
                    message: "系统相册中没有可显示的照片或视频，或尚未授予相册访问权限。"
                )
            } else {
                monthGrid(localSections)
            }
        case .cloud:
            if app.isLoading && app.assets.isEmpty {
                cloudSkeleton
            } else if app.assets.isEmpty {
                centeredPlaceholder(
                    symbol: "photo.stack",
                    title: "云空间还没有照片",
                    message: "点击一键备份，照片会与实况配对一起原样保存到 NAS。",
                    actionTitle: "一键备份"
                ) { app.startBackup() }
            } else {
                monthGrid(cloudSections)
            }
        }
    }

    /// 按时间（年份 → 月份卡片网格）：2 列 1:1 方形卡片，与参考样式一致。
    private func monthGrid(_ sections: [PhotoYearSection]) -> some View {
        GeometryReader { geo in
            let side = Self.cardSide(for: geo.size.width)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(section.title)
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(DSColor.fg)
                            LazyVGrid(
                                columns: [
                                    GridItem(.fixed(side), spacing: 12, alignment: .top),
                                    GridItem(.fixed(side), spacing: 12, alignment: .top)
                                ],
                                spacing: 12
                            ) {
                                ForEach(section.months) { month in
                                    NavigationLink(value: month) {
                                        MonthCard(
                                            month: month,
                                            side: side,
                                            remoteThumbnail: monthRemoteCover(month)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .frame(width: side, height: side)
                                    .accessibilityLabel("\(month.monthName)，\(month.count) 张")
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 20)
            }
        }
    }

    /// 相簿列表：本机=系统真实相册，云空间=原 4 分类；统一 3 列方形封面卡片。
    @ViewBuilder
    private var albumList: some View {
        if space == .cloud {
            cloudAlbumGrid
        } else {
            systemAlbumGrid
        }
    }

    /// 后台读取系统相册元数据（PHAssetCollection 遍历较重），结果回主线程刷新 UI。
    /// 只取元数据，不解码图像、不碰上传/备份链路。
    private func loadSystemAlbums() {
        Task.detached(priority: .userInitiated) {
            let albums = SystemAlbumLoader.fetchSystemAlbums()
            await MainActor.run { systemAlbums = albums }
        }
    }

    /// 本机系统相册网格（参考 iOS 照片 App 的设备相簿）。
    private var systemAlbumGrid: some View {
        GeometryReader { geo in
            let side = PhotoGridSpec.side(for: geo.size.width)
            ScrollView {
                if systemAlbums.isEmpty {
                    centeredPlaceholder(
                        symbol: "rectangle.stack",
                        title: "还没有相册",
                        message: "系统相册中没有可显示的相册，或尚未授予相册访问权限。"
                    )
                } else {
                    LazyVGrid(columns: PhotoGridSpec.columns(side: side), spacing: PhotoGridSpec.spacing) {
                        ForEach(systemAlbums) { album in
                            NavigationLink(value: album) {
                                albumCard(
                                    title: album.title,
                                    count: album.count,
                                    coverIdentifiers: album.coverIdentifiers,
                                    side: side
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(album.title)，\(album.count) 张")
                        }
                    }
                    .padding(PhotoGridSpec.padding)
                }
            }
        }
    }

    /// 云空间分类相簿网格：保留原 4 分类数据源，仅换成 3 列方形卡片样式。
    private var cloudAlbumGrid: some View {
        GeometryReader { geo in
            let side = PhotoGridSpec.side(for: geo.size.width)
            ScrollView {
                LazyVGrid(columns: PhotoGridSpec.columns(side: side), spacing: PhotoGridSpec.spacing) {
                    ForEach(cloudAlbums) { album in
                        NavigationLink(value: album) {
                            albumCard(
                                title: album.title,
                                count: album.count,
                                coverIdentifiers: album.coverIdentifiers,
                                side: side,
                                remoteCover: { identifier in
                                    cloudCover(for: identifier)
                                }
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(album.title)，\(album.count) 张")
                    }
                }
                .padding(PhotoGridSpec.padding)
            }
        }
    }

    /// 方形相册封面卡片：1 张大图 / 2 或 4 张拼贴，数量与名称压在左下角渐变上。
    private func albumCard(
        title: String,
        count: Int,
        coverIdentifiers: [String],
        side: CGFloat,
        remoteCover: ((String) -> (@MainActor () async -> UIImage?)?)? = nil
    ) -> some View {
        ZStack(alignment: .bottomLeading) {
            DSColor.placeholder
            albumCoverCollage(
                identifiers: coverIdentifiers,
                side: side,
                remoteCover: remoteCover
            )
            LinearGradient(
                colors: [Color.black.opacity(0), Color.black.opacity(0.55)],
                startPoint: .center,
                endPoint: .bottom
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(count > 9999 ? "1.2万+" : "\(count)")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            .padding(10)
        }
        .frame(width: side, height: side)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DSRadius.md, style: .continuous)
                .strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5)
        }
        .contentShape(Rectangle())
    }

    /// 相册封面拼贴：1 张铺满、2 张左右、3 张主图+右侧双格、4 张 2x2。
    @ViewBuilder
    private func albumCoverCollage(
        identifiers: [String],
        side: CGFloat,
        remoteCover: ((String) -> (@MainActor () async -> UIImage?)?)?
    ) -> some View {
        let ids = Array(identifiers.prefix(4))
        if ids.count <= 1 {
            if let first = ids.first {
                coverCell(first, side: side, remoteCover: remoteCover)
            }
        } else if ids.count == 2 {
            HStack(spacing: 1) {
                ForEach(ids, id: \.self) { id in
                    coverCell(id, side: (side - 1) / 2, remoteCover: remoteCover)
                }
            }
        } else if ids.count == 3 {
            HStack(spacing: 1) {
                coverCell(ids[0], side: (side - 1) / 2, remoteCover: remoteCover)
                VStack(spacing: 1) {
                    ForEach(ids.dropFirst(), id: \.self) { id in
                        coverCell(id, side: (side - 1) / 2, remoteCover: remoteCover)
                    }
                }
            }
        } else {
            LazyVGrid(
                columns: Array(repeating: GridItem(.fixed((side - 1) / 2), spacing: 1), count: 2),
                spacing: 1
            ) {
                ForEach(ids, id: \.self) { id in
                    coverCell(id, side: (side - 1) / 2, remoteCover: remoteCover)
                }
            }
        }
    }

    private func coverCell(
        _ identifier: String,
        side: CGFloat,
        remoteCover: ((String) -> (@MainActor () async -> UIImage?)?)?
    ) -> some View {
        AlbumCoverTile(
            localIdentifier: identifier,
            size: side,
            remoteThumbnail: remoteCover?(identifier)
        )
    }

    private func centeredPlaceholder(
        symbol: String,
        title: String,
        message: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        StatePlaceholder(
            symbol: symbol,
            title: title,
            message: message,
            actionTitle: actionTitle,
            action: action
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 云空间加载骨架：与按月卡片同构（年份占位 + 2 列方形卡片）。
    private var cloudSkeleton: some View {
        GeometryReader { geo in
            let side = Self.cardSide(for: geo.size.width)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    DSColor.placeholder
                        .frame(width: 64, height: 22)
                        .clipShape(RoundedRectangle(cornerRadius: DSRadius.sm))
                    LazyVGrid(
                        columns: [
                            GridItem(.fixed(side), spacing: 12, alignment: .top),
                            GridItem(.fixed(side), spacing: 12, alignment: .top)
                        ],
                        spacing: 12
                    ) {
                        ForEach(0..<6, id: \.self) { _ in
                            DSColor.placeholder
                                .frame(width: side, height: side)
                                .clipShape(RoundedRectangle(cornerRadius: DSRadius.lg, style: .continuous))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.top, 4)
            }
        }
    }

    /// 云空间月份卡片封面的云端缩略图兜底（本机卡片返回 nil）。
    private func monthRemoteCover(_ month: PhotoMonthGroup) -> (@MainActor () async -> UIImage?)? {
        guard !month.isLocal, let assetID = month.coverAssetID else { return nil }
        return {
            await CloudThumbnailLoader.shared.thumbnail(
                assetID: assetID, baseURL: app.baseURL, token: app.activeToken
            )
        }
    }

    private func timeContent(_ sections: [PhotoYearSection], side: CGFloat) -> some View {
        return VStack(alignment: .leading, spacing: 16) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(section.title)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(DSColor.fg)
                        Spacer()
                        if section.id == sections.first?.id {
                            layoutToggle
                        }
                    }
                    LazyVGrid(
                        columns: [
                            GridItem(.fixed(side), spacing: 12, alignment: .top),
                            GridItem(.fixed(side), spacing: 12, alignment: .top)
                        ],
                        spacing: 12
                    ) {
                        ForEach(section.months) { month in
                            NavigationLink(value: month) {
                                MonthCard(
                                    month: month,
                                    side: side,
                                    remoteThumbnail: monthRemoteCover(month)
                                )
                            }
                            .buttonStyle(.plain)
                            .frame(width: side, height: side)
                            .accessibilityLabel("\(month.monthName)，\(month.count) 张")
                        }
                    }
                }
            }
        }
    }

    private var cloudAlbumContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(cloudAlbums) { album in
                NavigationLink(value: album) {
                    albumRow(title: album.title, count: album.count, coverIdentifiers: album.coverIdentifiers)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(album.title)，\(album.count) 张")
            }
        }
    }

    private var localAlbumContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(localAlbums) { album in
                NavigationLink(value: album) {
                    albumRow(title: album.title, count: album.count, coverIdentifiers: album.coverIdentifiers)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(album.title)，\(album.count) 张")
            }
        }
    }

    /// 首页相簿封面的云端缩略图兜底：本机原片已删时按 localIdentifier 找到云资产并从云端取缩略图。
    private func cloudCover(for identifier: String) -> (@MainActor () async -> UIImage?)? {
        guard let assetID = app.assets.first(where: { $0.localIdentifier == identifier })?.id else {
            return nil
        }
        return {
            await CloudThumbnailLoader.shared.thumbnail(
                assetID: assetID, baseURL: app.baseURL, token: app.activeToken
            )
        }
    }

    private func albumRow(title: String, count: Int, coverIdentifiers: [String]) -> some View {
        HStack(spacing: DSSpacing.md) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(44), spacing: 2), count: 3), spacing: 2) {
                ForEach(coverIdentifiers.prefix(9), id: \.self) { identifier in
                    AlbumCoverTile(
                        localIdentifier: identifier,
                        size: 44,
                        remoteThumbnail: cloudCover(for: identifier)
                    )
                }
            }
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                Text(title).font(.headline).foregroundStyle(DSColor.fg)
                Text(count > 9999 ? "1.2万+" : "\(count) 张")
                    .font(.caption).foregroundStyle(DSColor.meta)
                    .monospacedDigit()
            }
            Spacer(minLength: DSSpacing.sm)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DSColor.fg2)
                .frame(width: 26, height: 26)
                .background(DSColor.background.opacity(0.6), in: Circle())
        }
        .padding(DSSpacing.sm + 2)
        .frame(minHeight: 72)
        .contentShape(Rectangle())
        .dsCard(radius: DSRadius.md)
    }

    private func gridSkeleton(side: CGFloat) -> some View {
        return LazyVGrid(
            columns: [
                GridItem(.fixed(side), spacing: 12, alignment: .top),
                GridItem(.fixed(side), spacing: 12, alignment: .top)
            ],
            spacing: 12
        ) {
            ForEach(0..<4, id: \.self) { _ in
                DSColor.placeholder
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: DSRadius.md, style: .continuous))
            }
        }
    }

    // MARK: - 分组数据

    @MainActor
    private var cloudSections: [PhotoYearSection] {
        PhotoYearSection.sections(from: cloudMonths)
    }

    @MainActor
    private var localSections: [PhotoYearSection] {
        PhotoYearSection.sections(from: localMonths)
    }

    @MainActor
    private var cloudMonths: [PhotoMonthGroup] {
        let calendar = Calendar.current
        let owner = cloudOwnerDeviceID
        var buckets: [Int: [Asset]] = [:]
        for asset in cloudAssetsForDisplay {
            buckets[PhotoMonthGroup.monthKey(asset.creationDate, calendar: calendar), default: []].append(asset)
        }
        return buckets.map { key, list in
            let newest = list.max { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
            return PhotoMonthGroup(
                year: key / 100, month: key % 100, isLocal: false,
                count: list.count, coverIdentifier: newest?.localIdentifier,
                coverAssetID: newest?.id, ownerDeviceID: owner
            )
        }
    }

    @MainActor
    private var localMonths: [PhotoMonthGroup] {
        let calendar = Calendar.current
        var buckets: [Int: [LocalPhoto]] = [:]
        for photo in app.localPhotos {
            buckets[PhotoMonthGroup.monthKey(photo.creationDate, calendar: calendar), default: []].append(photo)
        }
        return buckets.map { key, list in
            let newest = list.max { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
            return PhotoMonthGroup(
                year: key / 100, month: key % 100, isLocal: true,
                count: list.count, coverIdentifier: newest?.id
            )
        }
    }

    @MainActor
    private var cloudAlbums: [AlbumCategory] {
        let assets = cloudAssetsForDisplay
        let owner = cloudOwnerDeviceID
        let live = assets.filter(\.isLive)
        let videos = assets.filter { app.isVideo($0) }
        let recent = Array(assets.prefix(30))
        func covers(_ list: [Asset]) -> [String] {
            Array(list.compactMap(\.localIdentifier).prefix(9))
        }
        return [
            AlbumCategory(id: "all", title: "全部照片", symbol: "rectangle.stack",
                          count: assets.count, coverIdentifiers: covers(assets),
                          ownerDeviceID: owner),
            AlbumCategory(id: "live", title: "实况照片", symbol: "livephoto",
                          count: live.count, coverIdentifiers: covers(live),
                          ownerDeviceID: owner),
            AlbumCategory(id: "video", title: "视频", symbol: "video",
                          count: videos.count, coverIdentifiers: covers(videos),
                          ownerDeviceID: owner),
            AlbumCategory(id: "recent", title: "最近添加", symbol: "clock",
                          count: recent.count, coverIdentifiers: covers(recent),
                          ownerDeviceID: owner)
        ]
    }

    @MainActor
    private var localAlbums: [LocalAlbum] {
        let photos = app.localPhotos
        let live = photos.filter(\.isLive)
        let videos = photos.filter(\.isVideo)
        let recent = Array(photos.prefix(30))
        func covers(_ list: [LocalPhoto]) -> [String] {
            Array(list.prefix(9).map(\.id))
        }
        return [
            LocalAlbum(id: "all", title: "全部照片", symbol: "rectangle.stack",
                       count: photos.count, coverIdentifiers: covers(photos)),
            LocalAlbum(id: "live", title: "实况照片", symbol: "livephoto",
                       count: live.count, coverIdentifiers: covers(live)),
            LocalAlbum(id: "video", title: "视频", symbol: "video",
                       count: videos.count, coverIdentifiers: covers(videos)),
            LocalAlbum(id: "recent", title: "最近添加", symbol: "clock",
                       count: recent.count, coverIdentifiers: covers(recent))
        ]
    }
}

/// 顶部空间标签按钮：原生 Button + 大命中区域 + 优先级点击手势兜底（避免滚动/导航层吞掉点击）。
/// 视觉为分段控件中的一档：选中态强调色底 + 图标，手势链与命中区保持不变。
private struct SpaceTabButton: View {
    let title: String
    let symbol: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                Text(title)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? DSColor.accent : DSColor.fg2)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(
                Capsule().fill(selected ? DSColor.background : Color.clear)
            )
            .overlay {
                if selected {
                    Capsule().strokeBorder(DSColor.borderSoft, lineWidth: 0.5)
                }
            }
            .shadow(color: selected ? .black.opacity(0.06) : .clear, radius: 2, y: 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .highPriorityGesture(TapGesture().onEnded { action() })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : [.isButton])
    }
}

// MARK: - 云空间上传者筛选（家庭共享库）

/// 云空间上传者筛选值：全部（两人合并）/ 我 / 某台对方设备。
enum CloudOwnerFilter: Hashable {
    case all
    case mine
    case device(String)
}

private struct CloudOwnerOption: Identifiable {
    let id: String
    let label: String
    let filter: CloudOwnerFilter
}

// MARK: - 月份分组模型

/// 某年某月的照片集合（本机或云空间），首页卡片与月内详情的导航值。
struct PhotoMonthGroup: Identifiable, Hashable {
    let year: Int
    let month: Int
    let isLocal: Bool
    let count: Int
    let coverIdentifier: String?
    /// 云空间月份卡片封面兜底：对应资产 id（本机原片已删时从云端拉缩略图）。
    var coverAssetID: String? = nil
    /// 云空间按月卡片的上传者筛选（nil=全部；家庭共享库下按 device_id 过滤该月照片）。
    var ownerDeviceID: String? = nil

    var id: String { "\(isLocal ? "local" : "cloud")-\(ownerDeviceID ?? "all")-\(year)-\(month)" }

    var monthName: String { Self.monthName(month) }

    var detailTitle: String {
        year == 0 ? "未知日期" : "\(year)年\(month)月"
    }

    private static let names = [
        "一月", "二月", "三月", "四月", "五月", "六月",
        "七月", "八月", "九月", "十月", "十一月", "十二月"
    ]

    static func monthName(_ month: Int) -> String {
        guard month >= 1 && month <= 12 else { return "未知日期" }
        return names[month - 1]
    }

    /// year*100+month；无日期归入 0。
    static func monthKey(_ date: Date?, calendar: Calendar = .current) -> Int {
        guard let date else { return 0 }
        let comps = calendar.dateComponents([.year, .month], from: date)
        return (comps.year ?? 0) * 100 + (comps.month ?? 0)
    }
}

/// 首页按时间视图的年度分组（2026年 → 该年各月卡片，月份倒序）。
struct PhotoYearSection: Identifiable {
    let year: Int
    let months: [PhotoMonthGroup]

    var id: Int { year }
    var title: String { year == 0 ? "未知日期" : "\(year)年" }

    static func sections(from months: [PhotoMonthGroup]) -> [PhotoYearSection] {
        let grouped = Dictionary(grouping: months, by: \.year)
        return grouped.keys.sorted(by: >).map { year in
            PhotoYearSection(
                year: year,
                months: (grouped[year] ?? []).sorted { $0.month > $1.month }
            )
        }
    }
}

/// 本机空间的分类相簿（云空间复用 AlbumCategory / AlbumDetailView）。
struct LocalAlbum: Identifiable, Hashable {
    let id: String
    let title: String
    let symbol: String
    let count: Int
    let coverIdentifiers: [String]
}

// MARK: - 月份卡片

/// 参考案例（一刻相册）标准样式：固定边长的 1:1 正方形卡片，封面居中填充裁切，左下角张数 + 月份名。
/// 尺寸完全由 side 写死，不受封面图横竖比例影响（横图、竖图、方图都渲染为同样大小的正方形）。
struct MonthCard: View {
    let month: PhotoMonthGroup
    let side: CGFloat
    /// 本机封面取不到时的云端缩略图兜底。
    var remoteThumbnail: (@MainActor () async -> UIImage?)? = nil
    @State private var cover: UIImage?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            DSColor.placeholder
            if let cover {
                Image(uiImage: cover)
                    .resizable()
                    .scaledToFill()
                    .frame(width: side, height: side)
                    .clipped()
            }
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.32),
                    .init(color: Color.black.opacity(0.62), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(width: side, height: side)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(month.count)")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(month.monthName)
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(14)
        }
        .frame(width: side, height: side)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.lg, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DSRadius.lg, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
        }
        .task(id: month.id) { await loadCover() }
    }

    @MainActor
    private func loadCover() async {
        guard cover == nil else { return }
        // 目标尺寸取方形（1200px，足够 @3x 屏幕），且请求模式 aspectFill → 系统按居中裁切返回正方形缩略图。
        if let identifier = month.coverIdentifier,
           let local = await ThumbnailLoader.load(
               localIdentifier: identifier,
               target: CGSize(width: 1200, height: 1200)
           ) {
            cover = local
            return
        }
        // 本机原片已删除/取不到：回退从当前云端下载原图生成的缩略图。
        if let remoteThumbnail, let image = await remoteThumbnail() {
            cover = image
        }
    }
}

// MARK: - 月内详情（云空间走 PhotoTile → P4 详情；本机走 LocalPhotoGridView）

struct MonthDetailView: View {
    @ObservedObject var app: AppState
    let month: PhotoMonthGroup

    private var key: Int { month.year * 100 + month.month }

    @MainActor
    private var cloudItems: [Asset] {
        let monthKey = key
        let owner = month.ownerDeviceID
        return app.assets.filter {
            PhotoMonthGroup.monthKey($0.creationDate) == monthKey
                && (owner == nil || $0.deviceId == owner)
        }
    }

    @MainActor
    private var localItems: [LocalPhoto] {
        app.localPhotos.filter { PhotoMonthGroup.monthKey($0.creationDate) == key }
    }

    var body: some View {
        if month.isLocal {
            if localItems.isEmpty {
                ScrollView {
                    StatePlaceholder(
                        symbol: "photo.on.rectangle",
                        title: "这个月没有照片",
                        message: "照片可能已从本机删除。"
                    )
                    .padding(.top, 48)
                }
                .background(DSColor.background)
                .navigationTitle(month.detailTitle)
                .navigationBarTitleDisplayMode(.inline)
            } else {
                LocalPhotoGridView(app: app, photos: localItems)
                    .navigationTitle(month.detailTitle)
                    .navigationBarTitleDisplayMode(.inline)
            }
        } else {
            CloudAssetGrid(
                app: app,
                assets: cloudItems,
                emptySymbol: "photo.stack",
                emptyTitle: "这个月没有照片",
                emptyMessage: "照片可能尚未备份完成。"
            )
            .navigationTitle(month.detailTitle)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - 系统相册详情（本机「按相册」点进来的相册）

/// 系统相册详情：复用本机 3 列网格（点开全屏看图、长按多选、批量备份/删除）。
/// 成员口径：全部照片用本机全量，其余按相册成员 id 从 app.localPhotos 映射（元数据一致，不重复读 PHAsset）。
struct SystemAlbumDetailView: View {
    @ObservedObject var app: AppState
    let album: SystemAlbum

    @MainActor
    private var photos: [LocalPhoto] {
        if album.isAllPhotos {
            return app.localPhotos
        }
        let ids = Set(album.memberIdentifiers)
        return app.localPhotos.filter { ids.contains($0.id) }
    }

    var body: some View {
        Group {
            if photos.isEmpty {
                ScrollView {
                    StatePlaceholder(
                        symbol: "rectangle.stack",
                        title: "这个相册没有照片",
                        message: "照片可能已从本机删除，或当前为有限照片权限。"
                    )
                    .padding(.top, 48)
                }
                .background(DSColor.background)
            } else {
                LocalPhotoGridView(app: app, photos: photos)
            }
        }
        .navigationTitle(album.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 本机相册详情 / 本机网格 / 本机格子 / 本机大图预览

struct LocalAlbumDetailView: View {
    @ObservedObject var app: AppState
    let album: LocalAlbum

    @MainActor
    private var items: [LocalPhoto] {
        switch album.id {
        case "live": return app.localPhotos.filter(\.isLive)
        case "video": return app.localPhotos.filter(\.isVideo)
        case "recent": return Array(app.localPhotos.prefix(30))
        default: return app.localPhotos
        }
    }

    var body: some View {
        Group {
            if items.isEmpty {
                ScrollView {
                    StatePlaceholder(
                        symbol: album.symbol,
                        title: "这里还没有照片",
                        message: "拍照或保存照片后会出现在这里。"
                    )
                    .padding(.top, 48)
                }
                .background(DSColor.background)
            } else {
                LocalPhotoGridView(app: app, photos: items)
            }
        }
        .navigationTitle(album.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 本机照片网格：固定 3 列、1:1 方格；点开统一进全屏看图；长按进入多选，
/// 可批量「备份所选」「删除本机」（删除只删手机原片，云端备份不受影响）。
struct LocalPhotoGridView: View {
    @ObservedObject var app: AppState
    let photos: [LocalPhoto]

    @StateObject private var selection = MultiSelectModel()

    private var allIDs: [String] { photos.map(\.id) }
    private var allSelected: Bool {
        !photos.isEmpty && photos.allSatisfy { selection.selectedIDs.contains($0.id) }
    }

    var body: some View {
        GeometryReader { geo in
            let side = PhotoGridSpec.side(for: geo.size.width)
            ScrollView {
                LazyVGrid(columns: PhotoGridSpec.columns(side: side), spacing: PhotoGridSpec.spacing) {
                    ForEach(photos) { photo in
                        LocalPhotoTile(
                            photo: photo,
                            side: side,
                            selectionMode: selection.isSelecting,
                            isSelected: selection.selectedIDs.contains(photo.id),
                            onLongPress: { selection.enter(with: photo.id) }
                        ) {
                            if selection.isSelecting {
                                selection.toggle(photo.id)
                            } else {
                                open(photo)
                            }
                        }
                    }
                }
                .padding(PhotoGridSpec.padding)
            }
        }
        .background(DSColor.background)
        .navigationBarBackButtonHidden(selection.isSelecting)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if selection.isSelecting {
                    Button(allSelected ? "取消全选" : "全选") {
                        selection.selectAll(allIDs)
                    }
                    .disabled(selection.isWorking)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if selection.isSelecting {
                    Button("完成") {
                        selection.exit()
                    }
                    .fontWeight(.semibold)
                    .disabled(selection.isWorking)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selection.isSelecting {
                SelectionBottomBar(
                    selectedCount: selection.selectedIDs.count,
                    isWorking: selection.isWorking,
                    statusText: selection.statusText,
                    actions: [
                        SelectionBarAction(
                            id: "backup", title: "备份所选",
                            systemImage: "icloud.and.arrow.up", destructive: false
                        ) {
                            backupSelected()
                        },
                        SelectionBarAction(
                            id: "delete", title: "删除本机",
                            systemImage: "trash", destructive: true
                        ) {
                            Task { await deleteSelected() }
                        }
                    ]
                )
            }
        }
        .alert("提示", isPresented: Binding(
            get: { selection.alertMessage != nil },
            set: { if !$0 { selection.alertMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(selection.alertMessage ?? "")
        }
    }

    @MainActor
    private func open(_ photo: LocalPhoto) {
        // 本机空间：全部照片都能进全屏看图并按本机列表顺序左右滑动；
        // 已备份的带云端资产信息（可看校验/文件信息），未备份的走仅本机预览（可删本机）。
        let items = photos.map { p -> PhotoViewerItem in
            if let asset = app.assets.first(where: { $0.localIdentifier == p.id }) {
                return PhotoViewerItem(asset: asset, isVideo: p.isVideo)
            }
            return PhotoViewerItem(local: p)
        }
        let targetID = items.first(where: { $0.localPhoto?.id == photo.id })?.id ?? photo.id
        NotificationCenter.default.post(
            name: .openAssetDetail,
            object: AssetDetailTarget(items: items, assetID: targetID)
        )
    }

    /// 多选「备份所选」：只备份选中的本机照片，并切到备份页看进度。
    private func backupSelected() {
        let ids = Set(photos.filter { selection.selectedIDs.contains($0.id) }.map(\.id))
        guard !ids.isEmpty else { return }
        if app.startBackup(localIDs: ids) {
            selection.exit()
            NotificationCenter.default.post(name: .openBackupQueue, object: nil)
        } else {
            selection.alertMessage = "备份任务正在进行中，请先到备份页等待完成或暂停后再试"
        }
    }

    /// 多选「删除本机」：系统只弹一次确认框；云端备份保留。
    private func deleteSelected() async {
        let ids = selection.selectedIDs
        guard !ids.isEmpty else { return }
        selection.isWorking = true
        selection.statusText = "正在从本机相册删除…"
        let result = await app.deleteLocalPhotos(ids)
        selection.isWorking = false
        selection.statusText = nil
        if result.succeeded > 0 {
            selection.exit()
            if result.failed > 0 {
                selection.alertMessage = "已删除 \(result.succeeded) 项，\(result.failed) 项失败" +
                    (result.firstError.map { "：\($0)" } ?? "")
            }
        } else if let error = result.firstError {
            selection.alertMessage = "删除失败：\(error)"
        }
        // 用户取消系统确认框（无成功也无错误）：保持当前选择不变。
    }
}

/// 本机照片格子：仅显示缩略图（ThumbnailLoader），与上传/还原链路无关。
struct LocalPhotoTile: View {
    let photo: LocalPhoto
    /// 正方形格子边长（由 PhotoGridSpec.side 传入）。
    let side: CGFloat
    var selectionMode: Bool = false
    var isSelected: Bool = false
    var onLongPress: (() -> Void)? = nil
    let onTap: () -> Void
    @State private var thumbnail: UIImage?

    var body: some View {
        ZStack(alignment: .topLeading) {
            DSColor.placeholder
                .frame(width: side, height: side)
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: side, height: side)
                    .clipped()
            } else {
                Image(systemName: "photo")
                    .font(.title3)
                    .foregroundStyle(DSColor.fg2)
                    .frame(width: side, height: side)
            }

            if photo.isLive {
                badge("livephoto")
            } else if photo.isVideo {
                badge("video.fill")
            }

            if selectionMode {
                Color.black.opacity(isSelected ? 0.24 : 0.0)
                    .frame(width: side, height: side)
                    .allowsHitTesting(false)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(isSelected ? DSColor.accent : Color.white)
                    .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                    .padding(5)
                    .frame(width: side, height: side, alignment: .topTrailing)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: side, height: side)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
        .onLongPressGesture(minimumDuration: 0.4, maximumDistance: 30) {
            onLongPress?()
        }
        .task(id: photo.id) { await load() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(photo.isVideo ? "视频" : (photo.isLive ? "实况照片" : "照片"))
        .accessibilityAction { onTap() }
    }

    private func badge(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .shadow(radius: 1)
            .padding(4)
    }

    @MainActor
    private func load() async {
        guard thumbnail == nil else { return }
        let px = ceil(side * UIScreen.main.scale)
        thumbnail = await ThumbnailLoader.load(
            localIdentifier: photo.id,
            target: CGSize(width: px, height: px)
        )
    }
}

extension Notification.Name {
    static let openAssetDetail = Notification.Name("openAssetDetail")
    static let openBackupQueue = Notification.Name("openBackupQueue")
    /// 云空间资产删除成功（object = assetID）。
    static let cloudAssetDeleted = Notification.Name("cloudAssetDeleted")
    /// 本机相册原片删除成功（object = localIdentifier）。
    static let localPhotoDeleted = Notification.Name("localPhotoDeleted")
    /// App 回到前台（触发线路重探）。
    static let appDidBecomeActive = Notification.Name("appDidBecomeActive")
}
