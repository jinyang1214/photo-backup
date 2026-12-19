import XCTest
@testable import BaBe

/// 锁定资源登记的 isLive 指针语义与元数据透传——静态照片若漏传 false 会永久停在 partial。
final class RegisterRequestTests: XCTestCase {

    private func encoded(_ request: RegisterRequest) throws -> [String: Any] {
        let data = try JSONEncoder().encode(request)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testStaticPhotoSendsExplicitFalse() throws {
        let request = RegisterRequest(
            type: .photo, size: 1024, sha256: String(repeating: "a", count: 64), isLive: false
        )
        let json = try encoded(request)
        XCTAssertEqual(json["isLive"] as? Bool, false, "静态照片必须显式 false，否则服务端永久 partial")
    }

    func testLivePhotoSendsExplicitTrue() throws {
        let request = RegisterRequest(
            type: .photo, size: 1024, sha256: String(repeating: "b", count: 64), isLive: true
        )
        XCTAssertEqual(try encoded(request)["isLive"] as? Bool, true)
    }

    func testUnsetIsLiveIsOmittedNotFalse() throws {
        let request = RegisterRequest(type: .photo, size: 1, sha256: String(repeating: "c", count: 64))
        let json = try encoded(request)
        XCTAssertFalse(json.keys.contains("isLive"), "nil 必须完全省略，不能编码成 null 或 false")
    }

    func testOnlyLockedFieldsWhenNoMetadata() throws {
        let request = RegisterRequest(type: .photo, size: 1, sha256: String(repeating: "d", count: 64))
        let json = try encoded(request)
        XCTAssertEqual(Set(json.keys), Set(["type", "size", "sha256"]))
        XCTAssertEqual(json["type"] as? String, "photo")
    }

    func testMetadataIsForwardedVerbatim() throws {
        let request = RegisterRequest(
            type: .pairedVideo,
            size: 4096,
            sha256: String(repeating: "e", count: 64),
            localIdentifier: "ABC/123",
            isLive: true,
            creationDate: "2024-05-01T02:03:04.000000000Z",
            location: "{\"lat\":22.5,\"lng\":114.1}",
            exifJson: "{\"Make\":\"Apple\"}",
            contentIdentifier: "pair-uuid"
        )
        let json = try encoded(request)
        XCTAssertEqual(json["localIdentifier"] as? String, "ABC/123")
        XCTAssertEqual(json["creationDate"] as? String, "2024-05-01T02:03:04.000000000Z")
        XCTAssertEqual(json["location"] as? String, "{\"lat\":22.5,\"lng\":114.1}")
        XCTAssertEqual(json["exifJson"] as? String, "{\"Make\":\"Apple\"}")
        XCTAssertEqual(json["contentIdentifier"] as? String, "pair-uuid")
    }

    func testLocationFormatMatchesDetailViewModelDecoder() throws {
        // DetailViewModel.decodeLocation 解析 {"lat":Double,"lng":Double}，双向契约不得漂移。
        let payload: [String: Double] = ["lat": 22.5431, "lng": 114.0579]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let string = try XCTUnwrap(String(data: data, encoding: .utf8))
        let request = RegisterRequest(
            type: .photo, size: 1, sha256: String(repeating: "f", count: 64), location: string
        )
        let json = try encoded(request)
        let raw = try XCTUnwrap(json["location"] as? String)
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Double])
        XCTAssertEqual(decoded["lat"], 22.5431)
        XCTAssertEqual(decoded["lng"], 114.0579)
    }
}
