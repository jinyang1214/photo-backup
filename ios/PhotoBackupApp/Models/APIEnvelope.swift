import Foundation

/// 统一响应包络，对应 openapi.yaml components.schemas.Envelope。
struct APIEnvelope<T: Decodable>: Decodable {
    let code: Int
    let message: String
    let data: T?
}

/// 业务/传输错误，对齐 technical-research.md 7.3 错误码表。
enum APIError: Error, LocalizedError, Equatable {
    case badRequest(String)
    case unauthorized            // 40100：清 token 回 Onboarding 重新配对
    case pairFailed(String)      // 40101：配对码错误/过期/已用
    case forbidden               // 40300
    case notFound                // 40400
    case conflict(String)        // 40900：tus offset 不匹配（重新 HEAD）或配对标识冲突（上报服务端 registered=/got=）
    case tooLarge                // 41300
    case rangeNotSatisfiable     // 41600
    case validationFailed(String)// 42200：sha/size 校验失败，不静默通过
    case rateLimited             // 42900
    case server(String)          // 50000
    case transport(String)       // 网络层（超时/无网络/TLS）
    case decoded(String)         // 响应体无法解析
    case unknownCode(Int, String)

    var errorDescription: String? {
        switch self {
        case .badRequest(let m): return "请求无效：\(m)"
        case .unauthorized: return "登录已失效，请重新配对"
        case .pairFailed(let m): return "配对失败：\(m)"
        case .forbidden: return "没有权限访问该资源"
        case .notFound: return "资源不存在"
        case .conflict(let m): return "上传冲突：\(m)"
        case .tooLarge: return "文件超过服务端上限"
        case .rangeNotSatisfiable: return "下载区间无效"
        case .validationFailed(let m): return "校验失败：\(m)"
        case .rateLimited: return "请求过于频繁，请稍后重试"
        case .server(let m): return "服务端错误：\(m)"
        case .transport(let m): return "网络连接失败：\(m)"
        case .decoded(let m): return "响应解析失败：\(m)"
        case .unknownCode(let c, let m): return "错误 \(c)：\(m)"
        }
    }

    /// 是否值得指数退避重试（ tus 409 走专门的重新 HEAD 流程，不在此列）。
    var isRetryable: Bool {
        switch self {
        case .rateLimited, .server, .transport: return true
        default: return false
        }
    }

    init(code: Int, message: String) {
        switch code {
        case 0: self = .server(message) // 不应出现，由调用方先判断 code == 0
        case 40001: self = .badRequest(message)
        case 40100: self = .unauthorized
        case 40101: self = .pairFailed("配对码无效、已过期或已被使用，请向服务端索取新配对码")
        case 40300: self = .forbidden
        case 40400: self = .notFound
        case 40900: self = .conflict(message)
        case 41300: self = .tooLarge
        case 41600: self = .rangeNotSatisfiable
        case 42200: self = .validationFailed(message)
        case 42900: self = .rateLimited
        case 50000: self = .server(message)
        default: self = .unknownCode(code, message)
        }
    }
}
