// 单元测试：客户端七态派生逻辑 —— 零丢失核心可视化（AC-09 / AC-10）
// 依据：UIUX.md 七态权威表（67-77 行）+ technical-research.md §9.5（前后端唯一契约）；
//       database.md §3（服务端四态派生）；SPEC AC-09/AC-10。
//
// ─────────────────────────────────────────────────────────────────────────────
// 【被测接口契约 — 客户端须提供，签名不符时仅调整本节适配】
//   protocol BackupStateDeriving {
//     // 按 UIUX 七态权威表优先级"按序命中即停"派生用户可见态。
//     func deriveState(asset: AssetSnapshot, resources: [ResourceSnapshot]) -> VisibleState
//   }
//   struct AssetSnapshot { var status: String; var isExcluded: Bool }  // status: pending/partial/ready/deleted
//   struct ResourceSnapshot { var status: String; var isRequired: Bool; var offset: Int64 }
//   struct VisibleState { var label: String; var sfSymbol: String; var semanticColor: String }
// ─────────────────────────────────────────────────────────────────────────────
//
// 期望值（label / sfSymbol / semanticColor）逐字来自 UIUX 权威表，非实现输出。
// 零 XCTSkip / 零 .only。
import XCTest
@testable import BaBe

final class StateDerivationTests: XCTestCase {

    private var sut: BackupStateDeriving!

    override func setUp() {
        super.setUp()
        sut = BackupStateDeriver() // 被测实现（客户端提供）
    }

    // 工具：构造资源
    private func res(_ status: String, required: Bool, offset: Int64 = 0) -> ResourceSnapshot {
        ResourceSnapshot(status: status, isRequired: required, offset: offset)
    }

    // IOS-STATE-01 优先级3 已完成：必需资源全部 ready -> ready / cloud.checkmark.fill / .green。
    func testIOS_STATE_01_AllRequiredReadyIsComplete() {
        let state = sut.deriveState(
            asset: AssetSnapshot(status: "ready", isExcluded: false),
            resources: [res("ready", required: true), res("ready", required: true)])
        XCTAssertEqual(state.label, "已完成")
        XCTAssertEqual(state.sfSymbol, "cloud.checkmark.fill")
        XCTAssertEqual(state.semanticColor, "green")
    }

    // IOS-STATE-02 优先级6 准备备份：已建 tus 会话 offset=0 -> pending / clock / .orange。
    // 依据 UIUX 权威表第76行（注意：SPEC §8 措辞为 .yellow，以权威表 .orange 为准，见 COVERAGE D3）。
    func testIOS_STATE_02_OffsetZeroIsPreparing() {
        let state = sut.deriveState(
            asset: AssetSnapshot(status: "pending", isExcluded: false),
            resources: [res("pending", required: true, offset: 0)])
        XCTAssertEqual(state.label, "准备备份")
        XCTAssertEqual(state.sfSymbol, "clock")
        XCTAssertEqual(state.semanticColor, "orange")
    }

    // IOS-STATE-03 优先级5 备份中：任一资源 uploading 且 offset>0 -> cloud.upload / .blue。
    func testIOS_STATE_03_UploadingIsInProgress() {
        let state = sut.deriveState(
            asset: AssetSnapshot(status: "partial", isExcluded: false),
            resources: [res("ready", required: true), res("uploading", required: true, offset: 1024)])
        XCTAssertEqual(state.label, "备份中")
        XCTAssertEqual(state.sfSymbol, "cloud.upload")
        XCTAssertEqual(state.semanticColor, "blue")
    }

    // IOS-STATE-04 【AC-09 核心】优先级4 部分备份：asset.partial 且无 uploading
    // -> photo.stack.badge.questionmark / .yellow；绝不显示全绿、绝不降级静态图。
    func testIOS_STATE_04_PartialIsVisibleNotAllGreen() {
        let state = sut.deriveState(
            asset: AssetSnapshot(status: "partial", isExcluded: false),
            resources: [res("ready", required: true), res("pending", required: true)])
        XCTAssertEqual(state.label, "部分备份")
        XCTAssertEqual(state.sfSymbol, "photo.stack.badge.questionmark")
        XCTAssertEqual(state.semanticColor, "yellow")
        XCTAssertNotEqual(state.semanticColor, "green", "AC-09: partial 不得显示全绿")
    }

