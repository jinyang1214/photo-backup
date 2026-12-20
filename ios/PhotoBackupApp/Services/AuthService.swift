import Foundation

/// 照片写入目标（设置页可选）：
/// - backupOnly：只写备机（家中电脑，作为唯一存储）；云空间展示/删除/还原也以备机为准；
/// - both：主机 + 备机同时写（双活）；云空间以主机为准；
/// - hostOnly：只写主机（公司电脑）。
enum UploadTarget: String, CaseIterable, Identifiable {
    case backupOnly
    case both
    case hostOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .backupOnly: return "仅备机（家中存储）"
        case .both: return "主机 + 备机（双写）"
        case .hostOnly: return "仅主机（公司电脑）"
        }
    }
}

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

    // MARK: - 备用云端（同局域网第二台电脑，双活双写）

    /// 备机地址（仅局域网 http://<ip>:8080）；空串 = 未配置备机。
    @Published private(set) var backupBaseURL: String = ""
    @Published private(set) var backupDeviceId: String?
    /// 备机最近一次探测是否可达（离线时不双写，仅同步主机）。
    @Published private(set) var backupCloudOnline = false

    private static let backupURLKey = "nas.backupBaseURL"
    private static let backupDeviceKey = "auth.backupDeviceId"
    private static let backupDeviceAccount = "backupDeviceId"
    private static let backupTokenAccount = "backup"
    private static let uploadTargetKey = "backup.uploadTarget"

    /// 写入目标，默认仅备机（家中电脑存储）：一旦配好备机，备份与云空间都以它为唯一存储；
    /// 未配置备机时自动退回主机，不影响首次使用。
    @Published private(set) var uploadTarget: UploadTarget = .backupOnly

    /// 生效的写入目标：未配置备机时「仅备机」自动按主机执行。
    var effectiveUploadTarget: UploadTarget {
        if uploadTarget == .backupOnly && !hasBackupCloud { return .hostOnly }
        return uploadTarget
    }

    /// 当前云空间读取/删除/还原是否走备机（仅备机模式下以家中电脑为存储）。
    var isBackupStorageActive: Bool { effectiveUploadTarget == .backupOnly }

    /// 当前活动云端的地址与凭证：云空间列表、统计、详情、下载、删除统一使用。
    /// token 为 nil 时沿用主云端 Keychain 凭证；非 nil 为备机显式凭证（401 不会清主登录）。
    var activeBaseURL: String { isBackupStorageActive ? backupBaseURL : baseURL }
    var activeToken: String? { isBackupStorageActive ? backupToken : nil }

    func setUploadTarget(_ target: UploadTarget) {
        if uploadTarget != target { uploadTarget = target }
        UserDefaults.standard.set(target.rawValue, forKey: Self.uploadTargetKey)
    }

    var hasBackupCloud: Bool {
        !backupBaseURL.isEmpty && KeychainStore.load(account: Self.backupTokenAccount) != nil
    }

    var backupToken: String? { KeychainStore.load(account: Self.backupTokenAccount) }

    /// 备机地址规范化：局域网设备默认明文 http（主地址默认 https，二者独立）。
    static func normalizeLAN(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        if !s.hasPrefix("http://") && !s.hasPrefix("https://") {
            s = "http://" + s
        }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// 配对备用云端：独立 token / deviceId，与主云端互不影响；主云端凭证与配对不动。
    /// 备机服务端需在同一局域网且已启动（监听 8080）；地址形如 192.168.0.120:8080。
    func pairBackupCloud(address rawAddress: String, pairCode: String, deviceName: String) async throws {
        let address = Self.normalizeLAN(rawAddress)
        guard !address.isEmpty, Self.isValidAddress(address) else {
            throw APIError.badRequest("请填写有效的备机地址（如 192.168.0.120:8080）")
        }
        guard pairCode.count == 6, pairCode.allSatisfy(\.isNumber) else {
            throw APIError.pairFailed("配对码需为 6 位数字")
        }
        // 先短超时探测可达性，避免地址填错时干等 60s 超时。
        guard await network.probeLanUrls(baseURL: address, timeout: 1.5) != nil else {
            throw APIError.transport("备机不可达：请确认第二台电脑已运行备机程序，且手机与它在同一 Wi-Fi")
        }
        let req = PairRequest(pairCode: pairCode, deviceName: deviceName, deviceId: backupDeviceId)
        let data: PairData = try await network.requestWithoutAuth(
            baseURL: address, path: "/auth/pair", method: "POST", body: req
        )
        try KeychainStore.save(token: data.token, account: Self.backupTokenAccount)
        backupDeviceId = data.deviceId
        UserDefaults.standard.set(data.deviceId, forKey: Self.backupDeviceKey)
        try? KeychainStore.save(token: data.deviceId, account: Self.backupDeviceAccount)
        backupBaseURL = address
        UserDefaults.standard.set(address, forKey: Self.backupURLKey)
        backupCloudOnline = true
    }

    /// 移除备机配置（只清备机 token 与地址，主云端不受影响；保留备机 deviceId 便于重配沿用同一设备）。
    func removeBackupCloud() {
        KeychainStore.delete(account: Self.backupTokenAccount)
        UserDefaults.standard.removeObject(forKey: Self.backupURLKey)
        backupBaseURL = ""
        backupCloudOnline = false
    }

    /// 探测备机是否在线（局域网）；不可达只表示本次不双写，不视为错误。
    @discardableResult
    func probeBackupCloud() async -> Bool {
        guard hasBackupCloud else {
            if backupCloudOnline { backupCloudOnline = false }
            return false
        }
        let online = await network.probeLanUrls(baseURL: backupBaseURL, timeout: 0.9) != nil
        if backupCloudOnline != online { backupCloudOnline = online }
        return online
    }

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
        self.backupBaseURL = UserDefaults.standard.string(forKey: Self.backupURLKey) ?? ""
        self.backupDeviceId = UserDefaults.standard.string(forKey: Self.backupDeviceKey)
            ?? KeychainStore.load(account: Self.backupDeviceAccount)
        self.deviceId = UserDefaults.standard.string(forKey: Keys.deviceId)
            ?? KeychainStore.load(account: "deviceId")
        self.isPaired = KeychainStore.load() != nil
        self.uploadTarget = UploadTarget(rawValue: UserDefaults.standard.string(forKey: Self.uploadTargetKey) ?? "")
            ?? .backupOnly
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
