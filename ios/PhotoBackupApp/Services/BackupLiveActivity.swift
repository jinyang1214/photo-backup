import Foundation
import ActivityKit

/// 灵动岛 / 锁屏实时活动开关（默认开启）。
/// 纯本地 ActivityKit 更新：不需要 APNs 推送证书，也不改动备份链路。
enum LiveActivitySettings {
    static let enabledKey = "backup.liveActivity.enabled"

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }
}

@available(iOS 16.1, *)
struct BackupLiveAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// 备份中 / 已暂停 / 已完成 / 部分完成 / 失败 / 已取消
        var phase: String
        var completed: Int
        var total: Int
        /// 当前正在处理的文件与资源进度（截取短文案，避免超过 4KB 负载上限）。
        var detail: String
        var speed: String
        var failed: Int
    }

    /// 写入目标：家中备机 / 公司主机 / 双写。
    var target: String
}

/// 真正调用 ActivityKit 的实现，整体限制在 iOS 16.1+。
@available(iOS 16.1, *)
@MainActor
private enum BackupLiveActivityController {
    private static var activity: Activity<BackupLiveAttributes>?
    private static var lastUpdate: Date = .distantPast

    static func start(total: Int, target: String) {
        guard LiveActivitySettings.enabled, activity == nil else { return }
        let attributes = BackupLiveAttributes(target: target)
        let state = BackupLiveAttributes.ContentState(
            phase: "备份中", completed: 0, total: total,
            detail: "准备原图…", speed: "", failed: 0
        )
        do {
            // pushType: nil = 本地实时活动，不依赖服务端推送。
            activity = try Activity<BackupLiveAttributes>.request(
                attributes: attributes, contentState: state, pushType: nil
            )
            lastUpdate = Date()
        } catch {
            // 用户关闭实时活动、系统限制等：静默降级，不影响备份本身。
            activity = nil
        }
    }

    static func update(
        phase: String? = nil,
        completed: Int? = nil,
        total: Int? = nil,
        detail: String? = nil,
        speed: String? = nil,
        failed: Int? = nil,
        force: Bool = false
    ) {
        guard LiveActivitySettings.enabled, let activity else { return }
        let now = Date()
        if !force, now.timeIntervalSince(lastUpdate) < 0.5 { return }
        lastUpdate = now
        let old = activity.contentState
        let state = BackupLiveAttributes.ContentState(
            phase: phase ?? old.phase,
            completed: completed ?? old.completed,
            total: total ?? old.total,
            detail: String((detail ?? old.detail).prefix(48)),
            speed: speed ?? old.speed,
            failed: failed ?? old.failed
        )
        Task { await activity.update(using: state) }
    }

    static func end(phase: String) {
        guard let activity else { return }
        let old = activity.contentState
        let state = BackupLiveAttributes.ContentState(
            phase: phase, completed: old.completed, total: old.total,
            detail: "\(old.completed)/\(old.total) 张 · \(phase)", speed: "", failed: old.failed
        )
        Task { await activity.end(using: state, dismissalPolicy: .immediate) }
        Self.activity = nil
        lastUpdate = .distantPast
    }
}

/// 非隔离调用面：备份编排器无需到处写 #available。
@MainActor
enum BackupLiveBridge {
    static func start(total: Int, target: String) {
        guard LiveActivitySettings.enabled else { return }
        if #available(iOS 16.1, *) {
            BackupLiveActivityController.start(total: total, target: target)
        }
    }

    static func update(
        phase: String? = nil,
        completed: Int? = nil,
        total: Int? = nil,
        detail: String? = nil,
        speed: String? = nil,
        failed: Int? = nil,
        force: Bool = false
    ) {
        guard LiveActivitySettings.enabled else { return }
        if #available(iOS 16.1, *) {
            BackupLiveActivityController.update(
                phase: phase, completed: completed, total: total,
                detail: detail, speed: speed, failed: failed, force: force
            )
        }
    }

    static func end(phase: String) {
        if #available(iOS 16.1, *) {
            BackupLiveActivityController.end(phase: phase)
        }
    }
}
