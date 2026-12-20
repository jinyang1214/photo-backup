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

/// 最近一次创建/结束实时活动的结果，供设置页自检（例如签名方式不支持实时活动时可直接看到原因）。
/// 不参与备份逻辑，仅记录一条状态文案。
enum LiveActivityDiagnostics {
    static let resultKey = "backup.liveActivity.lastResult"
    static let changed = Notification.Name("babe.liveActivity.statusChanged")
    /// 提示文案里的固定前缀：最近状态。
    static var lastResult: String {
        UserDefaults.standard.string(forKey: resultKey) ?? "尚未开始"
    }

    @MainActor
    static func record(_ text: String) {
        UserDefaults.standard.set(text, forKey: resultKey)
        NotificationCenter.default.post(name: changed, object: nil)
    }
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
            LiveActivityDiagnostics.record("已创建，系统已接收（\(activity?.id.prefix(8) ?? "")）")
        } catch {
            // 用户关闭实时活动、系统限制等：静默降级，不影响备份本身。
            activity = nil
            LiveActivityDiagnostics.record("系统拒绝：\(error.localizedDescription)")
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
        LiveActivityDiagnostics.record("已结束：\(phase)")
    }
}

/// 非隔离调用面：备份编排器无需到处写 #available。
@MainActor
enum BackupLiveBridge {
    static func start(total: Int, target: String) {
        guard LiveActivitySettings.enabled else {
            LiveActivityDiagnostics.record("开关已关闭")
            return
        }
        if #available(iOS 16.1, *) {
            BackupLiveActivityController.start(total: total, target: target)
        } else {
            LiveActivityDiagnostics.record("系统版本低于 iOS 16.1，不支持实时活动")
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
