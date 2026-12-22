import Foundation
import BackgroundTasks
import Network
import UIKit

/// 后台自动备份开关。默认开启；复用设置页已有的「仅 WiFi 上传」作为网络条件。
enum AutoBackupSettings {
    static let enabledKey = "backup.auto.enabled"

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var wifiOnly: Bool {
        UserDefaults.standard.object(forKey: "backup.wifiOnly") as? Bool ?? true
    }
}

/// 一次后台运行的结果：跑完（含成功/部分/失败/取消）或系统预算用尽自动暂停。
private enum BackgroundRunOutcome {
    case finished(TransferRecord.Status)
    case autoPaused
}

/// 检查续体只 resume 一次（完成回调与自动暂停回调可能竞争）。
private final class OutcomeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<BackgroundRunOutcome, Never>?

    init(_ continuation: CheckedContinuation<BackgroundRunOutcome, Never>) {
        self.continuation = continuation
    }

    func resume(_ outcome: BackgroundRunOutcome) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: outcome)
    }
}

/// 系统后台任务调度：用 BGProcessingTask 在 App 未打开时补传未备份照片。
/// 不改动原图导出 / 上传 / 去重链路，只复用同一套 BackupCoordinator。
/// 若前台主备份器正处于「后台时间到自动暂停」状态，优先接管同一轮继续跑，避免两个会话重复上传。
@MainActor
enum BackgroundBackupScheduler {
    static let taskIdentifier = "com.personal.photobackup.autobackup"
    private static var runner: BackgroundBackupRunner?

    /// 必须在 App 启动完成前注册（PhotoBackupApp.init）。
    static func configure() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: nil) { task in
            Task { @MainActor in
                await handle(task)
            }
        }
    }

    /// 申请下一次后台执行机会；多次调用会覆盖上一次，不会堆积任务。
    static func scheduleIfNeeded() {
        guard AutoBackupSettings.enabled, hasPairing() else { return }
        let request = BGProcessingTaskRequest(identifier: taskIdentifier)
        request.requiresNetworkConnectivity = true
        // 不要求外接电源：插电时系统更容易放行，但没插电也允许尝试。
        request.requiresExternalPower = false
        // 不设最小延迟：一进后台就排队，系统有预算时尽快接管被暂停的那一轮。
        request.earliestBeginDate = Date()
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // 系统拒绝（已有待处理请求 / 太频繁）时静默跳过，下次进后台再试。
        }
    }

    private static func hasPairing() -> Bool {
        KeychainStore.load() != nil
    }

    private static func handle(_ task: BGTask) async {
        guard AutoBackupSettings.enabled, hasPairing() else {
            task.setTaskCompleted(success: true)
            return
        }
        // 前台已有 UI 备份时不重复跑；交给下一次后台机会。
        if UIApplication.shared.applicationState == .active {
            scheduleIfNeeded()
            task.setTaskCompleted(success: true)
            return
        }
        // 尊重「仅 WiFi 上传」，避免后台走蜂窝流量。
        if AutoBackupSettings.wifiOnly, !(await isOnWiFi()) {
            scheduleIfNeeded()
            task.setTaskCompleted(success: true)
            return
        }

        // 1) 优先接管前台主备份器里被系统打断的那一轮（同一份进度、同一条记录）。
        if let main = BackupSession.main, main.isRunning {
            // 用户手动暂停的不在后台偷偷继续。
            guard main.autoPausedForBackground else {
                scheduleIfNeeded()
                task.setTaskCompleted(success: true)
                return
            }
            task.expirationHandler = {
                Task { @MainActor in main.pauseForBackground() }
            }
            let outcome = await withCheckedContinuation { (continuation: CheckedContinuation<BackgroundRunOutcome, Never>) in
                let once = OutcomeOnce(continuation)
                main.onRunFinished = { status in once.resume(.finished(status)) }
                main.onRunAutoPaused = { once.resume(.autoPaused) }
                main.resume()
            }
            task.expirationHandler = nil
            main.onRunFinished = nil
            main.onRunAutoPaused = nil
            scheduleIfNeeded()
            switch outcome {
            case .finished(let status):
                task.setTaskCompleted(success: status == .completed || status == .partial)
            case .autoPaused:
                // 后台预算再次用尽：主备份器已保留现场并停在暂停态，等回前台或下一次机会。
                task.setTaskCompleted(success: true)
            }
            return
        }

        // 2) 主备份器不在跑（前台没点过、或进程被系统重新拉起）：独立跑一轮补传剩余照片。
        let backgroundRunner = BackgroundBackupRunner()
        runner = backgroundRunner
        task.expirationHandler = {
            Task { @MainActor in backgroundRunner.pauseForBackground() }
        }
        let outcome = await withCheckedContinuation { (continuation: CheckedContinuation<BackgroundRunOutcome, Never>) in
            backgroundRunner.start { result in
                continuation.resume(returning: result)
            }
        }
        task.expirationHandler = nil
        runner = nil
        // 系统只在任务完成后才允许申请下一次，保持每天有机会补传。
        scheduleIfNeeded()
        switch outcome {
        case .finished(let status):
            // 没有新照片也算成功，避免后台任务被判定失败而降低调度优先级。
            task.setTaskCompleted(success: status != .failed)
        case .autoPaused:
            task.setTaskCompleted(success: true)
        }
    }

    private static func isOnWiFi() async -> Bool {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            let queue = DispatchQueue(label: "babe.autobackup.wifi")
            let once = WiFiResumeOnce()
            monitor.pathUpdateHandler = { path in
                once.run {
                    monitor.cancel()
                    continuation.resume(returning: path.usesInterfaceType(.wifi))
                }
            }
            monitor.start(queue: queue)
        }
    }
}

