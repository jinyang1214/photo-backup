import SwiftUI

@main
struct PhotoBackupApp: App {
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .onChange(of: scenePhase) { phase in
            // 前台约束（AC-14）：App 进入后台时不发起新的全量备份；已发起的 tus 会话可续跑。
            if phase == .background {
                // 不启动新任务。正在进行的 Task 由系统决定，回到前台后 HEAD 查 offset 续传。
            }
            if phase == .active {
                NotificationCenter.default.post(name: .appDidBecomeActive, object: nil)
            }
        }
    }
}
