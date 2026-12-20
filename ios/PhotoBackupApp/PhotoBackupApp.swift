import SwiftUI

@main
struct PhotoBackupApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // 后台任务必须在 App 启动完成前注册，否则系统不会交付 BGProcessingTask。
        BackgroundBackupScheduler.configure()
        Task { @MainActor in
            BackgroundBackupScheduler.scheduleIfNeeded()
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .onChange(of: scenePhase) { phase in
            // 进入后台：申请一次系统后台任务，让未完成的备份有机会继续跑完。
            if phase == .background {
                BackgroundBackupScheduler.scheduleIfNeeded()
            }
            if phase == .active {
                NotificationCenter.default.post(name: .appDidBecomeActive, object: nil)
                BackgroundBackupScheduler.scheduleIfNeeded()
            }
        }
    }
}
