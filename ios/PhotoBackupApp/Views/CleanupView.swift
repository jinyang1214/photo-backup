import SwiftUI
import Photos

/// 清理中心：只清理"已完整备份到云端"的本机原片，删完云端仍在，可随时下载回来。
/// 入口来自照片页工具栏 / 设置页。安全红线：候选 = 本机 ∩ 云端 ready，删除只删本机。
struct CleanupHomeView: View {
    @ObservedObject var app: AppState
    @State private var allCandidates: [CleanupService.Candidate] = []
    @State private var isLoading = true

    private var releasableBytes: Int64 { CleanupService.totalBytes(allCandidates) }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                overview
                sectionTitle("基础清理功能")
                navigationCard(
                    symbol: "square.on.circle", tint: DSColor.accent,
                    title: "清理相似图",
                    subtitle: similarSubtitle,
                    destination: SimilarPhotosView(app: app)
                )
                navigationCard(
                    symbol: "trash.circle", tint: DSColor.warn,
                    title: "清理设备",
                    subtitle: deviceSubtitle,
                    destination: DeviceCleanupView(app: app)
                )
                noteCard
            }
            .padding(16)
        }
        .background(DSColor.background)
        .navigationTitle("清理设备")
        .navigationBarTitleDisplayMode(.large)
        .task { await load() }
    }

    private var overview: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(DSColor.accent.opacity(0.12))
                    .frame(width: 152, height: 152)
                Circle()
                    .strokeBorder(DSColor.accent.opacity(0.22), lineWidth: 1)
                    .frame(width: 152, height: 152)
                VStack(spacing: DSSpacing.xs - 1) {
                    Text(Self.formatBytes(releasableBytes))
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(DSColor.accent)
                    Text("可释放空间")
                        .font(.subheadline)
                        .foregroundStyle(DSColor.fg2)
                }
            }
            Text("仅统计已完整备份、可安全从本机删除的照片")
                .font(.caption)
                .foregroundStyle(DSColor.meta)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(DSColor.fg2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var similarSubtitle: String {
        "扫描构图相近的照片，由你决定删哪几张"
    }

    private var deviceSubtitle: String {
        isLoading ? "正在统计…" : "\(allCandidates.count) 张已备份，共 \(Self.formatBytes(releasableBytes))"
    }

    @ViewBuilder
    private func navigationCard<Destination: View>(
        symbol: String, tint: Color, title: String, subtitle: String,
        destination: Destination
    ) -> some View {
        NavigationLink {
            destination
        } label: {
            HStack(spacing: DSSpacing.md) {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(tint)
                    .dsIconChip(tint: tint, side: 42, radius: DSRadius.sm)
                VStack(alignment: .leading, spacing: DSSpacing.xs) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(DSColor.fg)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(DSColor.fg2)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DSColor.fg2)
            }
            .padding(DSSpacing.md + 2)
            .frame(minHeight: 82)
            .dsCard(radius: DSRadius.md)
        }
        .buttonStyle(.plain)
    }

    private var noteCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(DSColor.info)
            Text("清理只删除 iPhone 本机的原片，云端备份完全保留，随时可在「照片 → 云空间」查看或下载回来。未备份 / 部分备份的照片不会被列入清理范围。")
                .font(.caption)
                .foregroundStyle(DSColor.fg2)
        }
        .padding(DSSpacing.md)
        .dsCard(radius: DSRadius.md)
    }

    @MainActor
    private func load() async {
        // 进入清理前刷新云端清单，确保"已备份"判定基于最新 ready 状态。
        await app.loadAssets(reset: true)
        await app.loadStats()
        let ready = CleanupService.readyLocalIdentifiers(assets: app.assets)
        let all = app.photos.fetchAllAssets()
        allCandidates = CleanupService.candidates(allAssets: all, readyIDs: ready)
        isLoading = false
    }

    static func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 B" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - 清理设备页

