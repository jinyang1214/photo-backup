import Foundation

/// 所有 /api/v1 调用的单一出口：注入 Bearer、解包 Envelope、按错误码映射。
/// 40100 通过 NotificationCenter 广播，由 AuthService 清 token 回 Onboarding。
final class NetworkService {
    static let shared = NetworkService()
    static let unauthorizedNotification = Notification.Name("api.unauthorized")
    /// 传输层失败（超时/断线/连不上）：用于触发线路重探，局域网不可达时自动回退 Tailscale。
    static let transportFailedNotification = Notification.Name("api.transportFailed")

    private let session: URLSession
    /// tus 分片专用会话：32KB 分片正常 1-3 秒传完，60 秒等不到响应即判定卡死并触发 HEAD 对齐重试；
    /// 总资源时长放宽到 1 小时，避免慢链路被会话级超时提前砍断。
    private let tusSession: URLSession
    private let encoder: JSONEncoder

    init(session: URLSession = .shared) {
        self.session = session
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 3600
        config.waitsForConnectivity = false
        self.tusSession = URLSession(configuration: config)
        self.encoder = JSONEncoder()
    }

    // MARK: - 业务端点（带鉴权）

    /// - Parameter token: 显式传入时使用该凭证（如备用云端 token）且 401 不清主登录态；
    ///   nil 时使用主云端 Keychain token，401 走全局登出通知。
    func request<T: Decodable>(
        baseURL: String,
        path: String,
        method: String = "GET",
        query: [URLQueryItem]? = nil,
        body: (any Encodable)? = nil,
        token explicitToken: String? = nil
    ) async throws -> T {
        let token = explicitToken ?? KeychainStore.load()
        guard let token else { throw APIError.unauthorized }
        let (data, response) = try await send(
            baseURL: baseURL, path: "/api/v1" + path, method: method, query: query,
            body: body, token: token, extraHeaders: nil,
            interceptUnauthorized: explicitToken == nil
        )
        return try decodeEnvelope(data, response: response)
    }

