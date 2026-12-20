import Foundation
import Photos
import PhotosUI
import UIKit
import CoreLocation
import AVFoundation

@MainActor
final class DetailViewModel: ObservableObject {
    @Published private(set) var asset: Asset?
    @Published private(set) var resources: [Resource] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var isDownloading = false
    @Published private(set) var downloadMessage: String?
    @Published private(set) var integrity = IntegrityCheck(livePair: false, exif: false, originalBytes: false)
    @Published private(set) var livePhoto: PHLivePhoto? // 仅显示播放，不参与上传链路
    @Published private(set) var videoPlayer: AVPlayer?  // 仅显示播放，不参与上传链路
    @Published private(set) var previewImage: UIImage?  // 静态照片大图（仅显示，不参与上传/还原）

    private let network: NetworkService
    private let baseURL: String
    private let assetID: String
    private var didLoad = false

    init(assetID: String, baseURL: String, network: NetworkService = .shared) {
        self.assetID = assetID
        self.baseURL = baseURL
        self.network = network
    }

    var state: BackupState {
        guard let asset else { return .detecting }
        return BackupState.derive(asset: asset, resources: resources)
    }

    /// 必需资源是否齐备——零丢失可视化核心。
    var requiredResources: [Resource] { resources.filter(\.isRequired) }
    var optionalResources: [Resource] { resources.filter { !$0.isRequired } }

    var missingPairedVideo: Bool {
        asset?.isLive == true && !requiredResources.contains { $0.type == .pairedVideo && $0.status == .ready }
    }

    /// 独立视频资产（mediaType == .video）：唯一必需资源是 .video。
    /// 详情页已持有资源清单，按类型判定即可；不依赖服务端新增字段、不触发 N+1。
    var isVideo: Bool {
        resources.contains { $0.type == .video }
    }

