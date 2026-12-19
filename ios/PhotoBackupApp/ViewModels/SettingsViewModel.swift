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

    private let auth: AuthService
    private let network: NetworkService

    init(auth: AuthService, network: NetworkService = .shared) {
        self.auth = auth
        self.network = network
        self.address = auth.baseURL
        self.wifiOnly = UserDefaults.standard.object(forKey: "backup.wifiOnly") as? Bool ?? true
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
