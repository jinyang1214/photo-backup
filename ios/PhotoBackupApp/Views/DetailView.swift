import SwiftUI
import Photos
import AVKit
import AVFoundation
import UIKit

// MARK: - 看图条目

/// 全屏看图条目：
/// - 已备份（云空间）资产：带资产 ID → 可看零丢失校验/EXIF/资源清单，可删云端或本机；
/// - 仅本机（尚未备份）照片：只读预览，仅可删本机。
struct PhotoViewerItem: Identifiable {
    let id: String
    let assetID: String?
    let localPhoto: LocalPhoto?
    let creationDate: Date?
    let isLive: Bool
    let isVideo: Bool
    /// 云空间资产的上传者设备 id（家庭共享库：判断是不是自己上传的，决定能否删除）。
    let assetDeviceID: String?

    /// 云空间资产（已备份，带服务端 id）。
    init(asset: Asset, isVideo: Bool) {
        self.id = asset.id
        self.assetID = asset.id
        self.localPhoto = asset.localIdentifier.map {
            LocalPhoto(id: $0, creationDate: asset.creationDate, isLive: asset.isLive, isVideo: isVideo)
        }
        self.creationDate = asset.creationDate
        self.isLive = asset.isLive
        self.isVideo = isVideo
        self.assetDeviceID = asset.deviceId
    }

    /// 仅本机的照片/视频（尚未备份到云空间）。
    init(local: LocalPhoto) {
        self.id = local.id
        self.assetID = nil
        self.localPhoto = local
        self.creationDate = local.creationDate
        self.isLive = local.isLive
        self.isVideo = local.isVideo
        self.assetDeviceID = nil
    }
}

// MARK: - 全屏看图（iOS 相册风格：白色工具条 + 点图切换沉浸黑底）

/// 看图页状态缓存：按条目 id 复用 DetailViewModel（当前页 ±1 预加载），
/// 由父视图统一持有，顶部/底部工具条与分页内容共享同一 VM（状态、文件信息、下载、删除）。
@MainActor
final class ViewerViewModelStore: ObservableObject {
    private let baseURL: String
    private let token: String?
    private var vms: [String: DetailViewModel] = [:]
    private var order: [String] = []

    init(baseURL: String, token: String? = nil) {
        self.baseURL = baseURL
        self.token = token
    }

    func vm(for item: PhotoViewerItem) -> DetailViewModel {
        if let existing = vms[item.id] { return existing }
        let created: DetailViewModel
        if let assetID = item.assetID {
            created = DetailViewModel(assetID: assetID, baseURL: baseURL, token: token)
        } else if let local = item.localPhoto {
            created = DetailViewModel(local: local, baseURL: baseURL, token: token)
        } else {
            created = DetailViewModel(assetID: "", baseURL: baseURL, token: token)
        }
        vms[item.id] = created
        order.append(item.id)
        trim()
        return created
    }

    func existing(_ id: String) -> DetailViewModel? { vms[id] }

    /// 当前已加载 VM 的预览图（本机原片已删时由云端下载生成），供胶片条复用，避免出现空白格。
    func existingPreviewImage(for item: PhotoViewerItem) -> UIImage? {
        vms[item.id]?.previewImage
    }

    func evict(_ id: String) {
        vms[id]?.cleanupPreviewCache()
        vms[id] = nil
        order.removeAll { $0 == id }
    }

    /// 关闭看图页时清理所有下载到本机的云端预览缓存（原始备份仍在云端）。
    func cleanupAll() {
        for (_, vm) in vms { vm.cleanupPreviewCache() }
    }

    /// 同时保留的 VM 上限（含邻居预加载），避免滑很远后大图内存堆积。
    private func trim() {
        while order.count > 8 {
            let old = order.removeFirst()
            vms[old]?.cleanupPreviewCache()
            vms[old] = nil
        }
    }
}

/// 看图页：整屏 aspectFit 展示媒体，左右滑动切换；工具条为白色相册风格。
/// 点一下图片 → 隐藏全部工具条、黑底沉浸；再点一下 → 恢复工具条。
struct PhotoDetailPager: View {
    let baseURL: String
    let token: String?
    /// 本机设备 id（家庭共享库：判断云端条目是否自己上传，对方照片只读）。
    let myDeviceID: String?

    @Environment(\.dismiss) private var dismiss
    @State private var items: [PhotoViewerItem]
    @State private var index: Int
    @State private var chromeHidden = false
    @State private var showsDownloads = false
    @State private var showsInfo = false
    @State private var showsDelete = false
    @State private var isDeleting = false
    @State private var deleteError: String?
    @State private var isLivePlaying = false
    @State private var isVideoPlaying = false
    @State private var favorites: Set<String>
    @StateObject private var store: ViewerViewModelStore
    @StateObject private var downloadVM: DownloadQueueViewModel

