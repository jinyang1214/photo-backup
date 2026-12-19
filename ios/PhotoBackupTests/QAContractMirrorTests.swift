import XCTest
@testable import BaBe

/// 镜像 QA StateDerivationTests.swift 的 10 条权威断言，确保本地实现与 QA 契约零漂移。
/// 数值来自 UIUX.md 67-77 权威表，与 QA 断言逐字一致。
final class QAContractMirrorTests: XCTestCase {

    private func res(_ status: String, required: Bool, offset: Int64 = 0)
        -> (status: String, isRequired: Bool, offset: Int64) {
        (status, required, offset)
    }

    func testIOS_STATE_01_AllRequiredReadyIsComplete() {
        let s = BackupStateAdapter.derive(
            status: "ready", resources: [res("ready", required: true), res("ready", required: true)])
        XCTAssertEqual(s.label, "已完成")
        XCTAssertEqual(s.sfSymbol, "cloud.checkmark.fill")
        XCTAssertEqual(s.semanticColor, "green")
    }

    func testIOS_STATE_02_OffsetZeroIsPreparing() {
        let s = BackupStateAdapter.derive(
            status: "pending", resources: [res("pending", required: true, offset: 0)])
        XCTAssertEqual(s.label, "准备备份")
        XCTAssertEqual(s.sfSymbol, "clock")
        XCTAssertEqual(s.semanticColor, "orange")
    }

    func testIOS_STATE_03_UploadingIsInProgress() {
        let s = BackupStateAdapter.derive(
            status: "partial",
            resources: [res("ready", required: true), res("uploading", required: true, offset: 1024)])
        XCTAssertEqual(s.label, "备份中")
        XCTAssertEqual(s.sfSymbol, "cloud.upload")
        XCTAssertEqual(s.semanticColor, "blue")
    }

    func testIOS_STATE_04_PartialIsVisibleNotAllGreen() {
        let s = BackupStateAdapter.derive(
            status: "partial",
            resources: [res("ready", required: true), res("pending", required: true)])
        XCTAssertEqual(s.label, "部分备份")
        XCTAssertEqual(s.sfSymbol, "photo.stack.badge.questionmark")
        XCTAssertEqual(s.semanticColor, "yellow")
        XCTAssertNotEqual(s.semanticColor, "green")
    }

    func testIOS_STATE_05_RequiredFailedIsError() {
        let s = BackupStateAdapter.derive(
            status: "partial",
            resources: [res("ready", required: true), res("failed", required: true)])
        XCTAssertEqual(s.label, "错误")
        XCTAssertEqual(s.sfSymbol, "exclamationmark.triangle.fill")
        XCTAssertEqual(s.semanticColor, "red")
    }

    func testIOS_STATE_06_OptionalFailedDoesNotBubble() {
        let s = BackupStateAdapter.derive(
            status: "ready", resources: [
                res("ready", required: true), res("ready", required: true),
                res("failed", required: false), res("failed", required: false)])
        XCTAssertEqual(s.label, "已完成")
        XCTAssertEqual(s.semanticColor, "green")
        XCTAssertNotEqual(s.semanticColor, "red")
    }

    func testIOS_STATE_07_ExcludedIsNotBackedUp() {
        let s = BackupStateAdapter.derive(
            status: "deleted", isExcluded: true, resources: [res("ready", required: true)])
        XCTAssertEqual(s.label, "不会备份")
        XCTAssertEqual(s.sfSymbol, "minus.circle")
        XCTAssertEqual(s.semanticColor, "gray")
    }

    func testIOS_STATE_08_NoSessionIsUndetected() {
        let s = BackupStateAdapter.derive(status: "pending", resources: [])
        XCTAssertEqual(s.label, "侦测中/未备份")
        XCTAssertEqual(s.sfSymbol, "cloud.slash")
        XCTAssertEqual(s.semanticColor, "secondary")
    }

    func testIOS_STATE_09_PriorityShortCircuit() {
        let s = BackupStateAdapter.derive(
            status: "ready", resources: [res("failed", required: true), res("ready", required: true)])
        XCTAssertEqual(s.label, "错误")
    }

    func testIOS_STATE_10_FullIconColorMapping() {
        XCTAssertEqual(BackupStateAdapter.derive(status: "ready", resources: [res("ready", required: true)]).semanticColor, "green")
        XCTAssertEqual(BackupStateAdapter.derive(status: "partial", resources: [res("ready", required: true), res("pending", required: true)]).sfSymbol, "photo.stack.badge.questionmark")
        XCTAssertEqual(BackupStateAdapter.derive(status: "deleted", isExcluded: true).label, "不会备份")
    }
}