/// NWPathMonitor 可能连续回调多次，这里保证 continuation 只 resume 一次。
private final class WiFiResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ body: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return }
        done = true
        body()
    }
}

/// 后台一次性备份运行器：独立持有配对与相册服务，生命周期与 UI 无关。
@MainActor
private final class BackgroundBackupRunner {
    private let auth = AuthService()
    private let photos = PhotosService()
    private lazy var coordinator = BackupCoordinator(auth: auth, photos: photos)
    private var onOutcome: ((BackgroundRunOutcome) -> Void)?
    /// 系统在准备阶段（解析线路/枚举相册）就收回了预算：不要再启动本轮。
    private var aborted = false

    func start(completion: @escaping (BackgroundRunOutcome) -> Void) {
        onOutcome = completion
        Task { @MainActor in
            // 快速跳过：上次成功备份后照片库没有新增/修改（变更令牌有效且变更集为空）→ 无需连网。
            // 令牌缺失/过期/解析失败返回 nil，继续走下面的全量对账流程。
            if let changes = IncrementalSyncService.pendingLocalChanges(),
               changes.insertedIDs.isEmpty, changes.updatedIDs.isEmpty {
                emit(.finished(.completed))
                return
            }
            await auth.resolveEndpoint(force: true)
            guard !aborted, !Task.isCancelled else { return }
            let all = photos.fetchAllAssets()
            guard !all.isEmpty else {
                emit(.finished(.completed))
                return
            }
            guard !aborted, !Task.isCancelled else { return }
            coordinator.onRunFinished = { [weak self] status in
                self?.emit(.finished(status))
            }
            coordinator.onRunAutoPaused = { [weak self] in
                self?.emit(.autoPaused)
            }
            if !coordinator.start(assets: all) {
                emit(.finished(.cancelled))
            }
        }
    }

    /// BGTask 预算用尽：优雅暂停并结束等待；已完成的照片服务端已 ready，下次只补剩余项。
    func pauseForBackground() {
        guard !aborted else { return }
        if coordinator.isRunning {
            coordinator.pauseForBackground()
        } else {
            aborted = true
            emit(.autoPaused)
        }
    }

    private func emit(_ outcome: BackgroundRunOutcome) {
        let callback = onOutcome
        onOutcome = nil
        callback?(outcome)
    }
}