    @MainActor
    init(items: [PhotoViewerItem], initialID: String, baseURL: String, token: String? = nil, myDeviceID: String? = nil) {
        // 去重并保持原有顺序（id 必须唯一）；起始页取被点中的那张。
        var seen = Set<String>()
        let resolved = items.filter { seen.insert($0.id).inserted }
        self.baseURL = baseURL
        self.token = token
        self.myDeviceID = myDeviceID
        _items = State(initialValue: resolved)
        _index = State(initialValue: max(0, resolved.firstIndex(where: { $0.id == initialID }) ?? 0))
        _favorites = State(initialValue: Set(UserDefaults.standard.stringArray(forKey: "viewer.favoriteIDs") ?? []))
        _store = StateObject(wrappedValue: ViewerViewModelStore(baseURL: baseURL, token: token))
        _downloadVM = StateObject(wrappedValue: DownloadQueueViewModel(baseURL: baseURL, token: token))
    }

    /// 是否自己上传（本机照片/相册条目视为自己的；云端条目比对上传者设备 id）。
    private func isOwned(_ item: PhotoViewerItem) -> Bool {
        guard let mine = myDeviceID, let dev = item.assetDeviceID else { return true }
        return dev == mine
    }

    private var currentItem: PhotoViewerItem? {
        guard !items.isEmpty else { return nil }
        return items[min(max(0, index), items.count - 1)]
    }

