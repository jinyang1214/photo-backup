// 真机 E2E 测试：Live Photo 端到端零丢失往返 —— AC-01 / AC-02（项目命门）
// 依据：SPEC AC-01/AC-02；technical-research §1.7 端到端验证步骤；§1.4 还原路径；
//       database.md §2.2（content_identifier/exif_json）；openapi /resources/{id}/content。
//
// 注意：本类为 DEVICE 环境测试：需连接 iPhone 真机（iOS 16+），相册含"带声音+开定位"的实况照片。
//    部分断言需 XCTest 无法自动完成（长按观感/声音），以 manualVerify 步骤记录，QA 真机执行并留证。
//    禁止在无真机环境声称这些用例"通过"。
import XCTest
import Photos
@testable import BaBe

final class LivePhotoRoundTripTests: XCTestCase {

    var exporter: AssetExporter!
    var restorer: AssetRestorer!

    override func setUp() {
        super.setUp()
        exporter = AssetExporter()
        restorer = AssetRestorer()
    }

    // IOS-LIVE-01 备份：导出 HEIC+MOV 两原始文件，各自 SHA-256 可计算、字节非空。
    func testIOS_LIVE_01_ExportBothRawFiles() throws {
        let pair = try exporter.exportLivePair(for: Fixtures.livePhotoLocalIdentifier)
        XCTAssertGreaterThan(pair.photoData.count, 0)
        XCTAssertGreaterThan(pair.videoData.count, 0)
        XCTAssertEqual(sha256Hex(pair.photoData).count, 64, "HEIC SHA-256 应是 64 位 hex")
        XCTAssertEqual(sha256Hex(pair.videoData).count, 64, "MOV SHA-256 应是 64 位 hex")
    }

    // IOS-LIVE-02 备份元数据：EXIF（DateTimeOriginal/MakerNote17）+ contentIdentifier 存在且配对一致。
    func testIOS_LIVE_02_BackupMetadataIntact() throws {
        let pair = try exporter.exportLivePair(for: Fixtures.livePhotoLocalIdentifier)
        XCTAssertEqual(pair.photoContentIdentifier, pair.videoContentIdentifier, "AC-01 配对编号一致")
        XCTAssertFalse(pair.exifDateTimeOriginal.isEmpty, "EXIF DateTimeOriginal 不得丢失")
        XCTAssertNotNil(pair.creationDate, "creationDate 须记录（AC-02 回写）")
        XCTAssertNotNil(pair.location, "location 须记录（开定位）")
    }

    // IOS-LIVE-03 下载还原：Range 下载两文件字节，SHA-256 与备份时一致（零丢失）。
    func testIOS_LIVE_03_DownloadBytesMatchHash() throws {
        let original = try exporter.exportLivePair(for: Fixtures.livePhotoLocalIdentifier)
        let restored = try restorer.downloadPair(for: Fixtures.livePhotoLocalIdentifier)
        XCTAssertEqual(sha256Hex(restored.photoData), sha256Hex(original.photoData),
                       "AC-02: 还原静态图哈希须与备份原件一致")
        XCTAssertEqual(sha256Hex(restored.videoData), sha256Hex(original.videoData),
                       "AC-02: 还原 MOV 哈希须与备份原件一致")
    }

    // IOS-LIVE-04 写回相册：PHAssetCreationRequest.addResource(.photo/.pairedVideo) 后仍是单张 Live Photo，
    // creationDate/location 显式回写。
    func testIOS_LIVE_04_RestorePreservesLiveAndMetadata() throws {
        let assetID = try restorer.restorePairToPhotoLibrary(for: Fixtures.livePhotoLocalIdentifier)
        let asset = restorer.fetchAsset(localIdentifier: assetID)
        XCTAssertNotNil(asset)
        XCTAssertTrue(asset!.mediaSubtype.contains(.photoLive), "AC-02: 还原后须是 Live Photo，非静态图+独立视频")
        let req = restorer.lastCreationRequestSnapshot()
        XCTAssertNotNil(req.creationDate, "AC-02: creationDate 须显式回写")
        XCTAssertNotNil(req.location, "AC-02: location 须显式回写")
    }

    // IOS-LIVE-05 【真机手动验证】长按播放、有声音、GPS/时间一致、原分辨率一致。
    // XCTest 无法自动判定观感；本用例输出 manualChecklist 供 QA 真机逐项打勾留证。
    func testIOS_LIVE_05_ManualLongPressChecklist() {
        let checklist = [
            "长按照片出现动态（非静态）",
            "播放时有声音（pairedVideo 配对成功）",
            "照片'信息'中 GPS 与拍摄时间与原片一致",
            "原图分辨率与备份前一致（无重编码降质）",
        ]
        XCTAssertEqual(checklist.count, 4, "AC-02 手动验证清单应完整")
        // 真机执行：QA 打开还原后的照片逐项确认，把结果记录到测试报告附件。
        // 未执行手动验证前，本 AC-02 不得标记通过。
        for item in checklist {
            NSLog("[MANUAL VERIFY][AC-02] \(item)")
        }
    }

    // IOS-LIVE-06 关键错误流：只还原静态图（缺 MOV）时，禁止静默生成静态图冒充成功。
    // 依据 technical-research §1.7 步骤6；AC-11。
    func testIOS_LIVE_06_MissingVideoRejectsRestore() throws {
        XCTAssertThrowsError(
            try restorer.restorePairToPhotoLibrary(for: Fixtures.livePhotoMissingVideoIdentifier)
        ) { error in
            XCTAssertTrue(error is RestoreError, "缺 MOV 应抛 RestoreError 而非静默生成静态图")
        }
    }
}
