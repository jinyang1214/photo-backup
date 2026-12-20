import Foundation

struct DownloadItem: Identifiable, Hashable {
    let id: String
    let assetID: String
    let resourceID: String
    let title: String
    let size: Int64
    let sha256: String
    var downloaded: Int64 = 0
    var status: BackupState = .detecting
}

@MainActor
final class DownloadQueueViewModel: ObservableObject {
    @Published private(set) var items: [DownloadItem] = []
    @Published private(set) var isRunning = false
    @Published private(set) var isPaused = false
    @Published private(set) var message: String?

    private var paused = false
    private let pauseFlag = PauseFlag()
    private let network: NetworkService
    private let baseURL: String
    private let token: String?

    init(baseURL: String, token: String? = nil, network: NetworkService = .shared) {
        self.baseURL = baseURL
        self.token = token
        self.network = network
    }

    func enqueue(assets: [Asset], resourcesByAsset: [String: [Resource]]) {
        for asset in assets {
            let resources = resourcesByAsset[asset.id] ?? []
            for r in resources where r.isRequired && r.status == .ready {
                items.append(DownloadItem(
                    id: r.id, assetID: asset.id, resourceID: r.id,
                    title: "\(asset.isLive ? "实况" : "照片") · \(r.type.displayName)",
                    size: r.size, sha256: r.sha256, status: .detecting
                ))
            }
        }
    }

    func pause() { paused = true; pauseFlag.set(true); isPaused = true }
    func resume() { paused = false; pauseFlag.set(false); isPaused = false }

    func start() async {
        guard !isRunning else { return }
        isRunning = true
        for index in items.indices {
            while paused {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            let item = items[index]
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("download-\(item.id).bin")
            do {
                try await DownloadService.shared.download(
                    baseURL: baseURL,
                    resourceID: item.resourceID,
                    expectedSHA: item.sha256,
                    expectedSize: item.size,
                    to: file,
                    token: token,
                    onProgress: { [weak self] progress in
                        Task { @MainActor in
                            guard let self, self.items[index].id == progress.resourceID else { return }
                            self.items[index].downloaded = progress.offset
                            self.items[index].status = .uploading
                        }
                    },
                    shouldPause: { [weak flag = self.pauseFlag] in flag?.isPaused ?? false }
                )
                items[index].status = .done
            } catch {
                items[index].status = .error
                message = error.localizedDescription
            }
        }
        isRunning = false
        if items.allSatisfy({ $0.status == .done }) {
            message = "实况 / EXIF / 原图完整还原"
        }
    }
}
