import SwiftUI
import Photos
import AVKit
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
    }

    /// 仅本机的照片/视频（尚未备份到云空间）。
    init(local: LocalPhoto) {
        self.id = local.id
        self.assetID = nil
        self.localPhoto = local
        self.creationDate = local.creationDate
        self.isLive = local.isLive
        self.isVideo = local.isVideo
    }
}

// MARK: - 全屏看图

/// P4 全屏看图：黑底全屏展示当前照片/实况/视频，左右滑动切换上一张 / 下一张，可删除照片。
/// 分页用 UIKit `UIScrollView(isPagingEnabled)` 承载 —— 系统级 pan 手势，所有页（照片/长截图/实况/视频）
/// 手感完全一致，不会被内嵌的 PHLivePhotoView / VideoPlayer 吞掉，也不会出现"有的能滑有的不能"。
/// 零丢失校验、EXIF、资源清单与下载原图收进底部「文件信息」面板，不再占据页面主体。
struct PhotoDetailPager: View {
    let baseURL: String

    @Environment(\.dismiss) private var dismiss
    @State private var items: [PhotoViewerItem]
    @State private var index: Int
    @State private var showsDownloads = false
    @StateObject private var downloadVM: DownloadQueueViewModel

    @MainActor
    init(items: [PhotoViewerItem], initialID: String, baseURL: String) {
        // 去重并保持原有顺序（id 必须唯一）；起始页取被点中的那张。
        var seen = Set<String>()
        let resolved = items.filter { seen.insert($0.id).inserted }
        self.baseURL = baseURL
        _items = State(initialValue: resolved)
        _index = State(initialValue: max(0, resolved.firstIndex(where: { $0.id == initialID }) ?? 0))
        _downloadVM = StateObject(wrappedValue: DownloadQueueViewModel(baseURL: baseURL))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if items.isEmpty {
                Color.black.ignoresSafeArea().onAppear { dismiss() }
            } else {
                PagingPhotoScroller(
                    items: items,
                    baseURL: baseURL,
                    pageIndex: $index,
                    onDelete: { deleteItem($0) }
                )
                // 删除后条目集合变化 → 以 id 列表为身份重建分页器，页数与起始页对齐。
                .id(items.map(\.id).joined(separator: "|"))
                .ignoresSafeArea()
            }

            VStack(spacing: 0) {
                topBar
                    .padding(.top, ScreenInsets.top)
                Spacer()
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showsDownloads) {
            DownloadQueueView(vm: downloadVM)
        }
    }

    /// 删除成功后移除该页；删空则关闭看图。
    private func deleteItem(_ id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items.remove(at: i)
        if items.isEmpty {
            dismiss()
        } else {
            index = min(i, items.count - 1)
        }
    }

    // MARK: - 顶部：完成 / 页码 / 下载队列

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Text("完成")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            }
            .accessibilityLabel("完成")

            Spacer()

            if items.count > 1 {
                Text("\(index + 1) / \(items.count)")
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.9))
                    .accessibilityLabel("第 \(index + 1) 张，共 \(items.count) 张")
            }

            Spacer()

            Button { showsDownloads = true } label: {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
            }
            .accessibilityLabel("下载队列")
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 18)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0.6), Color.black.opacity(0)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .top)
        )
    }
}

// MARK: - UIKit 分页容器（系统 UIScrollView 分页，最稳的左右滑动手感）

private struct PagingPhotoScroller: UIViewControllerRepresentable {
    let items: [PhotoViewerItem]
    let baseURL: String
    @Binding var pageIndex: Int
    let onDelete: (String) -> Void

    func makeUIViewController(context: Context) -> PhotoPagingController {
        PhotoPagingController(items: items, baseURL: baseURL, initialIndex: pageIndex, onDelete: onDelete)
    }

    func updateUIViewController(_ controller: PhotoPagingController, context: Context) {
        controller.onDelete = onDelete
        controller.onPageChange = { newIndex in
            if pageIndex != newIndex { pageIndex = newIndex }
        }
    }
}

/// 横向分页：只挂当前页 ±1 三个 UIHostingController（预加载邻居，内存恒定），其余页移除。
private final class PhotoPagingController: UIViewController, UIScrollViewDelegate {
    private var items: [PhotoViewerItem]
    private let baseURL: String
    private var currentPage: Int
    var onDelete: (String) -> Void
    var onPageChange: ((Int) -> Void)?

    private let scrollView = UIScrollView()
    private var pages: [Int: UIHostingController<PhotoViewerPage>] = [:]
    private var didSetupScroll = false

