// 集成测试：断点续传 + 增量 —— AC-03 / AC-04 / AC-14
// 依据：SPEC AC-03(30GB 中断恢复)/AC-04(仅传新增)/AC-14(前台可暂停续跑)；
//       openapi /uploads/{id} HEAD/PATCH；database.md §4.3；technical-research §2.4（分片 8-16MB 并发4路）。
import XCTest
@testable import BaBe

final class ResumeIncrementalTests: XCTestCase {

    var uploadCoordinator: UploadCoordinator!

    override func setUp() {
        super.setUp()
        uploadCoordinator = UploadCoordinator()
    }

    // IOS-RESUME-01 【AC-03】中断后重开 App：先 HEAD 取服务端 Upload-Offset，从该字节续传。
    func testIOS_RESUME_01_ResumeFromServerOffset() async throws {
        let resourceID = Fixtures.largeResourceID
        // 模拟：本地已传 4 个分片后中断
        try await uploadCoordinator.uploadFirstChunks(resourceID, count: 4)
        let localOffset = uploadCoordinator.localOffset(for: resourceID)

        // 重启后 HEAD 拿权威 offset
        let serverOffset = try await uploadCoordinator.headOffset(for: resourceID)
        XCTAssertEqual(serverOffset, localOffset, "HEAD offset 应等于已确认分片边界")

        // 续传：从 serverOffset 继续，已完成分片不再重传
        let retransmitted = try await uploadCoordinator.resumeUpload(from: serverOffset)
        XCTAssertEqual(retransmitted, 0, "AC-03: 已确认分片不得重传")
        XCTAssertTrue(uploadCoordinator.isComplete(resourceID), "续传后应完成")
    }

    // IOS-RESUME-02 【AC-04】无变化 50GB 库再次备份：仅传新增项。
    func testIOS_RESUME_02_IncrementalOnlyNewItems() async throws {
        let baseline = Fixtures.librarySnapshot50GB // 无变化基线
        let result = try await uploadCoordinator.planBackup(snapshot: baseline)
        XCTAssertEqual(result.itemsToUpload.count, 0, "AC-04: 无变化库应零上传")
        XCTAssertEqual(result.itemsDeduped.count, baseline.count, "全部项应命中 sha256 秒传去重")

        // 加入 1 张新照片
        var changed = baseline
        changed.append(Fixtures.newPhoto)
        let result2 = try await uploadCoordinator.planBackup(snapshot: changed)
        XCTAssertEqual(result2.itemsToUpload.count, 1, "AC-04: 仅新增的 1 项需要上传")
    }

    // IOS-RESUME-03 【AC-14】前台可暂停续跑：pause 后 offset 保持，resume 继续不重传。
    func testIOS_RESUME_03_PauseAndResumeKeepsOffset() async throws {
        let rid = Fixtures.largeResourceID
        try await uploadCoordinator.uploadFirstChunks(rid, count: 2)
        let before = uploadCoordinator.localOffset(for: rid)
        uploadCoordinator.pause(rid)
        XCTAssertEqual(uploadCoordinator.localOffset(for: rid), before, "暂停后 offset 不应变化")
        try await uploadCoordinator.resume(rid)
        XCTAssertGreaterThan(uploadCoordinator.localOffset(for: rid), before, "恢复后应继续推进")
    }

    // IOS-RESUME-04 offset 不匹配（409）时重新 HEAD 对齐，不覆盖已传字节。
    func testIOS_RESUME_04_ConflictRealgnByHead() async throws {
        let rid = Fixtures.largeResourceID
        let didRehead = try await uploadCoordinator.handlePatchConflict(for: rid)
        XCTAssertTrue(didRehead, "409 后必须重新 HEAD 对齐再重试")
        XCTAssertFalse(uploadCoordinator.didOverwriteBytes, "禁止覆盖已传字节（database.md §4.3）")
    }
}
