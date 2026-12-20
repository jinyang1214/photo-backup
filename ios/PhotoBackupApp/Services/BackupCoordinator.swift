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
    /// 本次运行实际上传成功的字节数（去重跳过的不计）；配合速度显示「本次已传」。
    @Published private(set) var sessionBytes: Int64 = 0
    /// 最近平滑出的上传速度（字节/秒）；仅在实际写入字节的回调里更新。
    @Published private(set) var speedBytesPerSecond: Double = 0
    @Published private(set) var lastByteAt: Date?

    private var paused = false
    private let pauseFlag = PauseFlag()
    private var task: Task<Void, Never>?
    private var speedWindowStart: Date?
    private var speedWindowBytes: Int64 = 0
    /// 本次运行的成功/失败张数（写入备份记录）。
    private var runSucceeded = 0
    private var runFailed = 0

    private let auth: AuthService
    private let photos: PhotosService
    private let transfer: TransferService

    init(auth: AuthService, photos: PhotosService, transfer: TransferService = .shared) {
        self.auth = auth
        self.photos = photos
        self.transfer = transfer
    }

    @discardableResult
    func start(assets: [PHAsset]) -> Bool {
        guard !isRunning else { return false }
        isRunning = true
        paused = false
        pauseFlag.set(false)
        isPaused = false
        completed = 0
        total = assets.count
        lastError = nil
        backupFailures = 0
        sessionBytes = 0
        speedBytesPerSecond = 0
        lastByteAt = nil
        speedWindowStart = nil
        speedWindowBytes = 0
        runSucceeded = 0
        runFailed = 0
        let recordID = TransferHistoryStore.shared.begin(kind: .backup, total: assets.count)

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
                TransferHistoryStore.shared.finish(
                    recordID, status: .failed,
                    completed: 0, succeeded: 0, failed: assets.count, bytes: 0,
                    detail: self.lastError
                )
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
                    self.currentName = target == .backupOnly ? "备机 准备原图…" : "主机 准备原图…"
                }
                var didFail = false
                do {
                    let exported = try await PhotoExporter.export(asset: asset, into: dir)
                    // 每张导出完成后立即删除本机临时原片（无论成功/失败/取消），避免临时缓存越积越大。
                    defer {
                        for exportedResource in exported.resources {
                            try? FileManager.default.removeItem(at: exportedResource.fileURL)
                        }
                    }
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
                                self?.noteTransferred(progress.deltaBytes)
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
                                self?.noteTransferred(progress.deltaBytes)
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
                                        self?.noteTransferred(progress.deltaBytes)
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
                    didFail = true
                    self.lastError = error.localizedDescription
                }
                await MainActor.run {
                    self.completed = index + 1
                    if didFail { self.runFailed += 1 } else { self.runSucceeded += 1 }
                    TransferHistoryStore.shared.update(
                        recordID,
                        completed: self.completed,
                        succeeded: self.runSucceeded,
                        failed: self.runFailed,
                        bytes: self.sessionBytes
                    )
                }
            }
            let wasCancelled = Task.isCancelled
            let finalStatus: TransferRecord.Status
            if wasCancelled {
                finalStatus = .cancelled
            } else if self.runFailed == 0 {
                finalStatus = .completed
            } else if self.runSucceeded > 0 {
                finalStatus = .partial
            } else {
                finalStatus = .failed
            }
            let finalDetail: String? = wasCancelled
                ? "已停止备份"
                : (self.runFailed > 0 ? self.lastError : nil)
            TransferHistoryStore.shared.finish(
                recordID,
                status: finalStatus,
                completed: self.completed,
                succeeded: self.runSucceeded,
                failed: self.runFailed,
                bytes: self.sessionBytes,
                detail: finalDetail
            )
            self.finish()
        }
        return true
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
        speedBytesPerSecond = 0
        speedWindowStart = nil
        speedWindowBytes = 0
    }

    func resume() {
        paused = false
        pauseFlag.set(false)
        isPaused = false
        speedBytesPerSecond = 0
        speedWindowStart = nil
        speedWindowBytes = 0
    }

    /// 记录一次实际写入字节数并更新滑动平均速度（约每 0.5 秒结算一次，并做平滑）。
    private func noteTransferred(_ delta: Int64) {
        guard delta > 0 else { return }
        let now = Date()
        sessionBytes += delta
        lastByteAt = now
        if speedWindowStart == nil { speedWindowStart = now }
        speedWindowBytes += delta
        let elapsed = now.timeIntervalSince(speedWindowStart ?? now)
        guard elapsed >= 0.5 else { return }
        let instant = Double(speedWindowBytes) / elapsed
        speedBytesPerSecond = speedBytesPerSecond <= 0
            ? instant
            : speedBytesPerSecond * 0.4 + instant * 0.6
        speedWindowStart = now
        speedWindowBytes = 0
    }

    /// 当前上传速度（字节/秒）：暂停、或超过 2.5 秒没有任何字节写入（例如正在从 iCloud 导出原图）时显示为 0。
    func currentSpeed(at date: Date = Date()) -> Double {
        guard isRunning, !isPaused else { return 0 }
        guard let lastByteAt, date.timeIntervalSince(lastByteAt) <= 2.5 else { return 0 }
        return speedBytesPerSecond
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
        speedBytesPerSecond = 0
        lastByteAt = nil
        speedWindowStart = nil
        speedWindowBytes = 0
        cleanupTempDirectory()
    }

    private func tempDirectory() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("photo-export", isDirectory: true)
        // 开跑前清掉上一次中断遗留的临时导出文件，避免占用本机存储。
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func cleanupTempDirectory() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("photo-export", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }
}
