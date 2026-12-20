import Foundation
import Photos
import UIKit

/// 同时上传的照片张数（并发 worker 数）。1 = 串行（与旧行为一致）；默认 2；范围 1...4。
/// 集中定义，避免设置页与备份循环各写一份魔法数字。
enum BackupConcurrency {
    static let defaultsKey = "backup.concurrency"
    static let defaultValue = 2
    static let min = 1
    static let max = 4

    static func sanitize(_ value: Int) -> Int {
        Swift.min(max, Swift.max(min, value))
    }

    /// 读取用户设置；key 不存在时返回默认值（integer(forKey:) 缺失会返回 0，需区分）。
    static func current() -> Int {
        guard UserDefaults.standard.object(forKey: defaultsKey) != nil else { return defaultValue }
        return sanitize(UserDefaults.standard.integer(forKey: defaultsKey))
    }
}

/// 并发取号器：worker 从共享游标领取下标，保证每张照片只被处理一次。
/// worker 均在 MainActor 上执行，这里仍用锁兜底，方便未来切到非隔离 worker。
private final class TaskCursor: @unchecked Sendable {
    private let lock = NSLock()
    private var next = 0
    private let total: Int
    init(total: Int) { self.total = total }
    func take() -> Int? {
        lock.lock()
        defer { lock.unlock() }
        guard next < total else { return nil }
        let index = next
        next += 1
        return index
    }
}

/// 供并发闭包承载的单一可变值（如双写模式的备机在线标志）。访问点都在 MainActor。
private final class SendableBox<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

/// 前台主备份编排器的登记点：场景切换与系统后台任务需要拿到同一个实例续跑被打断的那一轮，
/// 避免后台再 new 一个编排器导致同一张照片被两个会话同时上传。
@MainActor
enum BackupSession {
    static weak var main: BackupCoordinator?
}