    init(items: [PhotoViewerItem], baseURL: String, initialIndex: Int, onDelete: @escaping (String) -> Void) {
        self.items = items
        self.baseURL = baseURL
        self.currentPage = max(0, min(max(0, items.count - 1), initialIndex))
        self.onDelete = onDelete
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        scrollView.backgroundColor = .black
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
        } else if !scrollView.isTracking, !scrollView.isDragging, !scrollView.isDecelerating {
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

    /// 只保留 page±1 三页：滑到新页时补建新邻居、移除远处旧页（触发其 onDisappear 停止播放）。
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
        }
        for i in wanted where pages[i] == nil {
            let root = PhotoViewerPage(item: items[i], baseURL: baseURL, onDelete: onDelete)
            let host = UIHostingController(rootView: root)
            host.view.backgroundColor = .black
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
    let onDelete: (String) -> Void

    @StateObject private var vm: DetailViewModel
    @State private var isPlaying = false
    @State private var isVideoPlaying = false
    @State private var showInfo = false
    @State private var showDelete = false
    @State private var isDeleting = false
    @State private var deleteError: String?

    @MainActor
    init(item: PhotoViewerItem, baseURL: String, onDelete: @escaping (String) -> Void) {
        self.item = item
        self.onDelete = onDelete
        if let assetID = item.assetID {
            _vm = StateObject(wrappedValue: DetailViewModel(assetID: assetID, baseURL: baseURL))
        } else if let local = item.localPhoto {
            _vm = StateObject(wrappedValue: DetailViewModel(local: local, baseURL: baseURL))
        } else {
            _vm = StateObject(wrappedValue: DetailViewModel(assetID: "", baseURL: baseURL))
        }
    }

    var body: some View {
        ZStack {
            Color.black
            media
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .task(id: item.id) { await vm.loadIfNeeded() }
        .onDisappear {
            // 滑走/移除后停止视频播放，避免后台继续出声。
            vm.pauseVideoPlayback()
            isVideoPlaying = false
            isPlaying = false
        }
        .overlay(alignment: .bottom) { bottomBar }
        .sheet(isPresented: $showInfo) {
            AssetInfoSheet(vm: vm)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .confirmationDialog("删除这张照片？", isPresented: $showDelete, titleVisibility: .visible) {
            if vm.canDeleteFromCloud {
                Button("从云空间删除", role: .destructive) { deleteFromCloud() }
            }
            if item.localPhoto != nil {
                Button("从本机相册删除", role: .destructive) { deleteFromLibrary() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(deleteHint)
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

    @ViewBuilder
    private var media: some View {
        if vm.isVideo, let player = vm.videoPlayer {
            VideoPreviewView(player: player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let livePhoto = vm.livePhoto {
            LivePhotoView(livePhoto: livePhoto, isPlaying: $isPlaying)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let preview = vm.previewImage {
            Image(uiImage: preview)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("照片大图")
        } else if vm.isLoading {
            ProgressView()
                .tint(.white)
                .scaleEffect(1.3)
        } else {
            VStack(spacing: 10) {
                Image(systemName: vm.isVideo ? "video" : "photo")
                    .font(.system(size: 44))
                    .foregroundStyle(.white.opacity(0.5))
                Text(vm.errorMessage ?? "无法加载这张照片")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
        }
    }

    // MARK: - 底部紧凑信息条（一行：状态 + 类型/日期 + 播放 + 删除 + 文件信息）

    private var bottomBar: some View {
        HStack(spacing: 8) {
            StatusBadge(state: vm.state, size: 15)

            VStack(alignment: .leading, spacing: 1) {
                Text(barTitle)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let date = vm.creationDate ?? item.creationDate {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            if vm.livePhoto != nil {
                barIconButton(
                    symbol: isPlaying ? "pause.circle.fill" : "play.circle.fill",
                    label: isPlaying ? "暂停实况" : "播放实况"
                ) {
                    isPlaying.toggle()
                }
            } else if vm.isVideo, vm.videoPlayer != nil {
                barIconButton(
                    symbol: isVideoPlaying ? "pause.circle.fill" : "play.circle.fill",
                    label: isVideoPlaying ? "暂停视频" : "播放视频"
                ) {
                    if isVideoPlaying {
                        vm.pauseVideoPlayback()
                    } else {
                        vm.playVideoPreview()
                    }
                    isVideoPlaying.toggle()
                }
            }

            barIconButton(symbol: "trash", label: "删除") {
                showDelete = true
            }

            if !vm.isLocalOnly {
                Button { showInfo = true } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "info.circle")
                        Text("文件信息")
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .background(.white.opacity(0.16), in: Capsule())
                }
                .accessibilityLabel("文件信息")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
        )
        .padding(.horizontal, 12)
        .padding(.bottom, ScreenInsets.bottom + 6)
    }

    private func barIconButton(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 22))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
        }
        .disabled(isDeleting)
        .accessibilityLabel(label)
    }

    private var barTitle: String {
        if vm.isLocalOnly {
            let kind = vm.isVideo ? "视频" : (vm.localIsLive ? "实况照片" : "照片")
            return "\(kind) · 仅本机"
        }
        guard let asset = vm.asset else { return vm.isLoading ? "加载中…" : "照片" }
        let kind = vm.isVideo ? "视频" : (asset.isLive ? "实况照片" : "照片")
        return "\(kind) · \(vm.state.label)"
    }

    // MARK: - 删除

    private var deleteHint: String {
        if vm.canDeleteFromCloud && item.localPhoto != nil {
            return "「从云空间删除」只删云端备份，iPhone 相册原片保留；「从本机相册删除」只删 iPhone 原片，云端备份保留。"
        }
        if vm.canDeleteFromCloud {
            return "将删除云端备份（原图 / 实况配套视频），删除后不可恢复。"
        }
        return "这张照片还没有备份到云空间，删除会从 iPhone 相册移除原片（系统会再确认一次）。"
    }

    private func deleteFromCloud() {
        guard !isDeleting else { return }
        isDeleting = true
        Task {
            do {
                try await vm.deleteFromCloud()
                NotificationCenter.default.post(name: .cloudAssetDeleted, object: item.assetID)
                onDelete(item.id)
            } catch {
                deleteError = error.localizedDescription
            }
            isDeleting = false
        }
    }

    private func deleteFromLibrary() {
        guard !isDeleting, let localIdentifier = item.localPhoto?.id else { return }
        isDeleting = true
        Task {
            do {
                try await vm.deleteFromLibrary(localIdentifier: localIdentifier)
                NotificationCenter.default.post(name: .localPhotoDeleted, object: localIdentifier)
                onDelete(item.id)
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
