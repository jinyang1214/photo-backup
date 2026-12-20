import Foundation
import Photos

/// 一键备份编排：前台运行、可暂停续跑（AC-14），不承诺锁屏后台全量。
/// 只把 PhotoExporter 导出的原始字节交给 TransferService，全程不解码、不重编码。
@MainActor
final class BackupCoordinator: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var isPaused = false
    @Published private(set) var completed = 0
    @Published private(set) var total = 0
    @Published private(set) var currentName = ""
    @Published private(set) var lastError: String?
    @Published private(set) var partialAssets: Set<String> = []

    private var paused = false
    private let pauseFlag = PauseFlag()
    private var task: Task<Void, Never>?

    private let auth: AuthService
    private let photos: PhotosService
    private let transfer: TransferService

    init(auth: AuthService, photos: PhotosService, transfer: TransferService = .shared) {
        self.auth = auth
        self.photos = photos
        self.transfer = transfer
    }

    func start(assets: [PHAsset]) {
        guard !isRunning else { return }
        isRunning = true
        paused = false
        pauseFlag.set(false)
        isPaused = false
        completed = 0
        total = assets.count
        lastError = nil

        task = Task { [weak self] in
            guard let self else { return }
            // 开跑前先定线：在家走局域网直连，不在家回退 Tailscale。
            await self.auth.resolveEndpoint(force: true)
            let dir = self.tempDirectory()
            for (index, asset) in assets.enumerated() {
                if Task.isCancelled { break }
                while self.paused {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    if Task.isCancelled { break }
                }
                if Task.isCancelled { break }

                await MainActor.run {
                    self.currentName = asset.localIdentifier
                }
                do {
                    let exported = try await PhotoExporter.export(asset: asset, into: dir)
                    let assetId = TransferService.deterministicAssetID(for: asset.localIdentifier)
                    let updated = try await self.transfer.upload(
                        baseURL: self.auth.baseURL,
                        assetId: assetId,
                        exported: exported
                    ) { [weak self] progress in
                        Task { @MainActor in
                            self?.currentName = "资源 \(progress.resourceIndex)/\(progress.resourceCount) · \(Int(progress.fraction * 100))%"
                        }
                    } shouldPause: { [weak flag = self.pauseFlag] in
                        flag?.isPaused ?? false
                    }
                    if updated.status == .partial {
                        self.partialAssets.insert(assetId)
                    } else {
                        self.partialAssets.remove(assetId)
                    }
                } catch is CancellationError {
                    break
                } catch {
                    self.lastError = error.localizedDescription
                }
                await MainActor.run {
                    self.completed = index + 1
                }
            }
            self.finish()
        }
    }

    func pause() {
        paused = true
        pauseFlag.set(true)
        isPaused = true
    }

    func resume() {
        paused = false
        pauseFlag.set(false)
        isPaused = false
    }

    func cancel() {
        task?.cancel()
        task = nil
        finish()
    }

    private func finish() {
        isRunning = false
        isPaused = false
        currentName = ""
    }

    private func tempDirectory() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("photo-export", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
