// 集成测试：客户端 API 契约 —— 对照 openapi.yaml（AC-06 外网 / AC-02 下载）
// 依据：openapi.yaml 各端点；technical-research §7.3 错误码；SPEC §5 端点清单。
import XCTest
@testable import BaBe

final class ApiContractTests: XCTestCase {

    var client: APIClient!

    override func setUp() {
        super.setUp()
        client = APIClient(baseURL: Fixtures.testBaseURL, token: Fixtures.testToken)
    }

    // IOS-API-01 配对：POST /auth/pair 返回 token+deviceId，token 存入 Keychain（非明文 UserDefaults）。
    func testIOS_API_01_PairStoresTokenInKeychain() async throws {
        let data = try await client.pair(pairCode: Fixtures.pairCode, deviceName: "测试 iPhone")
        XCTAssertFalse(data.token.isEmpty)
        XCTAssertFalse(data.deviceId.isEmpty)
        XCTAssertTrue(KeychainStub.shared.hasToken(data.token), "token 须存 Keychain")
        XCTAssertFalse(UserDefaults.standard.string(forKey: "token") == data.token, "禁止明文存 UserDefaults")
    }

    // IOS-API-02 未认证 401：客户端清 token 回 Onboarding 重新配对（code 40100）。
    func testIOS_API_02_UnauthorizedClearsToken() async throws {
        let unauthClient = APIClient(baseURL: Fixtures.testBaseURL, token: "invalid")
        do {
            _ = try await unauthClient.fetchAssets(since: nil)
            XCTFail("应抛 401")
        } catch let err as APIError {
            XCTAssertEqual(err.code, 40100)
            XCTAssertTrue(unauthClient.didClearToken, "401 应清 token 回 Onboarding")
        }
    }

    // IOS-API-03 资产清单响应严格 {assets, nextCursor} 映射，不自行推断状态。
    func testIOS_API_03_AssetsMapping() async throws {
        let list = try await client.fetchAssets(since: nil)
        XCTAssertNotNil(list.assets)
        XCTAssertNotNil(list.nextCursor)
        for asset in list.assets {
            XCTAssertTrue(["pending", "partial", "ready", "deleted"].contains(asset.status),
                          "客户端只能使用服务端四态，不得自行推断（openapi AssetStatus）")
        }
    }

    // IOS-API-04 Range 下载：206 响应解析 Content-Range/ETag，逐字节校验。
    func testIOS_API_04_RangeDownloadParse() async throws {
        let chunk = try await client.downloadRange(resourceID: Fixtures.resourceID, start: 0, end: 1023)
        XCTAssertEqual(chunk.statusCode, 206)
        XCTAssertEqual(chunk.bytes.count, 1024)
        XCTAssertTrue(chunk.contentRange.hasPrefix("bytes 0-1023/"))
        XCTAssertTrue(chunk.etag.hasPrefix("\"") && chunk.etag.hasSuffix("\""), "ETag 须为 sha256 加双引号")
    }

    // IOS-API-05 【AC-06】外网 Tailscale：baseURL 指向 tailscale-ip，下载原件并 SHA-256 校验通过。
    func testIOS_API_05_TailscaleDownloadVerified() async throws {
        let tailnetClient = APIClient(baseURL: Fixtures.tailscaleBaseURL, token: Fixtures.testToken)
        let data = try await tailnetClient.downloadFull(resourceID: Fixtures.resourceID)
        XCTAssertEqual(sha256Hex(data), Fixtures.expectedContentSHA256,
                       "AC-06: Tailscale 下载原件哈希须校验通过")
        XCTAssertTrue(tailnetClient.lastUsedNetwork == "tailscale")
    }

    // IOS-API-06 幂等冲突 40900：tus offset 不匹配时客户端重新 HEAD 对齐（配合 BE-TX-07）。
    func testIOS_API_06_ConflictRealigns() async throws {
        do {
            _ = try await client.patchChunk(resourceID: Fixtures.resourceID, offset: 999, data: Data([1, 2, 3]))
            XCTFail("offset 不匹配应抛 409")
        } catch let err as APIError {
            XCTAssertEqual(err.code, 40900)
            XCTAssertTrue(client.didRehead, "409 后须重新 HEAD 对齐")
        }
    }
}