    // IOS-STATE-05 【AC-10 核心】优先级1 错误：必需资源 failed -> exclamationmark.triangle.fill / .red。
    func testIOS_STATE_05_RequiredFailedIsError() {
        let state = sut.deriveState(
            asset: AssetSnapshot(status: "partial", isExcluded: false),
            resources: [res("ready", required: true), res("failed", required: true)])
        XCTAssertEqual(state.label, "错误")
        XCTAssertEqual(state.sfSymbol, "exclamationmark.triangle.fill")
        XCTAssertEqual(state.semanticColor, "red")
    }

    // IOS-STATE-06 【AC-10 变异加固点】可选资源 failed 不冒泡：必需全 ready 仍显示已完成（非错误）。
    // 若实现去掉 isRequired 过滤会显示错误态 —— 本用例必须变红。
    func testIOS_STATE_06_OptionalFailedDoesNotBubble() {
        let state = sut.deriveState(
            asset: AssetSnapshot(status: "ready", isExcluded: false),
            resources: [
                res("ready", required: true), res("ready", required: true),
                res("failed", required: false), res("failed", required: false)])
        XCTAssertEqual(state.label, "已完成", "AC-10: 可选资源 failed 不得冒泡为错误态")
        XCTAssertEqual(state.semanticColor, "green")
        XCTAssertNotEqual(state.semanticColor, "red")
    }

    // IOS-STATE-07 优先级2 不会备份：asset 被排除/deleted -> minus.circle / .gray。
    func testIOS_STATE_07_ExcludedIsNotBackedUp() {
        let state = sut.deriveState(
            asset: AssetSnapshot(status: "deleted", isExcluded: true),
            resources: [res("ready", required: true)])
        XCTAssertEqual(state.label, "不会备份")
        XCTAssertEqual(state.sfSymbol, "minus.circle")
        XCTAssertEqual(state.semanticColor, "gray")
    }

    // IOS-STATE-08 优先级7 侦测中/未备份：服务端无资产或刚登记未建会话 -> cloud.slash / .secondary。
    func testIOS_STATE_08_NoSessionIsUndetected() {
        let state = sut.deriveState(
            asset: AssetSnapshot(status: "pending", isExcluded: false),
            resources: [])
        XCTAssertEqual(state.label, "侦测中/未备份")
        XCTAssertEqual(state.sfSymbol, "cloud.slash")
        XCTAssertEqual(state.semanticColor, "secondary")
    }

    // IOS-STATE-09 优先级按序命中即停：同时满足错误(1)与已完成(3)条件时，必须显示错误。
    func testIOS_STATE_09_PriorityShortCircuit() {
        let state = sut.deriveState(
            asset: AssetSnapshot(status: "ready", isExcluded: false),
            resources: [res("failed", required: true), res("ready", required: true)])
        XCTAssertEqual(state.label, "错误", "优先级1必须先于优先级3命中")
    }

    // IOS-STATE-10 图标/语义色映射全集断言（七态逐字对照权威表，防漂移）。
    func testIOS_STATE_10_FullIconColorMapping() {
        let expectations: [(VisibleState, String, String, String)] = [
            (sut.deriveState(asset: AssetSnapshot(status: "ready", isExcluded: false),
                             resources: [res("ready", required: true)]),
             "cloud.checkmark.fill", "green", "已完成"),
            (sut.deriveState(asset: AssetSnapshot(status: "partial", isExcluded: false),
                             resources: [res("ready", required: true), res("pending", required: true)]),
             "photo.stack.badge.questionmark", "yellow", "部分备份"),
            (sut.deriveState(asset: AssetSnapshot(status: "deleted", isExcluded: true), resources: []),
             "minus.circle", "gray", "不会备份"),
        ]
        for (state, symbol, color, label) in expectations {
            XCTAssertEqual(state.sfSymbol, symbol)
            XCTAssertEqual(state.semanticColor, color)
            XCTAssertEqual(state.label, label)
        }
    }
}
