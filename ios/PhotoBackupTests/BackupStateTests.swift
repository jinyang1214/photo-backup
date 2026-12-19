import XCTest
@testable import BaBe

/// 七态派生规则单元测试，逐条对应 UIUX.md 67-77 / technical-research.md 9.5 权威表。
final class BackupStateTests: XCTestCase {

    private func asset(_ status: AssetStatus, isLive: Bool = true) -> Asset {
        Asset(
            id: "a-1", deviceId: "d-1", localIdentifier: "L0/001",
            status: status, isLive: isLive, creationDate: nil, location: nil,
            exifJson: nil, contentIdentifier: nil, sha256: nil, updatedAt: nil
        )
    }

    private func resource(_ type: ResourceType, _ status: ResourceStatus,
                          offset: Int64 = 0, required: Bool = true) -> Resource {
        Resource(
            id: "\(type.rawValue)-\(status.rawValue)", assetId: "a-1", type: type,
            size: 1000, sha256: "abc", status: status, offset: offset,
            storagePath: nil, isRequired: required
        )
    }

    // 优先级1：必需资源 failed → 错误（即使 asset.status=ready）
    func testPriority1_requiredResourceFailedWinsOverAll() {
        let state = BackupState.derive(
            asset: asset(.ready),
            resources: [resource(.photo, .ready), resource(.pairedVideo, .failed)]
        )
        XCTAssertEqual(state, .error)
        XCTAssertEqual(state.symbolName, "exclamationmark.triangle.fill")
    }

    // 优先级1 边界：可选资源 failed 不冒泡为错误（AC-10）
    func testOptionalResourceFailedDoesNotBubble() {
        let state = BackupState.derive(
            asset: asset(.ready),
            resources: [
                resource(.photo, .ready),
                resource(.pairedVideo, .ready),
                resource(.adjustmentData, .failed, required: false)
            ]
        )
        XCTAssertEqual(state, .done)
    }

    // 优先级2：deleted → 不会备份
    func testPriority2_deleted() {
        let state = BackupState.derive(asset: asset(.deleted), resources: [])
        XCTAssertEqual(state, .notBackedUp)
        XCTAssertEqual(state.symbolName, "minus.circle")
    }

    // 优先级3：必需资源全部 ready → 已完成
    func testPriority3_allRequiredReady() {
        let state = BackupState.derive(
            asset: asset(.ready),
            resources: [resource(.photo, .ready), resource(.pairedVideo, .ready)]
        )
        XCTAssertEqual(state, .done)
        XCTAssertEqual(state.symbolName, "cloud.checkmark.fill")
    }

    // 优先级4：partial 且无 uploading → 部分备份（零丢失核心可视化，禁止全绿）
    func testPriority4_partialIsDistinctFromUploading() {
        let state = BackupState.derive(
            asset: asset(.partial),
            resources: [resource(.photo, .ready), resource(.pairedVideo, .pending)]
        )
        XCTAssertEqual(state, .partial)
        XCTAssertEqual(state.symbolName, "photo.stack.badge.questionmark")
    }

    // 优先级5：uploading 且 offset>0 → 备份中
    func testPriority5_uploadingWithProgress() {
        let state = BackupState.derive(
            asset: asset(.pending),
            resources: [resource(.photo, .ready), resource(.pairedVideo, .uploading, offset: 512)]
        )
        XCTAssertEqual(state, .uploading)
        XCTAssertEqual(state.symbolName, "cloud.upload")
    }

    // 优先级4 优先于 5 的边界：partial + uploading → 备份中（规则4条件是"且无 uploading"）
    func testPartialWithUploadingFallsToUploading() {
        let state = BackupState.derive(
            asset: asset(.partial),
            resources: [resource(.photo, .ready), resource(.pairedVideo, .uploading, offset: 1)]
        )
        XCTAssertEqual(state, .uploading)
    }

    // 优先级6：已建 tus 会话 offset=0 → 准备备份
    func testPriority6_preparing() {
        let state = BackupState.derive(
            asset: asset(.pending),
            resources: [resource(.photo, .pending), resource(.pairedVideo, .uploading, offset: 0)]
        )
        XCTAssertEqual(state, .preparing)
        XCTAssertEqual(state.symbolName, "clock")
    }

    // 优先级7：pending 无会话 → 侦测中
    func testPriority7_detecting() {
        let state = BackupState.derive(asset: asset(.pending), resources: [])
        XCTAssertEqual(state, .detecting)
        XCTAssertEqual(state.symbolName, "cloud.slash")
    }

    // 服务端 failedItems 标记（网格未加载资源清单时的降级）
    func testServerReportedFailureFallback() {
        let state = BackupState.derive(asset: asset(.ready), resources: nil, serverReportsFailure: true)
        XCTAssertEqual(state, .error)
    }

    // 定性验证：isVerified 只认必需资源全 ready
    func testIsVerifiedRequiresAllRequiredReady() {
        let good = [resource(.photo, .ready), resource(.pairedVideo, .ready)]
        XCTAssertTrue(BackupState.isVerified(asset: asset(.ready), resources: good))
        let bad = [resource(.photo, .ready), resource(.pairedVideo, .pending)]
        XCTAssertFalse(BackupState.isVerified(asset: asset(.partial), resources: bad))
    }

    // VoiceOver 文案非空（不靠颜色单一传达）
    func testAccessibilityLabelsNonEmpty() {
        for state in BackupState.allCases {
            XCTAssertFalse(state.accessibilityLabel.isEmpty)
            XCTAssertFalse(state.symbolName.isEmpty)
        }
    }

    // MARK: - 视频资产契约（ADR-012 / VIDEO-01~09）

    // 单个 .video ready 即为已完成：视频不是 Live Photo，不需 pairedVideo 占位。
    func testVideoAssetSingleRequiredResourceIsDone() {
        let a = asset(.ready, isLive: false)
        let state = BackupState.derive(asset: a, resources: [resource(.video, .ready)])
        XCTAssertEqual(state, .done)
        XCTAssertTrue(BackupState.isVerified(asset: a, resources: [resource(.video, .ready)]))
    }

    // 视频必需资源 failed 必须冒泡为错误态（AC-10 口径对视频同样成立）。
    func testVideoAssetFailedRequiredResourceIsError() {
        let state = BackupState.derive(
            asset: asset(.pending, isLive: false), resources: [resource(.video, .failed)]
        )
        XCTAssertEqual(state, .error)
    }

    // 视频上传中（offset > 0）显示备份中，未被误判为实况的 partial。
    func testVideoAssetUploadingShowsUploading() {
        let state = BackupState.derive(
            asset: asset(.pending, isLive: false),
            resources: [resource(.video, .uploading, offset: 512)]
        )
        XCTAssertEqual(state, .uploading)
    }

    // 已登记但零字节 → 准备备份；尚未登记 → 侦测中（七态优先级 6/7 对视频一致）。
    func testVideoAssetPreparingAndDetecting() {
        XCTAssertEqual(
            BackupState.derive(asset: asset(.pending, isLive: false),
                               resources: [resource(.video, .pending)]),
            .preparing
        )
        XCTAssertEqual(
            BackupState.derive(asset: asset(.pending, isLive: false), resources: []),
            .detecting
        )
    }
}
