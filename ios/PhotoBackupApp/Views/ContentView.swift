import SwiftUI

/// 根视图：未配对显示 Onboarding；已配对显示 4 Tab + 详情/下载导航。
struct ContentView: View {
    @StateObject private var app = AppState()

    var body: some View {
        // AuthService 是 AppState 内部嵌套的 ObservableObject，直接读 app.auth.isPaired
        // 不会订阅它的变化（配对成功后界面不切换）。交给显式 @ObservedObject 观察的子视图。
        RootView(app: app, auth: app.auth)
    }
}

private struct RootView: View {
    @ObservedObject var app: AppState
    @ObservedObject var auth: AuthService
    @State private var selection: AssetSelection?
    @State private var tabSelection = 0

    var body: some View {
        Group {
            if auth.isPaired {
                mainTabs
            } else {
                OnboardingHost(auth: app.auth)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openAssetDetail)) { output in
            if let target = output.object as? AssetDetailTarget {
                selection = AssetSelection(id: target.assetID, items: target.items)
            } else if let id = output.object as? String {
                // 兼容旧载荷：按云空间清单补齐条目。
                if let asset = app.assets.first(where: { $0.id == id }) {
                    selection = AssetSelection(id: id, items: [PhotoViewerItem(asset: asset, isVideo: app.isVideo(asset))])
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NetworkService.unauthorizedNotification)) { _ in
            selection = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .openBackupQueue)) { _ in
            tabSelection = 1
        }
        .fullScreenCover(item: $selection) { item in
            PhotoDetailPager(
                items: item.items, initialID: item.id,
                baseURL: app.baseURL, token: app.activeToken,
                myDeviceID: app.auth.deviceId
            )
        }
    }

    private var mainTabs: some View {
        TabView(selection: $tabSelection) {
            TimelineView(app: app)
                .tag(0)
                .tabItem {
                    Label("照片", systemImage: "calendar")
                }
            BackupQueueView(
                app: app, auth: app.auth, backup: app.backup,
                history: TransferHistoryStore.shared
            )
                .tag(1)
                .tabItem {
                    Label("备份", systemImage: "cloud.upload")
                }
            SettingsHost(app: app)
                .tag(2)
                .tabItem {
                    Label("设置", systemImage: "gearshape")
                }
        }
        .tint(DSColor.accent)
    }
}

/// 用 @StateObject 持有配对页 ViewModel：若在 body 里每次 new，
/// 配对时 auth.baseURL 变化触发重绘会把输入中的配对码和错误提示全部清空。
private struct OnboardingHost: View {
    @StateObject private var vm: OnboardingViewModel

    @MainActor
    init(auth: AuthService) {
        _vm = StateObject(wrappedValue: OnboardingViewModel(auth: auth))
    }

    var body: some View {
        OnboardingView(vm: vm)
    }
}

/// 同上：设置页 ViewModel 也需跨重绘保持同一实例。
private struct SettingsHost: View {
    @ObservedObject var app: AppState
    @StateObject private var vm: SettingsViewModel

    @MainActor
    init(app: AppState) {
        self.app = app
        _vm = StateObject(wrappedValue: SettingsViewModel(auth: app.auth))
    }

    var body: some View {
        SettingsView(vm: vm, app: app, auth: app.auth)
    }
}

struct AssetSelection: Identifiable {
    let id: String
    var items: [PhotoViewerItem] = []
}

/// 「打开详情」通知载荷：当前浏览列表的全部看图条目（全屏左右滑动切换）+ 被点中的那条 id。
struct AssetDetailTarget {
    let items: [PhotoViewerItem]
    let assetID: String
}
