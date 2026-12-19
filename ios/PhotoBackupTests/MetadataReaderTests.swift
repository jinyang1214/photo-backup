import XCTest
@testable import BaBe

/// 锁定实况配对标识一致性：同一资产两侧必须同一个 UUID，错配必须在上传前拦截。
final class MetadataReaderTests: XCTestCase {

    func testMatchingIdentifiersResolveToSharedValue() throws {
        let resolved = try MetadataReader.resolveContentIdentifier(
            photo: "pair-uuid-001", pairedVideo: "pair-uuid-001"
        )
        XCTAssertEqual(resolved, "pair-uuid-001")
    }

    func testMismatchedIdentifiersThrow() {
        XCTAssertThrowsError(try MetadataReader.resolveContentIdentifier(
            photo: "pair-uuid-001", pairedVideo: "unrelated-video-uuid"
        )) { error in
            guard case MetadataReader.MetadataError.pairingMismatch(let photo, let video) = error else {
                return XCTFail("期望 pairingMismatch，实际：\(error)")
            }
            XCTAssertEqual(photo, "pair-uuid-001")
            XCTAssertEqual(video, "unrelated-video-uuid")
            XCTAssertTrue(error.localizedDescription.contains("停止上传"))
        }
    }

    func testPhotoOnlyFallsBackToPhotoIdentifier() throws {
        // 静态照片：无配套视频，用静态图侧标识（通常 nil）。
        XCTAssertEqual(
            try MetadataReader.resolveContentIdentifier(photo: "photo-only", pairedVideo: nil),
            "photo-only"
        )
    }

    func testVideoOnlyFallsBackToPairedIdentifier() throws {
        // 静态图侧 MakerNote 缺失时回退视频 QuickTime identifier。
        XCTAssertEqual(
            try MetadataReader.resolveContentIdentifier(photo: nil, pairedVideo: "video-only"),
            "video-only"
        )
    }

    func testBothAbsentResolvesNil() throws {
        XCTAssertNil(try MetadataReader.resolveContentIdentifier(photo: nil, pairedVideo: nil))
    }

    // MARK: - 视频资产契约（ADR-012）

    // .video 是必需资源：与服务端 models.IsRequiredType / schema 口径一致。
    func testVideoResourceIsRequiredByDefault() {
        XCTAssertTrue(ResourceType.video.isRequiredByDefault)
        XCTAssertEqual(ResourceType.video.displayName, "视频")
    }

    // 必需资源类型恰好三类：photo / pairedVideo / video（UIUX §7 资源分级 + ADR-012）。
    func testRequiredTypesAreExactlyPhotoPairedVideoVideo() {
        let required = Set(ResourceType.allCases.filter(\.isRequiredByDefault).map(\.rawValue))
        XCTAssertEqual(required, Set<String>(["photo", "pairedVideo", "video"]))
    }
}