/// 对应案例图2：按已备份的照片/截图/LivePhoto/视频分组，勾选分组 + 保留最近30天 → 一键释放。
struct DeviceCleanupView: View {
    @ObservedObject var app: AppState
    @State private var baseCandidates: [CleanupService.Candidate] = []
    @State private var selectedGroups: Set<CleanupService.Group> = Set(CleanupService.Group.allCases)
    @State private var keepRecent30 = true
    @State private var isWorking = false
    @State private var showConfirm = false
    @State private var resultMessage: String?
    @State private var isLoading = true
    /// 点击分组卡片里的缩略图 → 全屏看大图（可左右滑动、返回）。
    @State private var viewer: CleanupViewerSelection?

    /// 应用"保留最近30天"后的候选。
    private var effectiveCandidates: [CleanupService.Candidate] {
        guard keepRecent30 else { return baseCandidates }
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        return baseCandidates.filter { c in
            guard let created = c.creationDate else { return true }
            return created <= cutoff
        }
    }

    private var selectedCandidates: [CleanupService.Candidate] {
        effectiveCandidates.filter { selectedGroups.contains(group(of: $0)) }
    }

    private var selectedBytes: Int64 { CleanupService.totalBytes(selectedCandidates) }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                hero
                VStack(spacing: 12) {
                    ForEach(CleanupService.Group.allCases) { group in
                        groupCard(group)
                    }
                }
                recentToggle
                releaseButton
                if let resultMessage {
                    Text(resultMessage)
                        .font(.caption)
                        .foregroundStyle(DSColor.fg2)
                        .multilineTextAlignment(.center)
                }
                note
            }
            .padding(16)
        }
        .background(DSColor.background)
        .navigationTitle("清理设备")
        .navigationBarTitleDisplayMode(.inline)
        // 从组内逐张选择页返回时重新计算候选，删除后列表立即刷新。
        .onAppear { Task { await load() } }
        .fullScreenCover(item: $viewer) { selection in
            PhotoDetailPager(
                items: selection.items,
                initialID: selection.id,
                baseURL: app.baseURL,
                token: app.activeToken
            )
        }
        .alert("确认释放", isPresented: $showConfirm) {
            Button("取消", role: .cancel) {}
            Button("释放 \(selectedCandidates.count) 张", role: .destructive) {
                Task { await release() }
            }
        } message: {
            Text("将从 iPhone 本机删除选中的 \(selectedCandidates.count) 张原片（约 \(Self.formatBytes(selectedBytes))）。云端备份完整保留，可在云空间随时查看和下载。")
        }
    }

    private var hero: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(LinearGradient(
                        colors: [DSColor.accent.opacity(0.30), DSColor.accent.opacity(0.10)],
                        startPoint: .top, endPoint: .bottom
                    ))
                    .frame(width: 168, height: 168)
                VStack(spacing: 2) {
                    Text(Self.formatBytes(selectedBytes))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(DSColor.accent)
                    Text("可释放空间")
                        .font(.subheadline)
                        .foregroundStyle(DSColor.fg2)
                }
            }
            Text("已选 \(selectedCandidates.count) 张 · 一键释放已备份")
                .font(.caption)
                .foregroundStyle(DSColor.meta)
        }
        .frame(maxWidth: .infinity)
    }

    private func groupCard(_ group: CleanupService.Group) -> some View {
        let items = effectiveCandidates.filter { group.contains($0) }
        let bytes = CleanupService.totalBytes(items)
        let checked = selectedGroups.contains(group)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                if selectedGroups.contains(group) { selectedGroups.remove(group) }
                else { selectedGroups.insert(group) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: group.symbol)
                        .foregroundStyle(DSColor.fg)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(DSColor.fg)
                        Text("\(items.count) 张 · \(Self.formatBytes(bytes))")
                            .font(.caption)
                            .foregroundStyle(items.isEmpty ? DSColor.meta : DSColor.accent)
                    }
                    Spacer()
                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(checked ? DSColor.accent : DSColor.fg2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(items.isEmpty)

            if !items.isEmpty {
                // 每张缩略图单独可点：直接打开全屏大图；右侧入口仍进入组内逐张选择。
                HStack(spacing: 4) {
                    ForEach(items.prefix(4)) { item in
                        Button {
                            openViewer(item, in: items)
                        } label: {
                            CleanupThumb(localIdentifier: item.id, side: 56)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("查看大图")
                    }
                    if items.count > 4 {
                        Button {
                            openViewer(items[4], in: items)
                        } label: {
                            ZStack {
                                DSColor.placeholder
                                Text("+\(items.count - 4)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(DSColor.fg2)
                            }
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("查看后面的照片大图")
                    }
                    Spacer(minLength: 0)
                    NavigationLink {
                        GroupPhotoPickerView(app: app, group: group, items: items)
                    } label: {
                        VStack(spacing: 3) {
                            Text("逐张选择")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(DSColor.accent)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(DSColor.accent)
                        }
                        .padding(.leading, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 14))
        .opacity(items.isEmpty ? 0.55 : 1.0)
    }

    private var recentToggle: some View {
        Toggle(isOn: $keepRecent30) {
            VStack(alignment: .leading, spacing: 2) {
                Text("保留最近 30 天的内容")
                    .font(.subheadline.weight(.medium))
                Text("最近 30 天内的照片即使已备份也不清理")
                    .font(.caption)
                    .foregroundStyle(DSColor.fg2)
            }
        }
        .padding(14)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private var releaseButton: some View {
        Button {
            showConfirm = true
        } label: {
            HStack {
                if isWorking { ProgressView().tint(.white) }
                Text(isWorking ? "正在释放…" : "释放设备空间")
                    .fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.borderedProminent)
        .tint(DSColor.accent)
        .disabled(isWorking || selectedCandidates.isEmpty)
    }

    private var note: some View {
        Text("清理后已备份的照片视频仍在云空间，打开「照片 → 云空间」即可查看，需要时下载回相册。本机未备份/部分备份的照片不会被清理。")
            .font(.caption)
            .foregroundStyle(DSColor.meta)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
    }

    private func group(of candidate: CleanupService.Candidate) -> CleanupService.Group {
        if candidate.isVideo { return .video }
        if candidate.isLive { return .live }
        if candidate.isScreenshot { return .screenshot }
        return .photo
    }

    @MainActor
    private func load() async {
        let ready = CleanupService.readyLocalIdentifiers(assets: app.assets)
        let all = app.photos.fetchAllAssets()
        baseCandidates = CleanupService.candidates(allAssets: all, readyIDs: ready)
        isLoading = false
    }

    @MainActor
    private func release() async {
        let ids = Set(selectedCandidates.map(\.id))
        guard !ids.isEmpty else { return }
        isWorking = true
        resultMessage = nil
        let result = await app.deleteLocalPhotos(ids)
        isWorking = false
        if result.succeeded > 0 {
            resultMessage = "已释放 \(result.succeeded) 张" +
                (result.failed > 0 ? "，\(result.failed) 张失败" : "") + "，云端备份不受影响。"
            await load()
        } else if let error = result.firstError {
            resultMessage = "释放失败：\(error)"
        } else {
            resultMessage = "已取消，未删除任何照片。"
        }
    }

    /// 把候选转成全屏看图条目：优先复用云端资产（可看文件信息/校验），没匹配到则用本机快照。
    private func viewerItems(_ items: [CleanupService.Candidate]) -> [PhotoViewerItem] {
        items.map { candidate in
            if let asset = app.assets.first(where: { $0.localIdentifier == candidate.id }) {
                return PhotoViewerItem(asset: asset, isVideo: candidate.isVideo)
            }
            return PhotoViewerItem(local: LocalPhoto(
                id: candidate.id,
                creationDate: candidate.creationDate,
                isLive: candidate.isLive,
                isVideo: candidate.isVideo
            ))
        }
    }

    private func openViewer(_ item: CleanupService.Candidate, in items: [CleanupService.Candidate]) {
        let resolved = viewerItems(items)
        let initialID = resolved.first(where: { candidate in
            candidate.localPhoto?.id == item.id
        })?.id ?? item.id
        viewer = CleanupViewerSelection(id: initialID, items: resolved)
    }

    static func formatBytes(_ bytes: Int64) -> String { CleanupHomeView.formatBytes(bytes) }
}

/// 全屏看图入口载荷：保留整组条目供左右滑动，id 为被点中的那张。
private struct CleanupViewerSelection: Identifiable {
    let id: String
    let items: [PhotoViewerItem]
}

// MARK: - 清理缩略图

/// 清理页分组预览用的小缩略图，仅显示用途，不参与上传/还原。
struct CleanupThumb: View {
    let localIdentifier: String
    let side: CGFloat
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            DSColor.placeholder
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: side, height: side)
                    .clipped()
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: localIdentifier) {
            guard image == nil else { return }
            image = await ThumbnailLoader.load(
                localIdentifier: localIdentifier,
                target: CGSize(width: side * 2, height: side * 2)
            )
        }
    }
}

// MARK: - 组内逐张选择清理

/// 从「清理设备」的分组卡片点进来：网格展示该分组全部候选，逐张勾选要删的本机原片。
/// 候选已由父页过滤为「云端已备份 + 保留最近30天」，这里只做选择与删除，云端备份不动。
struct GroupPhotoPickerView: View {
    @ObservedObject var app: AppState
    let group: CleanupService.Group
    let items: [CleanupService.Candidate]

    @State private var selectedIDs: Set<String> = []
    @State private var removedIDs: Set<String> = []
    @State private var isWorking = false
    @State private var showConfirm = false
    @State private var alertMessage: String?
    /// 长按格子 / 工具栏「看大图」进入全屏看图，单选状态不受影响。
    @State private var viewer: CleanupViewerSelection?
    @State private var suppressTap = false

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )
    }

    private var visibleItems: [CleanupService.Candidate] {
        items.filter { !removedIDs.contains($0.id) }
    }

    private var selectedItems: [CleanupService.Candidate] {
        visibleItems.filter { selectedIDs.contains($0.id) }
    }

    private var selectedBytes: Int64 { CleanupService.totalBytes(selectedItems) }

    var body: some View {
        VStack(spacing: 0) {
            if visibleItems.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 44))
                        .foregroundStyle(DSColor.success)
                    Text("这一组已经没有可清理的照片了")
                        .font(.subheadline)
                        .foregroundStyle(DSColor.fg2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geo in
                    let side = PhotoGridSpec.side(for: geo.size.width)
                    ScrollView {
                        LazyVGrid(
                            columns: PhotoGridSpec.columns(side: side),
                            spacing: PhotoGridSpec.spacing
                        ) {
                            ForEach(visibleItems) { item in
                                pickerCell(item: item, side: side)
                            }
                        }
                        .padding(PhotoGridSpec.padding)
                    }
                }
            }
            bottomBar
        }
        .background(DSColor.background)
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    let target = selectedItems.first ?? visibleItems.first
                    guard let target else { return }
                    openViewer(target, in: visibleItems)
                } label: {
                    Label("看大图", systemImage: "eye")
                }
                .disabled(isWorking || visibleItems.isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(selectedIDs.count == visibleItems.count ? "取消全选" : "全选") {
                    if selectedIDs.count == visibleItems.count {
                        selectedIDs.removeAll()
                    } else {
                        selectedIDs = Set(visibleItems.map(\.id))
                    }
                }
                .disabled(isWorking)
            }
        }
        .alert("确认释放", isPresented: $showConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除 \(selectedItems.count) 张", role: .destructive) {
                Task { await release() }
            }
        } message: {
            Text("将从 iPhone 本机删除选中的 \(selectedItems.count) 张原片（约 \(CleanupHomeView.formatBytes(selectedBytes))）。云端备份完整保留，可随时在云空间查看和下载。")
        }
        .alert("清理结果", isPresented: alertBinding) {
            Button("好", role: .cancel) { alertMessage = nil }
        } message: {
            Text(alertMessage ?? "")
        }
        .fullScreenCover(item: $viewer) { selection in
            PhotoDetailPager(
                items: selection.items,
                initialID: selection.id,
                baseURL: app.baseURL,
                token: app.activeToken
            )
        }
    }

    @ViewBuilder
    private func pickerCell(item: CleanupService.Candidate, side: CGFloat) -> some View {
        let selected = selectedIDs.contains(item.id)
        ZStack(alignment: .topTrailing) {
            CleanupThumb(localIdentifier: item.id, side: side)
            if selected {
                Color.black.opacity(0.24)
                    .frame(width: side, height: side)
                    .allowsHitTesting(false)
            }
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(selected ? DSColor.accent : Color.white)
                .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                .padding(5)
                .allowsHitTesting(false)
        }
        .frame(width: side, height: side)
        .contentShape(Rectangle())
        // 长按看大图；短按仍是勾选。suppressTap 防止长按结束时误触发一次勾选。
        .onLongPressGesture(minimumDuration: 0.55) {
            suppressTap = true
            openViewer(item, in: visibleItems)
        }
        .onTapGesture {
            guard !isWorking else { return }
            if suppressTap {
                suppressTap = false
                return
            }
            if selectedIDs.contains(item.id) {
                selectedIDs.remove(item.id)
            } else {
                selectedIDs.insert(item.id)
            }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                if isWorking { ProgressView().controlSize(.small) }
                Text("已选 \(selectedItems.count) 张 · \(CleanupHomeView.formatBytes(selectedBytes))")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(DSColor.fg2)
                Spacer(minLength: 0)
                Text("云端备份保留")
                    .font(.caption)
                    .foregroundStyle(DSColor.meta)
            }
            Button {
                showConfirm = true
            } label: {
                HStack {
                    if isWorking { ProgressView().tint(.white) }
                    Text(isWorking ? "正在释放…" : "释放选中的 \(selectedItems.count) 张")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.borderedProminent)
            .tint(DSColor.accent)
            .disabled(isWorking || selectedItems.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Divider() }
    }

    private func viewerItems(_ candidates: [CleanupService.Candidate]) -> [PhotoViewerItem] {
        candidates.map { candidate in
            if let asset = app.assets.first(where: { $0.localIdentifier == candidate.id }) {
                return PhotoViewerItem(asset: asset, isVideo: candidate.isVideo)
            }
            return PhotoViewerItem(local: LocalPhoto(
                id: candidate.id,
                creationDate: candidate.creationDate,
                isLive: candidate.isLive,
                isVideo: candidate.isVideo
            ))
        }
    }

    private func openViewer(_ item: CleanupService.Candidate, in candidates: [CleanupService.Candidate]) {
        let resolved = viewerItems(candidates)
        let initialID = resolved.first(where: { $0.localPhoto?.id == item.id })?.id ?? item.id
        viewer = CleanupViewerSelection(id: initialID, items: resolved)
    }

    @MainActor
    private func release() async {
        let ids = Set(selectedItems.map(\.id))
        guard !ids.isEmpty else { return }
        isWorking = true
        let result = await app.deleteLocalPhotos(ids)
        isWorking = false
        if result.succeeded > 0 {
            removedIDs.formUnion(ids)
            selectedIDs.subtract(ids)
            alertMessage = "已释放 \(result.succeeded) 张" +
                (result.failed > 0 ? "，\(result.failed) 张失败" : "") + "，云端备份不受影响。"
        } else if let error = result.firstError {
            alertMessage = "释放失败：\(error)"
        } else {
            alertMessage = "已取消，未删除任何照片。"
        }
    }
}
