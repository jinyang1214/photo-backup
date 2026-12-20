import Foundation

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var address: String
    @Published private(set) var isTesting = false
    @Published private(set) var connectionMessage: String?
    @Published private(set) var connectionOK = false
    @Published var wifiOnly: Bool {
        didSet { UserDefaults.standard.set(wifiOnly, forKey: "backup.wifiOnly") }
    }
    /// 同时上传的照片张数：1=串行，最大 4；改动立即持久化，备份启动时读取。
    @Published var concurrency: Int {
        didSet {
            let safe = BackupConcurrency.sanitize(concurrency)
            if safe != concurrency { concurrency = safe }
            UserDefaults.standard.set(safe, forKey: BackupConcurrency.defaultsKey)
        }
    }

    private let auth: AuthService
    private let network: NetworkService

    init(auth: AuthService, network: NetworkService = .shared) {
        self.auth = auth
        self.network = network
        // 显示持久主地址（Tailscale），不显示临时切换的局域网直连地址，避免「测试连接」把主地址覆盖成内网 IP。
        self.address = auth.primaryBaseURL.isEmpty ? auth.baseURL : auth.primaryBaseURL
        self.wifiOnly = UserDefaults.standard.object(forKey: "backup.wifiOnly") as? Bool ?? true
        self.concurrency = BackupConcurrency.current()
    }

    func testConnection() async {
        isTesting = true
        connectionMessage = nil
        let normalized = AuthService.normalize(address)
        do {
            try await network.healthCheck(baseURL: normalized)
            connectionOK = true
            connectionMessage = "连接成功"
            auth.configureBaseURL(normalized)
        } catch {
            connectionOK = false
            connectionMessage = error.localizedDescription
        }
        isTesting = false
    }

    func disconnect() {
        auth.disconnect()
    }
}
