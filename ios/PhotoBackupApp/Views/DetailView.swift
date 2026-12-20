import SwiftUI
import Photos
import AVKit

/// P4 全屏看图：黑底全屏展示当前照片/实况/视频，左右滑动切换上一张 / 下一张；
/// 零丢失校验、EXIF、资源清单与下载原图收进底部「文件信息」面板，不再占据页面主体。
struct PhotoDetailPager: View {
    let ids: [String]
    let initialID: String
    let baseURL: String

    @Environment(\.dismiss) private var dismiss
    @State private var currentID: String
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
        self.initialID = initialID
        self.baseURL = baseURL
        _currentID = State(initialValue: initialID)
        _downloadVM = StateObject(wrappedValue: DownloadQueueViewModel(baseURL: baseURL))
    }

    private var currentIndex: Int {
        ids.firstIndex(of: currentID) ?? 0
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $currentID) {
                ForEach(ids, id: \.self) { id in
                    PhotoViewerPage(assetID: id, baseURL: baseURL)
                        .tag(id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                Spacer()
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showsDownloads) {
            DownloadQueueView(vm: downloadVM)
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

            if ids.count > 1 {
                Text("\(currentIndex + 1) / \(ids.count)")
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.9))
                    .accessibilityLabel("第 \(currentIndex + 1) 张，共 \(ids.count) 张")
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
    @StateObject private var vm: DetailViewModel
    @State private var isPlaying = false
    @State private var showInfo = false

    @MainActor
    init(assetID: String, baseURL: String) {
        self.assetID = assetID
        _vm = StateObject(wrappedValue: DetailViewModel(assetID: assetID, baseURL: baseURL))
    }

    var body: some View {
        ZStack {
            Color.black
            media
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: assetID) { await vm.loadIfNeeded() }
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

            if vm.livePhoto != nil {
                Button { isPlaying.toggle() } label: {
                    Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel(isPlaying ? "暂停实况" : "播放实况")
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
        .padding(.bottom, 6)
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