    /// 全屏翻页时同一页可能反复 onAppear（左右滑动回来）：只加载一次，避免重复请求闪烁。
    func loadIfNeeded() async {
        guard !didLoad else { return }
        await load()
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer {
            isLoading = false
            didLoad = true
        }
        do {
            let detail: Asset = try await network.request(baseURL: baseURL, path: "/assets/\(assetID)")
            let list: ResourceListData = try await network.request(
                baseURL: baseURL, path: "/assets/\(assetID)/resources"
            )
            asset = detail
            resources = list.resources
            integrity = computeIntegrity(detail)
            if detail.isLive {
                await loadLivePhoto(for: detail)
                // 实况加载失败（如本机已删/未本地化）时退回静态大图，避免详情页只剩占位块。
                if livePhoto == nil { await loadStillPreview(for: detail) }
            } else if isVideo {
                await loadVideoPreview(for: detail)
            } else {
                await loadStillPreview(for: detail)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 仅用于显示/播放：PHImageManager 返回系统缓存的 PHLivePhoto，不写回、不上传。
    private func loadLivePhoto(for asset: Asset) async {
        guard let localID = asset.localIdentifier,
              let phAsset = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil).firstObject
        else { return }
        let options = PHLivePhotoRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        let once = ResumeOnce()
        let result = await withCheckedContinuation { (c: CheckedContinuation<PHLivePhoto?, Never>) in
            PHImageManager.default().requestLivePhoto(
                for: phAsset, targetSize: CGSize(width: 800, height: 800),
                contentMode: .aspectFit, options: options
            ) { photo, _ in
                // 结果回调可能多次触发（低清→高清/iCloud），只放行第一次，避免 continuation 二次 resume 闪退。
                guard once.claim() else { return }
                DispatchQueue.main.async { c.resume(returning: photo) }
            }
        }
        livePhoto = result
    }

    /// 静态照片大图（仅显示）：ThumbnailLoader 经 PHImageManager 取本机系统缓存的大尺寸图，
    /// 不写回相册、不上传，原图字节链路仍只走 PHAssetResourceManager。
    private func loadStillPreview(for asset: Asset) async {
        guard let localID = asset.localIdentifier else { return }
        previewImage = await ThumbnailLoader.load(
            localIdentifier: localID,
            target: CGSize(width: 1600, height: 1600),
            contentMode: .aspectFit
        )
    }

    /// 仅用于显示/播放：PHImageManager 返回系统缓存的 AVAsset（显示层），不写回、不上传。
    /// 视频资产用本机 PHAsset 元数据播放预览，服务端字节完全不参与渲染。
    private func loadVideoPreview(for asset: Asset) async {
        guard let localID = asset.localIdentifier,
              let phAsset = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil).firstObject,
              phAsset.mediaType == .video else { return }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true // iCloud 未本地化：拉取可播放表示
        let once = ResumeOnce()
        let avAsset: AVAsset? = await withCheckedContinuation { (c: CheckedContinuation<AVAsset?, Never>) in
            PHImageManager.default().requestAVAsset(forVideo: phAsset, options: options) { result, _, _ in
                guard once.claim() else { return }
                DispatchQueue.main.async { c.resume(returning: result) }
            }
        }
        guard let avAsset else { return }
        videoPlayer = AVPlayer(playerItem: AVPlayerItem(asset: avAsset))
    }

    /// 校验三要素：实况配对 / EXIF / 原始字节。缺失数据一律判 false，不默认全绿。
    private func computeIntegrity(_ asset: Asset) -> IntegrityCheck {
        let required = resources.filter(\.isRequired)
        let allReady = !required.isEmpty && required.allSatisfy { $0.status == .ready }
        let liveOK = !asset.isLive || (
            required.contains { $0.type == .photo && $0.status == .ready } &&
            required.contains { $0.type == .pairedVideo && $0.status == .ready }
        )
        // 视频没有图像 EXIF（CGImageSource 对 MOV 无属性）：以只读 QuickTime 元数据
        // 或资产级 creationDate 作为元数据完整性依据，避免视频详情页永远显示未通过。
        let hasEXIF = asset.exifJson != nil && !(asset.exifJson?.isEmpty ?? true)
        let exifOK = isVideo ? (hasEXIF || asset.creationDate != nil) : hasEXIF
        return IntegrityCheck(
            livePair: liveOK && allReady,
            exif: exifOK && allReady,
            originalBytes: allReady && required.allSatisfy { !$0.sha256.isEmpty }
        )
    }

    /// 全屏页的滑动层盖住了 VideoPlayer 原生控制条：播放/暂停统一由底部按钮控制。
    func playVideoPreview() {
        videoPlayer?.play()
    }

    func pauseVideoPlayback() {
        videoPlayer?.pause()
    }

    func retry(resource: Resource) async {
        // 重试入口：重新登记资源（tus 会话由 TransferService 重建），此处仅占位触发刷新。
        // 真正的重试由 BackupCoordinator 针对该资产重新导出并上传，避免重复实现零丢失链路。
        await load()
    }

    func downloadOriginal() async {
        guard let asset else { return }
        isDownloading = true
        downloadMessage = nil
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("restore-\(asset.id)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            var photoURL: URL?
            var videoURL: URL?
            var movieURL: URL?
            var photoSHA = ""
            var videoSHA: String?
            var movieSHA = ""

            for resource in requiredResources where resource.status == .ready {
                let file = dir.appendingPathComponent(resource.type.rawValue + ".bin")
                try await DownloadService.shared.download(
                    baseURL: baseURL,
                    resourceID: resource.id,
                    expectedSHA: resource.sha256,
                    expectedSize: resource.size,
                    to: file,
                    onProgress: { _ in },
                    shouldPause: { false }
                )
                switch resource.type {
                case .photo:
                    photoURL = file
                    photoSHA = resource.sha256
                case .pairedVideo:
                    videoURL = file
                    videoSHA = resource.sha256
                case .video:
                    movieURL = file
                    movieSHA = resource.sha256
                default: break
                }
            }

            let location = decodeLocation(asset.location)
            if isVideo {
                // 独立视频资产（mediaType == .video）：唯一必需资源 .video，
                // 必须用 .video 资源类型写回，不能走实况的 .pairedVideo 组合（ADR-012）。
                guard let movieURL else {
                    throw PhotoRestorer.RestoreError.checksumMismatch("缺少视频原始字节")
                }
                _ = try await PhotoRestorer.restoreVideo(PhotoRestorer.VideoRestoreInput(
                    videoURL: movieURL,
                    creationDate: asset.creationDate,
                    location: location,
                    expectedVideoSHA: movieSHA
                ))
                downloadMessage = "视频 / 拍摄时间 / 地点完整还原"
            } else {
                guard let photoURL else { throw PhotoRestorer.RestoreError.checksumMismatch("缺少静态图") }
                _ = try await PhotoRestorer.restore(PhotoRestorer.RestoreInput(
                    photoURL: photoURL,
                    pairedVideoURL: asset.isLive ? videoURL : nil,
                    creationDate: asset.creationDate,
                    location: location,
                    expectedPhotoSHA: photoSHA,
                    expectedVideoSHA: videoSHA
                ))
                downloadMessage = "实况 / EXIF / 原图完整还原"
            }
        } catch {
            downloadMessage = error.localizedDescription
        }
        isDownloading = false
    }

    private func decodeLocation(_ raw: String?) -> CLLocation? {
        guard let raw, let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Double],
              let lat = json["lat"], let lng = json["lng"] else { return nil }
        return CLLocation(latitude: lat, longitude: lng)
    }
}