    var body: some View {
        ZStack {
            (chromeHidden ? Color.black : Color.white).ignoresSafeArea()

            if items.isEmpty {
                Color.clear.onAppear { dismiss() }
            } else {
                PagingPhotoScroller(
                    items: items,
                    store: store,
                    pageIndex: $index,
                    isLivePlaying: $isLivePlaying,
                    isVideoPlaying: $isVideoPlaying,
                    onPageChange: { newIndex in
                        setPage(newIndex)
                    },
                    onTapMedia: { toggleChrome() },
                    onDismiss: { dismiss() }
                )
                // 删除后条目集合变化 → 以 id 列表为身份重建分页器，页数与起始页对齐。
                .id(items.map(\.id).joined(separator: "|"))
                .ignoresSafeArea()

                if !chromeHidden, let item = currentItem {
                    let vm = store.vm(for: item)
                    ViewerChrome(
                        item: item,
                        items: items,
                        index: index,
                        vm: vm,
                        store: store,
                        baseURL: baseURL,
                        token: token,
                        isLivePlaying: $isLivePlaying,
                        isVideoPlaying: $isVideoPlaying,
                        showsInfo: $showsInfo,
                        showsDelete: $showsDelete,
                        showsDownloads: $showsDownloads,
                        favorites: favorites,
                        isDeleting: isDeleting,
                        canDelete: isOwned(item),
                        onDismiss: { dismiss() },
                        onSelect: { id in selectFromFilmstrip(id) },
                        onToggleFavorite: { id in toggleFavorite(id) }
                    )
                    // 工具条自带顶部/底部安全区留白（ScreenInsets），整体铺满全屏，
                    // 避免在安全区内再叠加安全区高度导致顶部出现大片空白。
                    .ignoresSafeArea()
                    .transition(.opacity)
                }
            }
        }
        .animation(.easeInOut(duration: 0.22), value: chromeHidden)
        .statusBarHidden(chromeHidden)
        .persistentSystemOverlays(chromeHidden ? .hidden : .automatic)
        .preferredColorScheme(chromeHidden ? .dark : .light)
        .onDisappear { store.cleanupAll() }
        .sheet(isPresented: $showsDownloads) {
            DownloadQueueView(vm: downloadVM)
        }
        .sheet(isPresented: $showsInfo) {
            if let item = currentItem {
                AssetInfoSheet(vm: store.vm(for: item))
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .confirmationDialog("删除这张照片？", isPresented: $showsDelete, titleVisibility: .visible) {
            if let item = currentItem {
                let vm = store.vm(for: item)
                let owned = isOwned(item)
                if vm.canDeleteFromCloud && owned {
                    Button("从云空间删除", role: .destructive) { deleteFromCloud(item: item, vm: vm) }
                }
                if item.localPhoto != nil && owned {
                    Button("从本机相册删除", role: .destructive) { deleteFromLibrary(item: item) }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let item = currentItem {
                Text(deleteHint(item: item, vm: store.vm(for: item)))
            }
        }
        .alert("删除失败", isPresented: Binding(
            get: { deleteError != nil },
            set: { if !$0 { deleteError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(deleteError ?? "")
        }
    }

    // MARK: - 交互状态

    private func toggleChrome() {
        chromeHidden.toggle()
    }

    /// 切页（滑动或点胶片条）：停掉上一页正在播放的视频/实况，重置播放态。
    private func setPage(_ newIndex: Int) {
        guard newIndex >= 0, newIndex < items.count, newIndex != index else { return }
        if let old = currentItem {
            store.existing(old.id)?.pauseVideoPlayback()
        }
        isLivePlaying = false
        isVideoPlaying = false
        index = newIndex
    }

    private func selectFromFilmstrip(_ id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        setPage(i)
    }

    private func toggleFavorite(_ id: String) {
        if favorites.contains(id) {
            favorites.remove(id)
        } else {
            favorites.insert(id)
        }
        UserDefaults.standard.set(Array(favorites), forKey: "viewer.favoriteIDs")
    }

    // MARK: - 删除

    /// 删除成功后移除该页；删空则关闭看图。
    private func deleteItem(_ id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        store.evict(id)
        items.remove(at: i)
        if items.isEmpty {
            dismiss()
        } else {
            index = min(i, items.count - 1)
            isLivePlaying = false
            isVideoPlaying = false
        }
    }

    private func deleteHint(item: PhotoViewerItem, vm: DetailViewModel) -> String {
        if !isOwned(item) {
            return "这是对方设备上传的照片，可以查看和下载，不能删除。"
        }
        if vm.canDeleteFromCloud && item.localPhoto != nil {
            return "「从云空间删除」只删云端备份，iPhone 相册原片保留；「从本机相册删除」只删 iPhone 原片，云端备份保留。"
        }
        if vm.canDeleteFromCloud {
            return "将删除云端备份（原图 / 实况配套视频），删除后不可恢复。"
        }
        return "这张照片还没有备份到云空间，删除会从 iPhone 相册移除原片（系统会再确认一次）。"
    }

    private func deleteFromCloud(item: PhotoViewerItem, vm: DetailViewModel) {
        guard !isDeleting else { return }
        isDeleting = true
        Task {
            do {
                try await vm.deleteFromCloud()
                NotificationCenter.default.post(name: .cloudAssetDeleted, object: item.assetID)
                deleteItem(item.id)
            } catch {
                deleteError = error.localizedDescription
            }
            isDeleting = false
        }
    }

    private func deleteFromLibrary(item: PhotoViewerItem) {
        guard !isDeleting, let localIdentifier = item.localPhoto?.id else { return }
        isDeleting = true
        Task {
            do {
                try await PhotosService.deleteFromLibrary(localIdentifier: localIdentifier)
                NotificationCenter.default.post(name: .localPhotoDeleted, object: localIdentifier)
                deleteItem(item.id)
            } catch {
                // 用户在系统确认框里点了取消（PHPhotosErrorDomain 3072）不算失败，不弹错误。
                let ns = error as NSError
                if !(ns.domain == "PHPhotosErrorDomain" && ns.code == 3072) {
                    deleteError = error.localizedDescription
                }
            }
            isDeleting = false
        }
    }
}

// MARK: - 白色相册风格工具条

private struct ViewerChrome: View {
    let item: PhotoViewerItem
    let items: [PhotoViewerItem]
    let index: Int
    @ObservedObject var vm: DetailViewModel
    let store: ViewerViewModelStore
    let baseURL: String
    let token: String?
    @Binding var isLivePlaying: Bool
    @Binding var isVideoPlaying: Bool
    @Binding var showsInfo: Bool
    @Binding var showsDelete: Bool
    @Binding var showsDownloads: Bool
    let favorites: Set<String>
    let isDeleting: Bool
    /// 当前条目是否可删除（对方设备上传的云照片只读：可查看/下载，不显示删除按钮）。
    let canDelete: Bool
    let onDismiss: () -> Void
    let onSelect: (String) -> Void
    let onToggleFavorite: (String) -> Void

    private static let sameYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        return f
    }()
    private static let otherYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日"
        return f
    }()
    private static let subtitleFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "EEEE HH:mm"
        return f
    }()

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                topBlock
                Spacer(minLength: 0)
                bottomChrome
            }

            if item.isVideo, !isVideoPlaying, vm.videoPlayer != nil {
                Button {
                    vm.playVideoPreview()
                    isVideoPlaying = true
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 64, height: 64)
                        .background(Circle().fill(Color.black.opacity(0.45)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放视频")
            }
        }
    }

    // MARK: 顶部区域（白底）：返回/标题/更多 + 媒体类型胶囊行，全部位于照片上方

    /// 顶部控制区：整块白底铺在照片之上，保证胶囊行永远落在白色区域、不压在照片上。
    private var topBlock: some View {
        VStack(spacing: 0) {
            topHeader
            subHeader
        }
        .frame(maxWidth: .infinity)
        .background(Color.white)
    }

    // MARK: 顶部：返回 + 标题胶囊 + 更多

    private var topHeader: some View {
        HStack(spacing: 8) {
            Button(action: onDismiss) {
                circleChrome {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.black)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")

            Spacer(minLength: 6)

            titlePill

            Spacer(minLength: 6)

            Menu {
                Button { showsInfo = true } label: {
                    Label("文件信息", systemImage: "info.circle")
                }
                if !vm.isLocalOnly {
                    Button {
                        Task { await vm.downloadOriginal() }
                    } label: {
                        Label(vm.isVideo ? "下载原视频" : "下载原图", systemImage: "arrow.down.to.line")
                    }
                }
                Button { showsDownloads = true } label: {
                    Label("下载队列", systemImage: "arrow.down.to.line")
                }
            } label: {
                circleChrome {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.black)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更多")
        }
        .padding(.horizontal, 16)
        .padding(.top, ScreenInsets.top)
        .frame(height: ScreenInsets.top + 50)
        .contentShape(Rectangle())
    }

    private var titlePill: some View {
        let date = vm.creationDate ?? item.creationDate
        let title = vm.placeName ?? dateTitle(date)
        let subtitle = dateSubtitle(date)
        return VStack(spacing: 1) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.black)
                .lineLimit(1)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.black.opacity(0.82))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 20)
        .frame(minWidth: 170, minHeight: 50)
        .background(
            Capsule()
                .fill(Color.white)
                .shadow(color: .black.opacity(0.08), radius: 10, x: 0, y: 2)
        )
        .overlay(Capsule().strokeBorder(Color.black.opacity(0.07), lineWidth: 1))
        .frame(maxWidth: 250)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(subtitle.map { "\(title)，\($0)" } ?? title)
    }

    private func dateTitle(_ date: Date?) -> String {
        guard let date else { return "照片" }
        let cal = Calendar.current
        if cal.component(.year, from: date) == cal.component(.year, from: Date()) {
            return Self.sameYearFormatter.string(from: date)
        }
        return Self.otherYearFormatter.string(from: date)
    }

    private func dateSubtitle(_ date: Date?) -> String? {
        guard let date else { return nil }
        return Self.subtitleFormatter.string(from: date)
    }

    // MARK: 次级行：媒体类型胶囊 + 详情胶囊（白底上、照片上方）

    private var subHeader: some View {
        HStack {
            Button { mediaPillAction() } label: {
                HStack(spacing: 4) {
                    Image(systemName: mediaSymbol)
                        .font(.system(size: 13, weight: .medium))
                    Text(mediaTitle)
                        .font(.system(size: 13.5, weight: .medium))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Color.black.opacity(0.55))
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(
                    Capsule().fill(Color(uiColor: .secondarySystemBackground))
                )
                .overlay(Capsule().strokeBorder(Color.black.opacity(0.1), lineWidth: 0.8))
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(mediaTitle)

            Spacer()

            Button { showsInfo = true } label: {
                HStack(spacing: 3) {
                    Image(systemName: "photo")
                        .font(.system(size: 13, weight: .medium))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Color.black.opacity(0.55))
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(
                    Capsule().fill(Color(uiColor: .secondarySystemBackground))
                )
                .overlay(Capsule().strokeBorder(Color.black.opacity(0.1), lineWidth: 0.8))
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("文件信息")
        }
        .padding(.horizontal, 16)
        .padding(.top, 9)
    }

    private var mediaSymbol: String {
        if item.isVideo { return "video" }
        if item.isLive { return "livephoto" }
        return "photo"
    }

    private var mediaTitle: String {
        if item.isVideo { return "视频" }
        if item.isLive { return "实况" }
        return "照片"
    }

    private func mediaPillAction() {
        if item.isVideo {
            guard vm.videoPlayer != nil else { return }
            if isVideoPlaying {
                vm.pauseVideoPlayback()
            } else {
                vm.playVideoPreview()
            }
            isVideoPlaying.toggle()
        } else if item.isLive {
            guard vm.livePhoto != nil else { return }
            isLivePlaying.toggle()
        } else {
            showsInfo = true
        }
    }

    // MARK: 底部：胶片条 + 悬浮工具栏

    private var bottomChrome: some View {
        VStack(spacing: 0) {
            if items.count > 1 {
                filmstrip
                    .padding(.bottom, 19)
            } else {
                Spacer().frame(height: 31 + 19)
            }
            toolbar
        }
        .padding(.top, 10)
        .padding(.bottom, max(14, ScreenInsets.bottom - 6))
        .frame(maxWidth: .infinity)
        .background(Color.white)
    }

    private var filmstrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 3) {
                    ForEach(items) { candidate in
                        let selected = candidate.id == item.id
                        FilmstripThumb(item: candidate, isSelected: selected, store: store, baseURL: baseURL, token: token)
                            .padding(.horizontal, selected ? 13 : 0)
                            .id(candidate.id)
                            .onTapGesture { onSelect(candidate.id) }
                    }
                }
                .frame(height: 31)
            }
            .frame(height: 31)
            .onAppear {
                proxy.scrollTo(item.id, anchor: .center)
            }
            .onChange(of: index) { _ in
                withAnimation(.easeInOut(duration: 0.18)) {
                    proxy.scrollTo(item.id, anchor: .center)
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            shareControl
            Spacer(minLength: 8)
            HStack(spacing: 0) {
                favoriteButton
                infoButton
                toolsMenu
            }
            .frame(width: 166, height: 50)
            .background(
                Capsule()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.07), radius: 10, x: 0, y: 2)
            )
            .overlay(Capsule().strokeBorder(Color.black.opacity(0.08), lineWidth: 1))
            Spacer(minLength: 8)
            if canDelete {
                Button { showsDelete = true } label: {
                    circleChrome {
                        Image(systemName: "trash")
                            .font(.system(size: 20, weight: .regular))
                            .foregroundStyle(.black)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isDeleting)
                .accessibilityLabel("删除")
            }
        }
        .padding(.horizontal, 28)
    }

    @ViewBuilder
    private var shareControl: some View {
        if let image = vm.previewImage {
            ShareLink(
                item: Image(uiImage: image),
                preview: SharePreview("照片", image: Image(uiImage: image))
            ) {
                circleChrome {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(.black)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("分享")
        } else {
            Button {} label: {
                circleChrome {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(.black)
                }
            }
            .buttonStyle(.plain)
            .disabled(true)
            .opacity(0.35)
            .accessibilityLabel("分享")
        }
    }

    private var favoriteButton: some View {
        let isFavorite = favorites.contains(item.id)
        return Button { onToggleFavorite(item.id) } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(isFavorite ? Color.red : Color.black)
                .frame(width: 55, height: 50)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")
    }

    private var infoButton: some View {
        Button { showsInfo = true } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(.black)
                .frame(width: 55, height: 50)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("文件信息")
    }

    private var toolsMenu: some View {
        Menu {
            if !vm.isLocalOnly {
                Button {
                    Task { await vm.downloadOriginal() }
                } label: {
                    Label(vm.isVideo ? "下载原视频（保留拍摄信息）" : "下载原图（保留 Live + EXIF）",
                          systemImage: "arrow.down.to.line")
                }
            }
            Button { showsInfo = true } label: {
                Label("文件信息", systemImage: "info.circle")
            }
            Button { showsDownloads = true } label: {
                Label("下载队列", systemImage: "arrow.down.to.line")
            }
        } label: {
            Group {
                if vm.isDownloading {
                    ProgressView().tint(.black)
                } else {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 21, weight: .regular))
                        .foregroundStyle(.black)
                }
            }
            .frame(width: 55, height: 50)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("更多操作")
    }

    private func circleChrome<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(width: 50, height: 50)
            .background(
                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.07), radius: 10, x: 0, y: 2)
            )
            .overlay(Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 1))
            .contentShape(Circle())
    }
}