    /// 云空间分页同步专用：把单页 GET 放进 detached Task 里执行，**不受外层 Swift 任务取消影响**。
    /// 背景：SwiftUI 的 .task / .refreshable 在视图重建、切页、松手刷新时会取消所在 Task，
    /// 进行中的 URLSession 请求随即以 cancelled(-999) 中断——表现为「第一页显示出来了，
    /// 翻第二页时同步失败：cancelled」。放到 detached 里后，外层取消也阻止不了每页取回。
    func requestPersistent<T: Decodable>(
        baseURL: String,
        path: String,
        query: [URLQueryItem]? = nil,
        token explicitToken: String? = nil
    ) async throws -> T {
        let token = explicitToken ?? KeychainStore.load()
        guard let token else { throw APIError.unauthorized }
        let fullPath = "/api/v1" + path
        let result: (data: Data, status: Int)
        do {
            result = try await Task.detached(priority: .userInitiated) { () -> (Data, Int) in
                guard var components = URLComponents(string: baseURL + fullPath) else {
                    throw APIError.badRequest("URL 构造失败")
                }
                components.queryItems = query
                guard let url = components.url else { throw APIError.badRequest("URL 构造失败") }
                var req = URLRequest(url: url)
                req.httpMethod = "GET"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue("no-store", forHTTPHeaderField: "Cache-Control")
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard let http = resp as? HTTPURLResponse else { throw APIError.transport("响应不是 HTTP") }
                return (data, http.statusCode)
            }.value
        } catch let e as APIError {
            throw e
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
        if result.status == 401 && explicitToken == nil {
            NotificationCenter.default.post(name: Self.unauthorizedNotification, object: nil)
            throw APIError.unauthorized
        }
        return try decodeEnvelope(result.data, response: nil)
    }

    /// 取原始字节（服务端预生成缩略图等）：不走 Envelope，返回 HTTP 状态码供调用方处理 404 回退。
    func requestRaw(
        baseURL: String,
        path: String,
        token explicitToken: String? = nil
    ) async throws -> (data: Data, status: Int) {
        let token = explicitToken ?? KeychainStore.load()
        guard let token else { throw APIError.unauthorized }
        guard let components = URLComponents(string: baseURL + "/api/v1" + path),
              let url = components.url else {
            throw APIError.badRequest("URL 构造失败")
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw APIError.transport("响应不是 HTTP") }
            return (data, http.statusCode)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
    }

    // MARK: - 配对端点（无鉴权）

    func requestWithoutAuth<T: Decodable>(
        baseURL: String,
        path: String,
        method: String = "POST",
        body: (any Encodable)? = nil
    ) async throws -> T {
        // 配对端点失败时服务端同样回 HTTP 401（业务码 40101 配对码无效），
        // 不能按「登录失效」处理，否则会误删刚存好的 token 并清空配对状态。
        let (data, response) = try await send(
            baseURL: baseURL, path: "/api/v1" + path, method: method, query: nil,
            body: body, token: nil, extraHeaders: nil, interceptUnauthorized: false
        )
        return try decodeEnvelope(data, response: response)
    }

    /// 健康检查唯一正确完整路径为 /api/v1/health（routes.go engine.GET("/api/v1/health")、
    /// SPEC §12；openapi servers base=/api/v1 + path=/health）。不走 Envelope 包络、无需鉴权。
    /// baseURL 是 origin（由 AuthService.normalize 补 scheme、去尾斜杠），所以这里必须带 /api/v1。
    func healthCheck(baseURL: String) async throws {
        let (data, response) = try await send(
            baseURL: baseURL, path: "/api/v1/health", method: "GET", query: nil,
            body: nil, token: nil, extraHeaders: nil, interceptUnauthorized: false
        )
        guard response.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["status"] as? String == "ok" else {
            throw APIError.server("健康检查未通过")
        }
    }

    /// 快速探测地址是否可达；可达时返回服务端公告的局域网直连地址（/api/v1/health 的 lanUrls，旧服务端无此字段返回空数组）。
    /// 使用独立短超时会话，不占用业务请求配置；不可达返回 nil。
    func probeLanUrls(baseURL: String, timeout: TimeInterval) async -> [String]? {
        guard !baseURL.isEmpty, let url = URL(string: baseURL + "/api/v1/health") else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let probe = URLSession(configuration: config)
        defer { probe.finishTasksAndInvalidate() }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        do {
            let (data, resp) = try await probe.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json["status"] as? String == "ok" else { return nil }
            return json["lanUrls"] as? [String] ?? []
        } catch {
            return nil
        }
    }

    // MARK: - tus 传输层（需返回原始 header，不走 Envelope）

    func tusRequest(
        absoluteURL: URL,
        method: String,
        headers: [String: String],
        body: Data?,
        token explicitToken: String? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: absoluteURL)
        req.httpMethod = method
        if let token = explicitToken ?? KeychainStore.load() {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        headers.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
        req.httpBody = body
        do {
            let (data, resp) = try await tusSession.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw APIError.transport("响应不是 HTTP")
            }
            if http.statusCode == 401 {
                if explicitToken == nil {
                    NotificationCenter.default.post(name: Self.unauthorizedNotification, object: nil)
                }
                throw APIError.unauthorized
            }
            return (data, http)
        } catch let e as APIError {
            throw e
        } catch {
            NotificationCenter.default.post(name: Self.transportFailedNotification, object: nil)
            throw APIError.transport(error.localizedDescription)
        }
    }

    // MARK: - 内部

    private func send(
        baseURL: String,
        path: String,
        method: String,
        query: [URLQueryItem]?,
        body: (any Encodable)?,
        token: String?,
        extraHeaders: [String: String]?,
        interceptUnauthorized: Bool = true
    ) async throws -> (Data, HTTPURLResponse) {
        guard var components = URLComponents(string: baseURL + path) else {
            throw APIError.badRequest("URL 构造失败")
        }
        components.queryItems = query
        guard let url = components.url else { throw APIError.badRequest("URL 构造失败") }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        extraHeaders?.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
        if let body {
            do { req.httpBody = try encoder.encode(AnyEncodable(body)) }
            catch { throw APIError.badRequest("请求体编码失败") }
        }

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw APIError.transport("响应不是 HTTP")
            }
            if http.statusCode == 401 && interceptUnauthorized {
                NotificationCenter.default.post(name: Self.unauthorizedNotification, object: nil)
                throw APIError.unauthorized
            }
            return (data, http)
        } catch let e as APIError {
            throw e
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
    }

    private func decodeEnvelope<T: Decodable>(_ data: Data, response: HTTPURLResponse? = nil) throws -> T {
        let envelope: APIEnvelope<T>
        do {
            // 每次解码用独立 JSONDecoder：分页请求在后台任务里执行，避免共享解码器并发使用。
            envelope = try JSONDecoder().decode(APIEnvelope<T>.self, from: data)
        } catch {
            throw APIError.decoded("响应解析失败：\(error.localizedDescription)")
        }
        guard envelope.code == 0 else {
            throw APIError(code: envelope.code, message: envelope.message)
        }
        guard let value = envelope.data else {
            throw APIError.decoded("响应缺少 data 字段")
        }
        return value
    }
}

/// 型擦除包装，使 (any Encodable) 可被 JSONEncoder 编码。
private struct AnyEncodable: Encodable {
    let value: any Encodable
    init(_ value: any Encodable) { self.value = value }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}
