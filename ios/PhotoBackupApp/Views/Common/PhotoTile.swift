import SwiftUI
import Photos
import UIKit

/// 照片格子：缩略图 + 七态角标 + Live 徽章 + 编辑态标记。
/// 注意：此处 PHImageManager 仅用于"显示缩略图"，绝不作为上传源。
/// 上传源唯一入口是 PhotoExporter（PHAssetResourceManager 原始字节）。
struct PhotoTile: View {
    let asset: Asset
    let state: BackupState
    /// 由本机 PHAsset 元数据判定（AppState.isVideo），默认 false 保持既有调用点不变。
    var isVideo: Bool = false
    let onTap: () -> Void
    @ScaledMetric(relativeTo: .body) private var badgeSize: CGFloat = 16

    @State private var thumbnail: UIImage?

    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .topLeading) {
                Group {
                    if let thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                    } else {
                        DSColor.placeholder
                            .overlay(Image(systemName: "photo").font(.title3).foregroundStyle(DSColor.fg2))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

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
            }
            .aspectRatio(1, contentMode: .fill)
            .clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(minWidth: 44, minHeight: 44)
        .task { await loadThumbnail() }
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        let date = asset.creationDate?.formatted(date: .abbreviated, time: .omitted) ?? "未知日期"
        let kind = isVideo ? "视频" : "照片"
        return "\(date) 的\(kind)，\(state.label)"
    }

    /// 仅显示用途：PHImageManager 提供缓存后的缩略图，不参与任何上传/还原链路。
    @MainActor
    private func loadThumbnail() async {
        guard thumbnail == nil, let id = asset.localIdentifier else { return }
        if let image = await ThumbnailLoader.load(
            localIdentifier: id, target: CGSize(width: 240, height: 240)
        ) {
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
