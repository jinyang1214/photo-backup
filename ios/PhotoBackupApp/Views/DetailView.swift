import SwiftUI
import Photos

/// P4 照片详情（信任核心）：大图 + 校验三要素 + EXIF + 资源级清单 + 下载原图。
struct DetailView: View {
    @StateObject var vm: DetailViewModel
    @State private var isPlaying = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                heroSection
                integrityCard
                exifPanel
                resourceList
                actionBar
            }
            .padding(16)
        }
        .background(DSColor.background)
        .navigationTitle("详情")
        .navigationBarTitleDisplayMode(.inline)
        .task { await vm.load() }
    }

    private var heroSection: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if vm.isVideo, let player = vm.videoPlayer {
                    VideoPreviewView(player: player)
                } else if let livePhoto = vm.livePhoto {
                    LivePhotoView(livePhoto: livePhoto, isPlaying: $isPlaying)
                } else if let preview = vm.previewImage {
                    // 静态照片大图：列表里是小缩略图，点进来才显示大图。
                    ZStack {
                        DSColor.placeholder
                        Image(uiImage: preview)
                            .resizable()
                            .scaledToFit()
                    }
                    .accessibilityLabel("照片大图")
                } else if vm.isLoading {
                    DSColor.placeholder.overlay(ProgressView())
                } else {
                    DSColor.placeholder
                        .overlay(Image(systemName: vm.isVideo ? "video" : "photo")
                            .font(.system(size: 40)).foregroundStyle(DSColor.fg2))
                }
            }
            .aspectRatio(4/3, contentMode: .fill)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            if let asset = vm.asset {
                VStack(alignment: .trailing, spacing: 8) {
                    StatusBadge(state: vm.state, size: 20)
                        .padding(8)
                        .background(DSColor.background.opacity(0.7), in: Circle())
                        .accessibilityLabel(asset.isLive ? "实况照片，\(vm.state.label)"
                                            : (vm.isVideo ? "视频，\(vm.state.label)" : "照片，\(vm.state.label)"))
                    if asset.isLive {
                        Button {
                            isPlaying.toggle()
                        } label: {
                            Image(systemName: "playpause.circle.fill")
                                .font(.system(size: 24))
                                .foregroundStyle(.white)
                        }
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("播放或暂停实况")
                    }
                }
                .padding(8)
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
