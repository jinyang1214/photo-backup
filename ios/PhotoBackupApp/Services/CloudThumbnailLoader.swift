import Foundation
import UIKit
import ImageIO

/// 云端缩略图加载器：当本机相册原片已删除/取不到时，从当前活动云端（主机或家中备机）
/// 下载原始图像，在手机端用 ImageIO 生成最长边 640px 的缩略图，并缓存到内存 + Caches/cloud-thumbnails。
/// 仅用于网格、胶片条、月份/相册封面的显示，不参与上传与还原；缓存可被「清理本机缓存」删除。
/// 视频不下载整段原片做缩略图（体积过大），仍显示视频图标占位。
actor CloudThumbnailLoader {
    static let shared = CloudThumbnailLoader()

    private let memory = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private let maxPixel = 640
    /// 同时最多 2 个原图下载任务在跑：云空间没有独立缩略图资源，封面/网格要下原图再压小图，
    /// 并发过多会把公司主机上行占满，封面二三十秒才出，还会把清单翻页请求拖慢。其余排队等待。
    private let maxConcurrentDownloads = 2
    private var activeDownloads = 0
    private var downloadWaiters: [CheckedContinuation<Void, Never>] = []

    private func acquireDownloadSlot() async {
        if activeDownloads < maxConcurrentDownloads {
            activeDownloads += 1
            return
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            downloadWaiters.append(cont)
        }
    }

    private func releaseDownloadSlot() {
        if downloadWaiters.isEmpty {
            activeDownloads = max(0, activeDownloads - 1)
        } else {
            // 直接把名额交给队首等待者，activeDownloads 不变。
            downloadWaiters.removeFirst().resume()
        }
    }

    /// 同一资源只生成一份 640px 缩略图（内存 + 磁盘缓存），并发请求复用同一个下载任务。
    func thumbnail(assetID: String, baseURL: String, token: String?) async -> UIImage? {
        guard !assetID.isEmpty, !baseURL.isEmpty else { return nil }
        let key = assetID as NSString
        if let cached = memory.object(forKey: key) { return cached }
        if let task = inFlight[assetID] { return await task.value }

        let cacheURL = Self.cacheURL(for: assetID)
        if let diskImage = UIImage(contentsOfFile: cacheURL.path) {
            memory.setObject(diskImage, forKey: key)
            return diskImage
        }

        let px = maxPixel
        let task = Task<UIImage?, Never> {
            await self.acquireDownloadSlot()
            let image = await Self.downloadAndMakeThumbnail(
                assetID: assetID, baseURL: baseURL, token: token, cacheURL: cacheURL, maxPixel: px
            )
            await self.releaseDownloadSlot()
            return image
        }
        inFlight[assetID] = task
        let image = await task.value
        inFlight[assetID] = nil
        if let image { memory.setObject(image, forKey: key) }
        return image
    }

    func removeAllMemory() {
        memory.removeAllObjects()
    }

    private static func cacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("cloud-thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func cacheURL(for assetID: String) -> URL {
        let safe = assetID
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return cacheDirectory().appendingPathComponent(safe + ".jpg")
    }

    private static func downloadAndMakeThumbnail(
        assetID: String,
        baseURL: String,
        token: String?,
        cacheURL: URL,
        maxPixel: Int
    ) async -> UIImage? {
        do {
            let network = NetworkService.shared
            // 优先取服务端预生成的 640px 小图（几十 KB）：本机原片已删时不再下载整张原图。
            // 404 / 旧服务端 / 网络失败都静默回退到下面的原图下载路径。
            do {
                let (small, status) = try await network.requestRaw(
                    baseURL: baseURL,
                    path: "/assets/\(assetID)/thumbnail",
                    token: token
                )
                if status == 200, let image = UIImage(data: small) {
                    try? small.write(to: cacheURL, options: .atomic)
                    return image
                }
            } catch {
                // 兼容尚未部署缩略图接口的服务端。
            }
            let list: ResourceListData = try await network.request(
                baseURL: baseURL, path: "/assets/\(assetID)/resources", token: token
            )
            // 静态照片与实况都取静态图资源做封面；独立视频不下载整段做缩略图。
            guard let resource = list.resources.first(where: { $0.type == .photo && $0.status == .ready }) else {
                return nil
            }
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent("cloud-thumb-\(UUID().uuidString).download")
            defer { try? FileManager.default.removeItem(at: temp) }
            try await DownloadService.shared.download(
                baseURL: baseURL,
                resourceID: resource.id,
                expectedSHA: resource.sha256,
                expectedSize: resource.size,
                to: temp,
                token: token,
                onProgress: { _ in },
                shouldPause: { false }
            )
            guard let image = makeThumbnail(from: temp, maxPixel: maxPixel) else { return nil }
            if let data = image.jpegData(compressionQuality: 0.82) {
                try? data.write(to: cacheURL, options: .atomic)
            }
            return image
        } catch {
            return nil
        }
    }

    private static func makeThumbnail(from url: URL, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }
}
