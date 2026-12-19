import XCTest
@testable import BaBe

/// 锁定健康检查完整路径：唯一正确路径是 /api/v1/health，
/// baseURL 仅为 origin，曾误拼成 /health 导致 404。
final class HealthCheckTests: XCTestCase {

    private final class CaptureProtocol: URLProtocol {
        static var lastURL: URL?

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            Self.lastURL = request.url
            let payload = Data("{\"status\":\"ok\"}".utf8)
            let response = HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: payload)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    func testHealthCheckUsesFullAPIV1Path() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CaptureProtocol.self]
        let network = NetworkService(session: URLSession(configuration: configuration))
        CaptureProtocol.lastURL = nil

        try await network.healthCheck(baseURL: "http://nas.local:8080")

        XCTAssertEqual(
            CaptureProtocol.lastURL?.absoluteString,
            "http://nas.local:8080/api/v1/health"
        )
    }

    func testHealthCheckWithTrailingSlashNormalizedBase() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CaptureProtocol.self]
        let network = NetworkService(session: URLSession(configuration: configuration))
        CaptureProtocol.lastURL = nil

        let normalized = AuthService.normalize("192.168.1.10:8080/")
        XCTAssertEqual(normalized, "https://192.168.1.10:8080")
        try await network.healthCheck(baseURL: normalized)

        XCTAssertEqual(
            CaptureProtocol.lastURL?.absoluteString,
            "https://192.168.1.10:8080/api/v1/health"
        )
    }
}