// MARK: - 胶片条缩略图

private struct FilmstripThumb: View {
    let item: PhotoViewerItem
    let isSelected: Bool
    let store: ViewerViewModelStore
    let baseURL: String
    let token: String?
    @State private var image: UIImage?
    @State private var remoteImage: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if let remote = store.existingPreviewImage(for: item) {
                // 本机原片已删除的云端照片：复用当前/相邻页从云端下载的预览，不再显示空白格。
                Image(uiImage: remote)
                    .resizable()
                    .scaledToFill()
            } else if let remoteImage {
                Image(uiImage: remoteImage)
                    .resizable()
                    .scaledToFill()
            } else {
                Color(uiColor: .secondarySystemFill)
                    .overlay(
                        Image(systemName: "photo")
                            .font(.system(size: 10))
                            .foregroundStyle(Color(uiColor: .systemGray))
                    )
            }
        }
        .frame(width: isSelected ? 31 : 21, height: 31)
        .clipShape(RoundedRectangle(cornerRadius: isSelected ? 8 : 5, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: item.id) { await load() }
        .accessibilityLabel(isSelected ? "当前照片" : "切换到该照片")
    }

    @MainActor
    private func load() async {
        if image == nil, let localID = item.localPhoto?.id {
            image = await ThumbnailLoader.load(
                localIdentifier: localID,
                target: CGSize(width: 160, height: 160),
                contentMode: .aspectFill
            )
        }
        // 本机原片已删：取云端缩略图（缓存）填充胶片条，不再留空白格。
        if image == nil, let assetID = item.assetID {
            remoteImage = await CloudThumbnailLoader.shared.thumbnail(
                assetID: assetID, baseURL: baseURL, token: token
            )
        }
    }
}

