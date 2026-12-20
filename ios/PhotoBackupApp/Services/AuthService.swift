import Foundation

/// NAS 地址与配对状态。地址存本地配置，token 存 Keychain，二者不混放。
@MainActor
final class AuthService: ObservableObject {
    @Published private(set) var baseURL: String {
        didSet { UserDefaults.standard.set(baseURL, forKey: Keys.baseURL) }
    }
    @Published private(set) var deviceId: String? {
        didSet {
            if let id = deviceId {
                UserDefaults.standard.set(id, forKey: Keys.deviceId)
                try? KeychainStore.save(token: id, account: "deviceId")
            } else {
                UserDefaults.standard.removeObject(forKey: Keys.deviceId)
                KeychainStore.delete(account: "deviceId")
            }
        }
    }
    @Published private(set) var isPaired: Bool = false

    private enum Keys {
        static let baseURL = "nas.baseURL"
        static let deviceId = "auth.deviceId"
    }

    private let network: NetworkService

    init(network: NetworkService = .shared) {
        self.network = network
        self.baseURL = UserDefaults.standard.string(forKey: Keys.baseURL) ?? ""
        self.deviceId = UserDefaults.standard.string(forKey: Keys.deviceId)
            ?? KeychainStore.load(account: "deviceId")
        self.isPaired = KeychainStore.load() != nil
    }

    var token: String? { KeychainStore.load() }

    func configureBaseURL(_ raw: String) {
        baseURL = Self.normalize(raw)
    }

    /// 地址规范化：补 https、去尾斜杠。局域网自签 CA 或 Tailscale 主机名均可。
    static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        if !s.hasPrefix("http://") && !s.hasPrefix("https://") {
            s = "https://" + s
        }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// 地址合法性：host:port 形式，禁止空 host 与非法字符。
    static func isValidAddress(_ raw: String) -> Bool {
        let s = normalize(raw)
        guard let url = URL(string: s), let host = url.host, !host.isEmpty else { return false }
        guard url.port == nil || (1...65535).contains(url.port!) else { return false }
        return !s.contains(" ")
    }

    /// POST /auth/pair：配对码换长期 token，token 仅此一次明文返回，立即写入 Keychain。
    func pair(pairCode: String, deviceName: String) async throws {
        let address = Self.normalize(baseURL)
        guard !address.isEmpty else { throw APIError.badRequest("请先填写 NAS 地址") }
        guard pairCode.count == 6 else { throw APIError.pairFailed("配对码需为 6 位数字") }

        let req = PairRequest(pairCode: pairCode, deviceName: deviceName, deviceId: deviceId)
        let data: PairData = try await network.requestWithoutAuth(
            baseURL: address, path: "/auth/pair", method: "POST", body: req
        )
        try KeychainStore.save(token: data.token)
        deviceId = data.deviceId
        isPaired = true
    }

    /// 重新配对：只清 token，保留设备身份（deviceId），重新配对后仍归属同一设备、历史备份可见。
    func disconnect() {
        KeychainStore.delete()
        isPaired = false
    }

    /// 40100 时由 NetworkService 通知，清 token 回 Onboarding 重新配对。
    func handleUnauthorized() {
        KeychainStore.delete()
        isPaired = false
    }
}
