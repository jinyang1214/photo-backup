import SwiftUI
import Photos
import AVKit
import UIKit

/// P4 全屏看图：黑底全屏展示当前照片 / 实况 / 视频，**左右滑动统一由本页手势层接管**（不再依赖
/// TabView 分页手势 —— 内嵌的 PHLivePhotoView / VideoPlayer 会吞掉系统 pan，导致"有的能滑有的不能"）。
/// 零丢失校验、EXIF、资源清单与下载原图收进底部「文件信息」面板，不再占据页面主体。
struct PhotoDetailPager: View {
    let ids: [String]
    let baseURL: String

    @Environment(\.dismiss) private var dismiss
    @State private var index: Int
    @State private var dragOffset: CGFloat = 0
    @State private var isDragging = false
    @State private var showsDownloads = false
    @StateObject private var downloadVM: DownloadQueueViewModel

    @MainActor
    init(ids: [String], initialID: String, baseURL: String) {
        // 保证选中项在列表里，去重并保持原有顺序（ForEach 的 id 必须唯一）。
        var resolved = ids
        if !resolved.contains(initialID) { resolved.insert(initialID, at: 0) }
        var seen = Set<String>()
        resolved = resolved.filter { seen.insert($0).inserted }

        self.ids = resolved
        self.baseURL = baseURL
        _index = State(initialValue: resolved.firstIndex(of: initialID) ?? 0)
        _downloadVM = StateObject(wrappedValue: DownloadQueueViewModel(baseURL: baseURL))
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let height = geo.size.height
            ZStack {
                Color.black

                // 只渲染当前页与左右相邻页（预加载邻居，滑动时秒切，内存只占 3 页）。
                ForEach(windowIndices, id: \.self) { i in
                    PhotoViewerPage(
                        assetID: ids[i],
                        baseURL: baseURL,
                        onDragChanged: { onDragChanged($0) },
                        onDragEnded: { onDragEnded($0, predicted: $1, width: width) }
                    )
                    .frame(width: width, height: height)
                    .clipped()
                    .offset(x: pageOffset(i, width: width))
                    .zIndex(i == index ? 1 : 0)
                }
            }
            .frame(width: width, height: height)
            .clipped()
            .overlay(alignment: .top) {
                topBar
                    .padding(.top, ScreenInsets.top)
            }
        }
        .ignoresSafeArea()
        .background(Color.black)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showsDownloads) {
            DownloadQueueView(vm: downloadVM)
        }
    }

    // MARK: - 分页计算

    private var windowIndices: [Int] {
        guard !ids.isEmpty else { return [] }
        let lower = max(0, index - 1)
        let upper = min(ids.count - 1, index + 1)
        return Array(lower...upper)
    }

    private func pageOffset(_ i: Int, width: CGFloat) -> CGFloat {
        CGFloat(i - index) * width + dragOffset
    }

    // MARK: - 统一左右滑动手势（所有媒体类型一致）

    private func onDragChanged(_ translation: CGSize) {
        if isDragging {
            dragOffset = resisted(translation.width)
            return
        }
        // 只接横向滑动（纵向拖动不响应），起点超过 6pt 才进入拖动。
        guard abs(translation.width) > abs(translation.height), abs(translation.width) > 6 else { return }
        isDragging = true
        dragOffset = resisted(translation.width)
    }

    private func onDragEnded(_ translation: CGSize, predicted: CGFloat, width: CGFloat) {
        guard isDragging else { return }
        isDragging = false
        var target = index
        if (translation.width < -width * 0.2 || predicted < -width * 0.45), index < ids.count - 1 {
            target = index + 1
        } else if (translation.width > width * 0.2 || predicted > width * 0.45), index > 0 {
            target = index - 1
        }
        withAnimation(.interactiveSpring(response: 0.34, dampingFraction: 0.86)) {
            index = target
            dragOffset = 0
        }
    }

    /// 首尾页越界：橡皮筋阻尼。
    private func resisted(_ dx: CGFloat) -> CGFloat {
        if (index == 0 && dx > 0) || (index == ids.count - 1 && dx < 0) {
            return dx * 0.2
        }
        return dx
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

            if ids.count > 1 {
                Text("\(index + 1) / \(ids.count)")
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.9))
                    .accessibilityLabel("第 \(index + 1) 张，共 \(ids.count) 张")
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

// MARK: - 全屏单页（一张照片 / 一段实况 / 一个视频）

private struct PhotoViewerPage: View {
    let assetID: String
    let onDragChanged: (CGSize) -> Void
    let onDragEnded: (CGSize, CGFloat) -> Void

    @StateObject private var vm: DetailViewModel
    @State private var isPlaying = false
    @State private var isVideoPlaying = false
    @State private var showInfo = false

    @MainActor
    init(
        assetID: String,
        baseURL: String,
        onDragChanged: @escaping (CGSize) -> Void,
        onDragEnded: @escaping (CGSize, CGFloat) -> Void
    ) {
        self.assetID = assetID
        self.onDragChanged = onDragChanged
        self.onDragEnded = onDragEnded
        _vm = StateObject(wrappedValue: DetailViewModel(assetID: assetID, baseURL: baseURL))
    }

    var body: some View {
        ZStack {
            Color.black
            media

            // 统一滑动层：盖在媒体上、位于底栏之下。所有媒体（照片/实况/视频）都走同一套左右滑动，
            // 不因内嵌 UIKit 视图（PHLivePhotoView / VideoPlayer）吞手势而出现"有的能滑有的不能"。
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { onDragChanged($0.translation) }
                        .onEnded { onDragEnded($0.translation, $0.predictedEndTranslation.width) }
                )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .task(id: assetID) { await vm.loadIfNeeded() }
        .onDisappear {
            // 滑走/关闭后停止播放，避免后台继续出声。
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

    // MARK: - 底部紧凑信息条（一行，点「文件信息」展开完整面板）

    private var bottomBar: some View {
        HStack(spacing: 10) {
            StatusBadge(state: vm.state, size: 15)

            VStack(alignment: .leading, spacing: 1) {
                Text(barTitle)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let date = vm.asset?.creationDate {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            // 滑动层盖住了实况/视频的原生触控：播放/暂停统一由底栏按钮控制。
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

            Button { showInfo = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: "info.circle")
                    Text("文件信息")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(.white.opacity(0.16), in: Capsule())
            }
            .accessibilityLabel("文件信息")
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
                .font(.system(size: 26))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
        }
        .accessibilityLabel(label)
    }

    private var barTitle: String {
        guard let asset = vm.asset else { return vm.isLoading ? "加载中…" : "照片" }
        let kind = vm.isVideo ? "视频" : (asset.isLive ? "实况照片" : "照片")
        return "\(kind) · \(vm.state.label)"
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
