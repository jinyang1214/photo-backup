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

/// 系统后台任务调度：用 BGProcessingTask 在 App 未打开时补传未备份照片。
/// 不改动原图导出 / 上传 / 去重链路，只复用同一套 BackupCoordinator。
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
        request.earliestBeginDate = Date().addingTimeInterval(60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // 系统拒绝（未授权后台任务 / 太频繁）时静默跳过，下次进后台再试。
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

        let backupRunner = BackgroundBackupRunner()
        runner = backupRunner
        task.expirationHandler = {
            Task { @MainActor in backupRunner.cancel() }
        }
        let status = await backupRunner.run()
        task.expirationHandler = nil
        runner = nil
        // 系统只在任务完成后才允许申请下一次，保持每天有机会补传。
        scheduleIfNeeded()
        let success = (status == .completed || status == .partial)
        task.setTaskCompleted(success: success)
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

    func run() async -> TransferRecord.Status {
        await auth.resolveEndpoint(force: true)
        let all = photos.fetchAllAssets()
        guard !all.isEmpty else {
            // 没有新照片也算一轮成功，避免后台任务被判定失败而降低调度优先级。
            return .completed
        }
        return await withCheckedContinuation { continuation in
            coordinator.onRunFinished = { status in
                continuation.resume(returning: status)
            }
            if !coordinator.start(assets: all) {
                continuation.resume(returning: .cancelled)
            }
        }
    }

    func cancel() {
        coordinator.cancel()
    }
}
