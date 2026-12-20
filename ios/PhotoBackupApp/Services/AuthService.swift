import Foundation

/// NAS 地址与配对状态。地址存本地配置，token 存 Keychain，二者不混放。
@MainActor
final class AuthService: ObservableObject {
    @Published private(set) var baseURL: String {
        didSet { UserDefaults.standard.set(baseURL, forKey: Keys.baseURL) }
    }
    /// 配对/手填的持久主地址（Tailscale HTTPS）。线路切换只改 baseURL，不改它，也不动配对与数据。
    private(set) var primaryBaseURL: String
    /// 当前是否在用局域网直连（http://<lan-ip>:8080），供设置页展示。
    @Published private(set) var isUsingLAN = false
    /// 服务端 /health 公告的局域网直连候选地址。
    private var lanCandidates: [String]
    private var lastResolveAt: Date = .distantPast
    private var isResolving = false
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
        static let primaryBaseURL = "nas.primaryBaseURL"
        static let lanCandidates = "nas.lanCandidates"
        static let deviceId = "auth.deviceId"
    }

    private let network: NetworkService

    init(network: NetworkService = .shared) {
        self.network = network
        let storedActive = UserDefaults.standard.string(forKey: Keys.baseURL) ?? ""
        let storedPrimary = UserDefaults.standard.string(forKey: Keys.primaryBaseURL) ?? ""
        self.baseURL = storedActive
        self.primaryBaseURL = storedPrimary.isEmpty ? storedActive : storedPrimary
        self.lanCandidates = UserDefaults.standard.stringArray(forKey: Keys.lanCandidates) ?? []
        if storedPrimary.isEmpty && !storedActive.isEmpty {
            UserDefaults.standard.set(storedActive, forKey: Keys.primaryBaseURL)
        }
        self.deviceId = UserDefaults.standard.string(forKey: Keys.deviceId)
            ?? KeychainStore.load(account: "deviceId")
        self.isPaired = KeychainStore.load() != nil
    }

    var token: String? { KeychainStore.load() }

    func configureBaseURL(_ raw: String) {
        let normalized = Self.normalize(raw)
        primaryBaseURL = normalized
        UserDefaults.standard.set(normalized, forKey: Keys.primaryBaseURL)
        isUsingLAN = false
        baseURL = normalized
    }

    /// 线路自适应（只切地址，不改配对与数据）：
    /// 同一 Wi-Fi 下优先直连服务端公告的局域网地址（http://<lan-ip>:8080），
    /// 不可达（离开家 / 未授权本地网络 / 旧服务端无公告）时回退主地址（Tailscale HTTPS）。
    func resolveEndpoint(force: Bool = false) async {
        guard isPaired, !primaryBaseURL.isEmpty else { return }
        if isResolving { return }
        if !force && Date().timeIntervalSince(lastResolveAt) < 8 { return }
        isResolving = true
        defer { isResolving = false }
        lastResolveAt = Date()

        // 1) 已有候选：直接探测局域网直连（0.9s 短超时，不通就当不在家）
        for candidate in lanCandidates where candidate != primaryBaseURL {
            if await network.probeLanUrls(baseURL: candidate, timeout: 0.9) != nil {
                setActive(candidate, lan: true)
                return
            }
        }
        // 2) 局域网不可达：回退主地址，并借 /health 拉取/刷新服务端公告的局域网候选
        if let urls = await network.probeLanUrls(baseURL: primaryBaseURL, timeout: 3.0) {
            let normalized = urls.map(Self.normalize).filter { !$0.isEmpty }
            if normalized != lanCandidates {
                lanCandidates = normalized
                UserDefaults.standard.set(normalized, forKey: Keys.lanCandidates)
            }
            setActive(primaryBaseURL, lan: Self.isLANAddress(primaryBaseURL))
            // 主地址是 Tailscale 域名时：刚拿到候选，立刻再试一轮局域网直连
            for candidate in lanCandidates where candidate != primaryBaseURL {
                if await network.probeLanUrls(baseURL: candidate, timeout: 0.9) != nil {
                    setActive(candidate, lan: true)
                    return
                }
            }
        } else {
            // 主地址也不可达（可能暂时断网）：保留现状，不切坏可用线路
            if lanCandidates.isEmpty { setActive(primaryBaseURL, lan: Self.isLANAddress(primaryBaseURL)) }
        }
    }

    private func setActive(_ url: String, lan: Bool) {
        if baseURL != url { baseURL = url }
        if isUsingLAN != lan { isUsingLAN = lan }
    }

    /// RFC1918 私有 IPv4 或 .local 主机名视为局域网地址。
    static func isLANAddress(_ raw: String) -> Bool {
        guard let host = URL(string: raw)?.host?.lowercased() else { return false }
        if host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        if parts[0] == 10 { return true }
        if parts[0] == 192 && parts[1] == 168 { return true }
        if parts[0] == 172 && (16...31).contains(parts[1]) { return true }
        return false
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
        // 配对成功后立即探测：在家直接切到局域网直连加速上传
        await resolveEndpoint(force: true)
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
