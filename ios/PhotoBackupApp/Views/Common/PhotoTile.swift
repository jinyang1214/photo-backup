import SwiftUI
import Photos
import UIKit

/// 照片网格统一规格：固定 3 列一排、每格严格 1:1 正方形、封面居中裁切。
/// 边长由屏宽写死为 fixed 列宽 —— 不用 adaptive / aspectRatio（在 LazyVGrid 里高度提案为空时
/// 会被图片自身横竖比例撑开，出现大小不一、横竖混排）。
enum PhotoGridSpec {
    static let columnCount = 3
    static let spacing: CGFloat = 2
    /// 网格外围左右各留的边距。
    static let padding: CGFloat = 2

    /// 单元格边长 = (容器宽度 - 左右边距 - 列间距) / 3，向下取整。
    /// 宽度由 GeometryReader 实测传入，不用 UIScreen.main.bounds（iOS 26+ 该 API 不稳定，
    /// 可能返回 0 或半宽，导致网格按错误边长布局、卡片变小甚至互相重叠）。
    static func side(for width: CGFloat) -> CGFloat {
        let usable = width - padding * 2 - spacing * CGFloat(columnCount - 1)
        return max(60, floor(usable / CGFloat(columnCount)))
    }

    static func columns(side: CGFloat) -> [GridItem] {
        Array(repeating: GridItem(.fixed(side), spacing: spacing), count: columnCount)
    }
}

/// 照片格子：缩略图 + 七态角标 + Live 徽章 + 编辑态标记。
/// 注意：此处 PHImageManager 仅用于"显示缩略图"，绝不作为上传源。
/// 上传源唯一入口是 PhotoExporter（PHAssetResourceManager 原始字节）。
struct PhotoTile: View {
    let asset: Asset
    let state: BackupState
    /// 由本机 PHAsset 元数据判定（AppState.isVideo），默认 false 保持既有调用点不变。
    var isVideo: Bool = false
    /// 正方形格子边长（由 PhotoGridSpec.side 传入，显式写死，避免被图片比例撑开）。
    let side: CGFloat
    /// 多选模式：左上角显示选择圆点，选中时压暗并打勾。
    var selectionMode: Bool = false
    var isSelected: Bool = false
    /// 长按进入多选（0.4s）；未配置时无长按行为。
    var onLongPress: (() -> Void)? = nil
    /// 本机原片已删/取不到时的云端缩略图兜底（从当前活动云端下载原图并生成缩略图，带缓存）。
    var remoteThumbnail: (@MainActor () async -> UIImage?)? = nil
    /// 家庭共享库：标注上传者（"我" / 对方设备名）；nil 不显示角标。
    var ownerLabel: String? = nil
    let onTap: () -> Void
    @ScaledMetric(relativeTo: .body) private var badgeSize: CGFloat = 16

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
            }

            if asset.isLive {
                Image(systemName: "livephoto")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(radius: 1)
                    .padding(4)
            } else if isVideo {
                Image(systemName: "video.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(radius: 1)
                    .padding(4)
                    .accessibilityLabel("视频")
            }

            VStack {
                Spacer()
                HStack {
                    Spacer()
                    StatusBadge(state: state, size: badgeSize)
                        .padding(4)
                        .background(DSColor.background.opacity(0.6), in: Circle())
                }
            }
            .frame(width: side, height: side)

            if let ownerLabel {
                Text(ownerLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.55), in: Capsule())
                    .padding(4)
                    .frame(width: side, height: side, alignment: .bottomLeading)
                    .allowsHitTesting(false)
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
        .task { await loadThumbnail() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(accessibilityText)
        .accessibilityAction { onTap() }
    }

    private var accessibilityText: String {
        let date = asset.creationDate?.formatted(date: .abbreviated, time: .omitted) ?? "未知日期"
        let kind = isVideo ? "视频" : "照片"
        if selectionMode {
            return "\(date) 的\(kind)，\(isSelected ? "已选中" : "未选中")"
        }
        return "\(date) 的\(kind)，\(state.label)"
    }

    /// 仅显示用途：先取本机相册缩略图；本机原片已删除/不可用时回退云端缩略图。
    /// PHImageManager 与云端下载均不参与任何上传/还原链路。
    @MainActor
    private func loadThumbnail() async {
        guard thumbnail == nil else { return }
        // 目标尺寸按格子边长 × 屏倍率取方形（像素），aspectFill → 系统居中裁切成 1:1。
        let px = ceil(side * UIScreen.main.scale)
        if let id = asset.localIdentifier,
           let image = await ThumbnailLoader.load(
               localIdentifier: id, target: CGSize(width: px, height: px)
           ) {
            thumbnail = image
            return
        }
        if let remoteThumbnail, let image = await remoteThumbnail() {
            thumbnail = image
        }
    }
}

/// 本机相册缩略图加载器（照片格子与相簿封面共用）。
/// 仅用于界面显示，绝不作为上传/还原数据源（红线：原始字节只走 PHAssetResourceManager）。
enum ThumbnailLoader {
    static func load(
        localIdentifier: String,
        target: CGSize,
        contentMode: PHImageContentMode = .aspectFill
    ) async -> UIImage? {
        guard let phAsset = PHAsset.fetchAssets(
            withLocalIdentifiers: [localIdentifier], options: nil
        ).firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true // 仅显示：iCloud 未本地化的照片取缩略图
        let once = ResumeOnce()
        return await withCheckedContinuation { (c: CheckedContinuation<UIImage?, Never>) in
            PHImageManager.default().requestImage(
                for: phAsset, targetSize: target, contentMode: contentMode, options: options
            ) { image, _ in
                // Photos 可能回调多次（先低清后高清）；checked continuation 二次 resume 会闪退，只认第一次。
                guard once.claim() else { return }
                c.resume(returning: image)
            }
        }
    }
}

/// 线程安全的一次性闸门：Photos 结果回调可能多次触发，
/// 而 checked continuation 只允许 resume 一次（二次即 fatalError 闪退）。
final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