/// 一键备份编排：前台运行、可暂停续跑（AC-14）；锁屏后靠静音音频保活继续，被系统收回时优雅暂停等续传。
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
    /// 因进入后台且系统收回后台时间而自动暂停（区别于用户手动暂停）；回到前台自动继续同一轮。
    @Published private(set) var autoPausedForBackground = false

    /// 后台任务等待本轮结果时设置；前台 UI 不使用。只回调一次。
    var onRunFinished: (@MainActor (TransferRecord.Status) -> Void)?
    /// 系统后台时间到、本轮被自动暂停时回调（后台运行器据此结束 BGTask）；只回调一次。
    var onRunAutoPaused: (@MainActor () -> Void)?
    /// 本轮备份记录 ID：后台自动暂停时补一条说明文案，恢复后沿用同一条记录。
    private var currentRecordID: UUID?
    /// 离开 App 后继续跑完本轮的 UIKit 后台任务；过期时结束它（有音频保活则继续跑，否则优雅暂停）。
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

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
        autoPausedForBackground = false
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
        beginBackgroundTaskIfNeeded()
        // 若由后台任务（BGProcessingTask）拉起：立即开始静音保活，避免后台预算用尽就被挂起。
        if BackgroundKeepAlive.enabled, UIApplication.shared.applicationState == .background {
            BackgroundKeepAlive.shared.start()
        }
        BackupLiveBridge.start(total: assets.count, target: Self.targetLabel(auth.effectiveUploadTarget))
        let recordID = TransferHistoryStore.shared.begin(kind: .backup, total: assets.count)
        currentRecordID = recordID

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
                self.completeRun(status: .failed)
                return
            }

            let dir = self.tempDirectory()
            // 并发张数：1 张 = 单 worker，行为与旧串行一致；其余按设置并行取任务。
            // 所有 worker 都在 MainActor 上执行（本 Task 继承 MainActor），await 期间让出主线程，
            // 于是网络/磁盘等待可以重叠，而 completed/计数/速度等状态更新天然串行、无需加锁。
            let workers = max(1, min(BackupConcurrency.current(), assets.count))
            let cursor = TaskCursor(total: assets.count)
            let backupOnlineBox = SendableBox(backupOnline)

            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<workers {
                    group.addTask {
                        while !Task.isCancelled {
                            guard let index = cursor.take() else { break }
                            // 暂停时原地等待，恢复后继续处理领到的这张（复用线程安全 pauseFlag）。
                            while self.pauseFlag.isPaused {
                                if Task.isCancelled { break }
                                try? await Task.sleep(nanoseconds: 200_000_000)
                            }
                            if Task.isCancelled { break }
                            let didFail: Bool
                            do {
                                didFail = try await self.processOne(
                                    assets[index], target: target,
                                    backupOnline: backupOnlineBox, dir: dir
                                )
                            } catch {
                                // 取消或异常中断该 worker；其余 worker 继续，外层按 Task.isCancelled 判定取消。
                                break
                            }
                            if Task.isCancelled { break }
                            // 状态更新收敛到 MainActor 方法（addTask 闭包是非隔离上下文）。
                            await self.recordOneDone(didFail: didFail, recordID: recordID)
                        }
                    }
                }
                await group.waitForAll()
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
            self.completeRun(status: finalStatus)
        }
        return true
    }

    /// 单张完成后的计数与记录更新（MainActor 隔离，供非隔离的 addTask 闭包 await 调用）。
    private func recordOneDone(didFail: Bool, recordID: UUID) {
        self.completed += 1
        if didFail { self.runFailed += 1 } else { self.runSucceeded += 1 }
        TransferHistoryStore.shared.update(
            recordID,
            completed: self.completed,
            succeeded: self.runSucceeded,
            failed: self.runFailed,
            bytes: self.sessionBytes
        )
        BackupLiveBridge.update(
            completed: self.completed,
            total: self.total,
            detail: self.currentName,
            speed: Self.speedText(self.currentSpeed()),
            failed: self.runFailed
        )
    }

    /// 处理单张照片（导出 → 上传 → 双写）。返回是否失败；取消时抛 CancellationError。
    /// 在 MainActor 上执行，被并发 worker 调用；共享状态更新都在 worker 侧串行完成。
    private func processOne(
        _ asset: PHAsset,
        target: UploadTarget,
        backupOnline: SendableBox<Bool>,
        dir: URL
    ) async throws -> Bool {
        self.currentName = target == .backupOnly ? "备机 准备原图…" : "主机 准备原图…"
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
                if target == .both, backupOnline.value, let backupToken = self.auth.backupToken {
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
                        backupOnline.value = false
                    }
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            didFail = true
            self.lastError = error.localizedDescription
        }
        return didFail
    }

    private func trackPartial(assetId: String, status: AssetStatus) {
        if status == .partial {
            partialAssets.insert(assetId)
        } else {
            partialAssets.remove(assetId)
        }
    }

    func pause() {
        autoPausedForBackground = false
        paused = true
        pauseFlag.set(true)
        isPaused = true
        speedBytesPerSecond = 0
        speedWindowStart = nil
        speedWindowBytes = 0
        // 手动暂停后不再需要保活，让系统正常挂起。
        BackgroundKeepAlive.shared.stop()
        if let id = currentRecordID {
            TransferHistoryStore.shared.update(id, detail: "已手动暂停，点「继续备份」接着传")
        }
        BackupLiveBridge.update(
            phase: "已暂停", completed: self.completed, total: self.total,
            detail: "已暂停，可回到 App 继续", speed: "", failed: self.runFailed, force: true
        )
    }

    /// 系统收回后台时间：不取消本轮，改为「自动暂停」并保留现场；回到前台或系统后台任务接管后继续同一轮。
    /// 已完成的照片服务端已标 ready，即便进程随后被回收，下次备份也只会补传剩余项。
    func pauseForBackground() {
        guard isRunning, !isPaused else { return }
        autoPausedForBackground = true
        paused = true
        pauseFlag.set(true)
        isPaused = true
        speedBytesPerSecond = 0
        speedWindowStart = nil
        speedWindowBytes = 0
        BackgroundKeepAlive.shared.stop()
        if let id = currentRecordID {
            TransferHistoryStore.shared.update(id, detail: "后台时间到，已暂停 · 回到 App 自动继续")
        }
        BackupLiveBridge.update(
            phase: "已暂停", completed: self.completed, total: self.total,
            detail: "后台时间到，回 App 自动续传", speed: "", failed: self.runFailed, force: true
        )
        let callback = onRunAutoPaused
        onRunAutoPaused = nil
        callback?()
    }

    func resume() {
        autoPausedForBackground = false
        paused = false
        pauseFlag.set(false)
        isPaused = false
        speedBytesPerSecond = 0
        speedWindowStart = nil
        speedWindowBytes = 0
        if let id = currentRecordID {
            // update 的 detail 传 nil 表示不改动；传空串才是清空暂停说明。
            TransferHistoryStore.shared.update(id, detail: "")
        }
        // 在后台被系统后台任务接管继续跑：重新开始静音保活，跑完即停。
        if BackgroundKeepAlive.enabled, UIApplication.shared.applicationState == .background {
            BackgroundKeepAlive.shared.start()
        }
        BackupLiveBridge.update(
            phase: "备份中", completed: self.completed, total: self.total,
            detail: self.currentName, speed: "", failed: self.runFailed, force: true
        )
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
        BackupLiveBridge.update(
            completed: self.completed, total: self.total,
            detail: self.currentName, speed: Self.speedText(speedBytesPerSecond),
            failed: self.runFailed
        )
    }

    /// 当前上传速度（字节/秒）：暂停、或超过 2.5 秒没有任何字节写入（例如正在从 iCloud 导出原图）时显示为 0。
    func currentSpeed(at date: Date = Date()) -> Double {
        guard isRunning, !isPaused else { return 0 }
        guard let lastByteAt, date.timeIntervalSince(lastByteAt) <= 2.5 else { return 0 }
        return speedBytesPerSecond
    }

    func cancel() {
        guard isRunning else {
            task?.cancel()
            task = nil
            return
        }
        task?.cancel()
        task = nil
        completeRun(status: .cancelled)
    }

    /// 一轮备份结束：结束灵动岛、释放后台任务、通知后台运行器，最后清理 UI 状态。
    private func completeRun(status: TransferRecord.Status) {
        let phase: String
        switch status {
        case .completed: phase = "已完成"
        case .partial: phase = "部分完成"
        case .failed: phase = "备份失败"
        case .cancelled: phase = "已取消"
        case .running: phase = "备份中"
        }
        // end 自带最终内容，不再额外 update，避免两条异步更新乱序。
        BackupLiveBridge.end(phase: phase)
        let callback = onRunFinished
        onRunFinished = nil
        callback?(status)
        finish()
    }

    private static func targetLabel(_ target: UploadTarget) -> String {
        switch target {
        case .backupOnly: return "家中备机"
        case .both: return "主机 + 备机"
        case .hostOnly: return "公司主机"
        }
    }

    private static func speedText(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 0 else { return "" }
        if bytesPerSecond >= 1024 * 1024 {
            return String(format: "%.1f MB/s", bytesPerSecond / (1024 * 1024))
        }
        return String(format: "%.0f KB/s", bytesPerSecond / 1024)
    }

    private func beginBackgroundTaskIfNeeded() {
        guard backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "BaBe 照片备份") { [weak self] in
            Task { @MainActor in
                self?.handleBackgroundTimeExpired()
            }
        }
    }

    /// UIKit 后台任务到期：必须先 endBackgroundTask 避免被系统强杀。
    /// 静音保活正在播放时进程不会被挂起，继续跑；否则优雅暂停，等回前台或 BGProcessingTask 接管续传。
    private func handleBackgroundTimeExpired() {
        guard isRunning else { return }
        endBackgroundTask()
        guard !BackgroundKeepAlive.shared.isActive else { return }
        pauseForBackground()
    }

    private func endBackgroundTask() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }

    private func finish() {
        endBackgroundTask()
        BackgroundKeepAlive.shared.stop()
        onRunAutoPaused = nil
        currentRecordID = nil
        autoPausedForBackground = false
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
