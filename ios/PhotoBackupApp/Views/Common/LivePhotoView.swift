import SwiftUI
import PhotosUI
import Photos
import AVKit

/// UIKit 桥接：PHLivePhotoView 播放实况照片（SwiftUI 无原生对应组件）。
/// 仅用于"显示"。上传源永远走 PhotoExporter 原始字节，二者严格分离。
struct LivePhotoView: UIViewRepresentable {
    let livePhoto: PHLivePhoto
    @Binding var isPlaying: Bool

    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .scaleAspectFit
        view.livePhoto = livePhoto
        view.isMuted = false // 声音是零丢失验收项 AC-02
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ uiView: PHLivePhotoView, context: Context) {
        if uiView.livePhoto !== livePhoto {
            uiView.livePhoto = livePhoto
        }
        if isPlaying {
            uiView.startPlayback(with: .full)
        } else {
            uiView.stopPlayback()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(isPlaying: $isPlaying) }

    final class Coordinator: NSObject, PHLivePhotoViewDelegate {
        private let isPlaying: Binding<Bool>
        init(isPlaying: Binding<Bool>) { self.isPlaying = isPlaying }

        func livePhotoView(_ livePhotoView: PHLivePhotoView,
                           didEndPlaybackWithStyle playbackStyle: PHLivePhotoViewPlaybackStyle) {
            isPlaying.wrappedValue = false
        }
    }
}

/// 显示层：AVKit 播放本机 PHAsset 的系统缓存视频表示（ADR-012）。
/// 仅用于预览，绝不写回、绝不作为上传源；备份/还原始终走 PHAssetResourceManager 原始字节。
/// 与 PHLivePhotoView 一样属于"显示"通道，AC-13 红线只约束上传/还原链路。
struct VideoPreviewView: View {
    let player: AVPlayer

    var body: some View {
        VideoPlayer(player: player)
    }
}

/// 从本地原始文件构造 PHLivePhoto 用于显示（不改动字节、不生成新配对 UUID）。
/// 使用 Apple 官方 PHLivePhoto.request(withResourceFileURLs:)，配对标识由原始字节自动成立。
enum LivePhotoLoader {
    enum LoadError: LocalizedError {
        case failed(String)
        var errorDescription: String? {
            switch self { case .failed(let m): return "实况加载失败：\(m)" }
        }
    }

    static func load(photoURL: URL, videoURL: URL) async throws -> PHLivePhoto {
        try await withCheckedThrowingContinuation { continuation in
            PHLivePhoto.request(
                withResourceFileURLs: [photoURL, videoURL],
                placeholderImage: nil,
                targetSize: .zero,
                contentMode: .aspectFit
            ) { livePhoto, info in
                if let livePhoto {
                    continuation.resume(returning: livePhoto)
                } else {
                    let message = info[PHLivePhotoInfoErrorKey] as? Error
                    continuation.resume(throwing: LoadError.failed(message?.localizedDescription ?? "未知错误"))
                }
            }
        }
    }
}