// MARK: - UIKit 分页容器（系统 UIScrollView 分页，最稳的左右滑动手感）

private struct PagingPhotoScroller: UIViewControllerRepresentable {
    let items: [PhotoViewerItem]
    let store: ViewerViewModelStore
    @Binding var pageIndex: Int
    @Binding var isLivePlaying: Bool
    @Binding var isVideoPlaying: Bool
    let onPageChange: (Int) -> Void
    let onTapMedia: () -> Void
    let onDismiss: () -> Void

    func makeUIViewController(context: Context) -> PhotoPagingController {
        PhotoPagingController(
            items: items,
            store: store,
            initialIndex: pageIndex,
            isLivePlaying: $isLivePlaying,
            isVideoPlaying: $isVideoPlaying,
            onPageChange: onPageChange,
            onTapMedia: onTapMedia,
            onDismiss: onDismiss
        )
    }

    func updateUIViewController(_ controller: PhotoPagingController, context: Context) {
        controller.onPageChange = onPageChange
        controller.onTapMedia = onTapMedia
        controller.onDismiss = onDismiss
        controller.isLivePlaying = $isLivePlaying
        controller.isVideoPlaying = $isVideoPlaying
        if !controller.isUserInteracting, controller.currentPageIndex != pageIndex {
            controller.go(to: pageIndex)
        }
    }
}

