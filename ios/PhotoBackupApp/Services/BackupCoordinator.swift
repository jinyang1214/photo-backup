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
    /// 本次运行是否双写备机（备机在线 = 每张照片同时写主机与备机）。
    @Published private(set) var backupCloudOnline = false
    /// 本次运行备机写入失败次数（主机成功但备机失败时 >0，可再点备份补齐）。
    @Published private(set) var backupFailures = 0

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
        backupFailures = 0

        task = Task { [weak self] in
            guard let self else { return }
            // 写入目标：仅备机（家中电脑存储）/ 主机+备机（双活）/ 仅主机（公司电脑）。
            let target = self.auth.effectiveUploadTarget
            // 仅备机模式不需要主机线路，直接连家中局域网；写主机或双写时才定主机线路。
            if target != .backupOnly {
                await self.auth.resolveEndpoint(force: true)
            }
            // 备机探测：仅备机模式必须在线才可备份；双写模式离线仅同步主机；仅主机不探。
            var backupOnline = false
            if target == .backupOnly || target == .both {
                backupOnline = await self.auth.probeBackupCloud()
            }
            await MainActor.run { self.backupCloudOnline = backupOnline }
            if target == .backupOnly && !backupOnline {
                self.lastError = "备机（家中电脑）不可达：当前为「仅传备机」模式，请确认家中电脑已启动、手机与它连接同一 Wi-Fi"
                self.finish()
                return
            }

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

                    if target == .backupOnly {
                        // 只写备机（家中电脑）：备机是唯一存储，不写公司主机。
                        guard let backupToken = self.auth.backupToken else {
                            throw TransferService.TransferError.backupNotConfigured
                        }
                        let updated = try await self.transfer.upload(
                            baseURL: self.auth.backupBaseURL,
                            assetId: assetId,
                            exported: exported,
                            token: backupToken
                        ) { [weak self] progress in
                            Task { @MainActor in
                                self?.currentName = "备机 资源 \(progress.resourceIndex)/\(progress.resourceCount) · \(Int(progress.fraction * 100))%"
                            }
                        } shouldPause: { [weak flag = self.pauseFlag] in
                            flag?.isPaused ?? false
                        }
                        self.trackPartial(assetId: assetId, status: updated.status)
                    } else {
                        // 主机写入（仅主机 / 双写）。
                        let updated = try await self.transfer.upload(
                            baseURL: self.auth.baseURL,
                            assetId: assetId,
                            exported: exported
                        ) { [weak self] progress in
                            Task { @MainActor in
                                self?.currentName = "主机 资源 \(progress.resourceIndex)/\(progress.resourceCount) · \(Int(progress.fraction * 100))%"
                            }
                        } shouldPause: { [weak flag = self.pauseFlag] in
                            flag?.isPaused ?? false
                        }
                        self.trackPartial(assetId: assetId, status: updated.status)

                        // 双活模式：同一份导出字节再写入备机（独立 token/地址，局域网直连）。
                        if target == .both, backupOnline, let backupToken = self.auth.backupToken {
                            do {
                                _ = try await self.transfer.upload(
                                    baseURL: self.auth.backupBaseURL,
                                    assetId: assetId,
                                    exported: exported,
                                    token: backupToken
                                ) { [weak self] progress in
                                    Task { @MainActor in
                                        self?.currentName = "备机 资源 \(progress.resourceIndex)/\(progress.resourceCount) · \(Int(progress.fraction * 100))%"
                                    }
                                } shouldPause: { [weak flag = self.pauseFlag] in
                                    flag?.isPaused ?? false
                                }
                            } catch is CancellationError {
                                throw CancellationError()
                            } catch {
                                // 主机已成功，备机失败不丢数据：计数并提示，再点备份即可补写（服务端 dedup 会跳过已就绪资源）。
                                self.backupFailures += 1
                                self.lastError = "主机已备份，备机同步失败：\(error.localizedDescription)"
                                backupOnline = false
                            }
                        }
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

    private func trackPartial(assetId: String, status: AssetStatus) {
        if status == .partial {
            partialAssets.insert(assetId)
        } else {
            partialAssets.remove(assetId)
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
