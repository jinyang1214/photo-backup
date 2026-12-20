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
            // 进入后台：备份进行中时开启静音音频保活（锁屏也能继续传），并排队系统后台任务。
            if phase == .background {
                if let main = BackupSession.main, main.isRunning, BackgroundKeepAlive.enabled {
                    BackgroundKeepAlive.shared.start()
                }
                BackgroundBackupScheduler.scheduleIfNeeded()
            }
            if phase == .active {
                // 回到前台不再需要保活；若上一轮是「后台时间到」自动暂停的，自动接着传剩余照片。
                BackgroundKeepAlive.shared.stop()
                NotificationCenter.default.post(name: .appDidBecomeActive, object: nil)
                if let main = BackupSession.main, main.isRunning, main.autoPausedForBackground {
                    main.resume()
                }
            }
        }
    }
}
