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
    @State private var showDownloads = false
    @State private var tabSelection = 0

    var body: some View {
        Group {
            if auth.isPaired {
                mainTabs
            } else {
                OnboardingView(vm: OnboardingViewModel(auth: app.auth))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openAssetDetail)) { output in
            if let id = output.object as? String { selection = AssetSelection(id: id) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NetworkService.unauthorizedNotification)) { _ in
            selection = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .openBackupQueue)) { _ in
            tabSelection = 1
        }
        .fullScreenCover(item: $selection) { item in
            NavigationStack {
                DetailView(vm: DetailViewModel(assetID: item.id, baseURL: app.baseURL))
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { self.selection = nil }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                self.showDownloads = true
                            } label: {
                                Image(systemName: "arrow.down.to.line")
                                    .font(.system(size: 20))
                            }
                            .frame(minWidth: 44, minHeight: 44)
                            .accessibilityLabel("下载队列")
                        }
                    }
                    .sheet(isPresented: $showDownloads) {
                        DownloadQueueView(vm: DownloadQueueViewModel(baseURL: app.baseURL))
                    }
            }
        }
    }

    private var mainTabs: some View {
        TabView(selection: $tabSelection) {
            TimelineView(app: app)
                .tag(0)
                .tabItem {
                    Label("照片", systemImage: "calendar")
                }
            BackupQueueView(app: app)
                .tag(1)
                .tabItem {
                    Label("备份", systemImage: "cloud.upload")
                }
            AlbumsView(app: app)
                .tag(2)
                .tabItem {
                    Label("相簿", systemImage: "rectangle.stack")
                }
            SettingsView(vm: SettingsViewModel(auth: app.auth), app: app)
                .tag(3)
                .tabItem {
                    Label("设置", systemImage: "gearshape")
                }
        }
        .tint(DSColor.accent)
    }
}

struct AssetSelection: Identifiable {
    let id: String
}