/// 横向分页：只挂当前页 ±1 三个 UIHostingController（预加载邻居，内存恒定），其余页移除。
/// 单击媒体区域（非工具条按钮）交给外层切换「相册工具条 / 黑底沉浸」。
@MainActor
private final class PhotoPagingController: UIViewController, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    private let items: [PhotoViewerItem]
    private let store: ViewerViewModelStore
    private var currentPage: Int
    var isLivePlaying: Binding<Bool>
    var isVideoPlaying: Binding<Bool>
    var onPageChange: ((Int) -> Void)?
    var onTapMedia: (() -> Void)?
    var onDismiss: (() -> Void)?

    private let scrollView = UIScrollView()
    private var pages: [Int: UIHostingController<PhotoViewerPage>] = [:]
    private var didSetupScroll = false

    var currentPageIndex: Int { currentPage }
    var isUserInteracting: Bool {
        scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating
    }

    init(
        items: [PhotoViewerItem],
        store: ViewerViewModelStore,
        initialIndex: Int,
        isLivePlaying: Binding<Bool>,
        isVideoPlaying: Binding<Bool>,
        onPageChange: @escaping (Int) -> Void,
        onTapMedia: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.items = items
        self.store = store
        self.currentPage = max(0, min(max(0, items.count - 1), initialIndex))
        self.isLivePlaying = isLivePlaying
        self.isVideoPlaying = isVideoPlaying
        self.onPageChange = onPageChange
        self.onTapMedia = onTapMedia
        self.onDismiss = onDismiss
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isOpaque = false
        scrollView.backgroundColor = .clear
        scrollView.isOpaque = false
        scrollView.isPagingEnabled = true
        scrollView.bounces = true
        scrollView.alwaysBounceHorizontal = items.count > 1
        scrollView.alwaysBounceVertical = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.isDirectionalLockEnabled = true
        scrollView.delegate = self
        view.addSubview(scrollView)

        // 单击媒体切换工具条 / 沉浸；cancelsTouchesInView=false 不干扰横向 pan 与子视图。
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        tap.numberOfTapsRequired = 1
        tap.cancelsTouchesInView = false
        tap.delegate = self
        scrollView.addGestureRecognizer(tap)

        // 向下滑动返回相册网格（与横向分页、单击切 chrome 并存）。
        let swipeDown = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipeDown))
        swipeDown.direction = .down
        swipeDown.cancelsTouchesInView = false
        swipeDown.delegate = self
        scrollView.addGestureRecognizer(swipeDown)
    }

    @objc private func handleTap() {
        onTapMedia?()
    }

    @objc private func handleSwipeDown() {
        onDismiss?()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    func go(to page: Int) {
        guard page >= 0, page < items.count, page != currentPage else { return }
        currentPage = page
        let width = view.bounds.width
        if width > 0 {
            scrollView.setContentOffset(CGPoint(x: CGFloat(page) * width, y: 0), animated: true)
        }
        ensurePages(around: page)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        scrollView.frame = view.bounds
        let content = CGSize(width: size.width * CGFloat(max(1, items.count)), height: size.height)
        if scrollView.contentSize != content {
            scrollView.contentSize = content
        }
        for (i, host) in pages {
            host.view.frame = CGRect(x: CGFloat(i) * size.width, y: 0, width: size.width, height: size.height)
        }
        if !didSetupScroll {
            didSetupScroll = true
            scrollView.setContentOffset(CGPoint(x: CGFloat(currentPage) * size.width, y: 0), animated: false)
            ensurePages(around: currentPage)
        } else if !isUserInteracting {
            let expected = CGFloat(currentPage) * size.width
            if abs(scrollView.contentOffset.x - expected) > 1 {
                scrollView.setContentOffset(CGPoint(x: expected, y: 0), animated: false)
            }
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let width = scrollView.bounds.width
        guard width > 0, !items.isEmpty else { return }
        let page = max(0, min(items.count - 1, Int(round(scrollView.contentOffset.x / width))))
        guard page != currentPage else { return }
        currentPage = page
        onPageChange?(page)
        ensurePages(around: page)
    }

    /// 只保留 page±1 三页：滑到新页时补建新邻居、移除远处旧页（触发其 onDisappear 停止播放并释放 VM）。
    private func ensurePages(around page: Int) {
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        var wanted = Set<Int>()
        for i in (page - 1)...(page + 1) where i >= 0 && i < items.count {
            wanted.insert(i)
        }
        for (i, host) in pages where !wanted.contains(i) {
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
            pages[i] = nil
            store.evict(items[i].id)
        }
        for i in wanted where pages[i] == nil {
            let vm = store.vm(for: items[i])
            let root = PhotoViewerPage(
                item: items[i],
                vm: vm,
                isLivePlaying: isLivePlaying,
                isVideoPlaying: isVideoPlaying
            )
            let host = UIHostingController(rootView: root)
            host.view.backgroundColor = .clear
            host.view.isOpaque = false
            host.view.frame = CGRect(x: CGFloat(i) * size.width, y: 0, width: size.width, height: size.height)
            addChild(host)
            scrollView.addSubview(host.view)
            host.didMove(toParent: self)
            pages[i] = host
        }
    }
}

// MARK: - 全屏单页（一张照片 / 一段实况 / 一个视频）

private struct PhotoViewerPage: View {
    let item: PhotoViewerItem
    @ObservedObject var vm: DetailViewModel
    @Binding var isLivePlaying: Bool
    @Binding var isVideoPlaying: Bool

    var body: some View {
        ZStack {
            Color.clear
            media
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .task(id: item.id) { await vm.loadIfNeeded() }
        .onDisappear {
            // 滑走/移除后停止播放，避免后台继续出声。
            vm.pauseVideoPlayback()
            isVideoPlaying = false
            isLivePlaying = false
        }
    }

    @ViewBuilder
    private var media: some View {
        if vm.isVideo, let player = vm.videoPlayer {
            PlayerLayerView(player: player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let livePhoto = vm.livePhoto {
            LivePhotoView(livePhoto: livePhoto, isPlaying: $isLivePlaying)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let preview = vm.previewImage {
            Image(uiImage: preview)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("照片大图")
        } else if vm.isLoading {
            ProgressView()
                .tint(Color(uiColor: .systemGray))
                .scaleEffect(1.2)
        } else {
            VStack(spacing: 10) {
                Image(systemName: vm.isVideo ? "video" : "photo")
                    .font(.system(size: 44))
                    .foregroundStyle(Color(uiColor: .systemGray))
                Text(vm.errorMessage ?? "无法加载这张照片")
                    .font(.footnote)
                    .foregroundStyle(Color(uiColor: .systemGray))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
        }
    }
}

/// 无原生控制条的视频播放层：在相册风格看图里统一由工具条/中央播放按钮控制。
private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.backgroundColor = .clear
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    final class PlayerContainerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

// MARK: - 文件信息面板（原详情页主体收进底部 sheet）

/// 完整零丢失校验 / EXIF / 资源清单 / 下载原图，按需从底部展开，不再占用看图空间。
struct AssetInfoSheet: View {
    @ObservedObject var vm: DetailViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    integrityCard
                    exifPanel
                    resourceList
                    actionBar
                }
                .padding(16)
            }
            .background(DSColor.background)
            .navigationTitle("文件信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var integrityCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: vm.integrity.allPassed ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(vm.integrity.allPassed ? DSColor.success : DSColor.danger)
                Text(vm.integrity.allPassed ? "零丢失校验通过" : "尚未通过零丢失校验")
                    .font(.headline)
                    .foregroundStyle(vm.integrity.allPassed ? DSColor.success : DSColor.danger)
            }
            checkRow(.livePair, vm.isVideo ? "video" : "livephoto",
                     vm.isVideo ? "视频原始字节（MOV/MP4 未重编码）" : "实况配对（HEIC+MOV 编号一致）")
            checkRow(.exif, "info.circle",
                     vm.isVideo ? "拍摄时间与 QuickTime 元数据一致" : "EXIF / MakerNote 逐字段一致")
            checkRow(.originalBytes, "arrow.down.to.line", "原始字节 SHA-256 一致（未重编码）")
        }
        .padding(16)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func checkRow(_ item: IntegrityCheck.Item, _ symbol: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(DSColor.fg2)
            Text(text).font(.callout).foregroundStyle(DSColor.fg)
            Spacer()
            Image(systemName: vm.integrity.passed(item) ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(vm.integrity.passed(item) ? DSColor.success : DSColor.danger)
        }
        .frame(minHeight: 44)
        .accessibilityLabel("\(text)，\(vm.integrity.passed(item) ? "校验通过" : "未通过")")
    }

    private var exifPanel: some View {
        DisclosureGroup("EXIF 信息") {
            if let asset = vm.asset {
                LabeledContent("拍摄时间", value: asset.creationDate?.formatted(date: .complete, time: .standard) ?? "无")
                LabeledContent("地点", value: asset.location == nil ? "无" : "已记录")
                LabeledContent("格式", value: vm.isVideo ? "MOV/MP4（视频）"
                               : (asset.isLive ? "HEIC + MOV（实况）" : "HEIC/JPG"))
                LabeledContent("配对编号", value: vm.isVideo ? "不适用（独立视频）" : (asset.contentIdentifier ?? "无"))
                LabeledContent(vm.isVideo ? "原始字节摘要" : "原图摘要",
                               value: String((asset.sha256 ?? "无").prefix(16)))
                    .font(.system(.footnote, design: .monospaced))
            } else {
                Text("无 EXIF 信息").foregroundStyle(DSColor.fg2)
            }
        }
        .padding(16)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private var resourceList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("资源清单").font(.headline).foregroundStyle(DSColor.fg)
            if vm.missingPairedVideo {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DSColor.danger)
                    Text("缺少配套视频，不保证还原为实况（AC-11）")
                        .font(.caption).foregroundStyle(DSColor.danger)
                }
            }
            ForEach(vm.requiredResources) { r in
                ResourceRow(resource: r) { Task { await vm.retry(resource: r) } }
            }
            ForEach(vm.optionalResources) { r in
                ResourceRow(resource: r) { Task { await vm.retry(resource: r) } }
            }
        }
        .padding(16)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private var actionBar: some View {
        VStack(spacing: 8) {
            Button {
                Task { await vm.downloadOriginal() }
            } label: {
                HStack {
                    if vm.isDownloading { ProgressView().tint(DSColor.accentOn) }
                    Label(vm.isVideo ? "下载原视频（保留拍摄信息）" : "下载原图（保留 Live + EXIF）",
                          systemImage: "arrow.down.to.line")
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(vm.isDownloading)
            if let message = vm.downloadMessage {
                Text(message).font(.caption).foregroundStyle(DSColor.fg2)
            }
            Text(vm.isVideo
                 ? "视频按原始字节还原，不重编码；编辑态不还原（AC-07）。"
                 : "编辑过的实况只还原原片，不还原编辑历史（AC-07）。")
                .font(.caption2).foregroundStyle(DSColor.fg2)
        }
    }
}

// MARK: - 安全区（全屏看图整体忽略安全区后，顶栏/底栏自行避让）

@MainActor
private enum ScreenInsets {
    private static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
    }
    static var top: CGFloat { keyWindow?.safeAreaInsets.top ?? 47 }
    static var bottom: CGFloat { keyWindow?.safeAreaInsets.bottom ?? 34 }
}
