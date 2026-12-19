// 单元 + UI 测试：权限与产品约束 —— AC-07 / AC-11 / AC-12 / AC-14
// 依据：SPEC AC-07(编辑态)/AC-11(MOV缺失)/AC-12(有限权限)/AC-14(前台约束)；
//       technical-research §1.6/W4/W1；UIUX P0 合规（无后台全量承诺）。
import XCTest
import Photos
@testable import BaBe

final class PermissionAndConstraintTests: XCTestCase {

    // IOS-PERM-01 【AC-07】编辑过的实况：提示"只还原原片、不还原编辑态"。
    func testIOS_PERM_01_EditedLiveShowsOriginalOnlyNotice() {
        let notice = BackupNoticeBuilder.notice(for: Fixtures.editedLiveAsset)
        XCTAssertTrue(notice.contains("原片"), "AC-07: 须提示只还原原片")
        XCTAssertTrue(notice.contains("编辑") , "AC-07: 须提及编辑态不还原")
        XCTAssertFalse(notice.contains("编辑态已还原"), "禁止误导性文案")
    }

    // IOS-PERM-02 【AC-11】MOV 缺失/损坏：提示"不保证还原为实况"，不静默跳过。
    func testIOS_PERM_02_MissingMOVWarning() {
        let notice = BackupNoticeBuilder.notice(for: Fixtures.liveWithMissingMOV)
        XCTAssertTrue(notice.contains("不保证") || notice.contains("实况"),
                      "AC-11: 须提示不保证还原为实况")
        XCTAssertTrue(BackupNoticeBuilder.didWarn(for: Fixtures.liveWithMissingMOV),
                      "禁止静默跳过缺失 MOV")
    }

    // IOS-PERM-03 【AC-05】局域网直连：LAN 模式 baseURL 指向 nas.local，不经外网/第三方。
    func testIOS_PERM_03_LANDirectConnection() {
        let config = NetworkModeResolver.resolve(isOnWifi: true, tailscaleActive: false)
        XCTAssertTrue(config.baseURL.contains("nas.local"), "AC-05: 局域网须直连 nas.local")
        XCTAssertFalse(config.usesThirdParty, "禁止经第三方")
        XCTAssertEqual(config.mode, "lan")
    }

    // IOS-PERM-04 【AC-12】有限照片权限：提示覆盖不全 + 跳转设置入口。
    func testIOS_PERM_04_LimitedPermissionPrompt() {
        let prompt = PermissionPromptBuilder.prompt(for: .limited)
        XCTAssertTrue(prompt.message.contains("覆盖") || prompt.message.contains("不全"),
                      "AC-12: 须提示覆盖不全")
        XCTAssertTrue(prompt.hasSettingsAction, "AC-12: 须提供跳转设置入口")
        XCTAssertTrue(prompt.settingsActionCanOpen, "设置入口须可点击")
    }

    // IOS-PERM-05 【AC-14】前台约束 + 首屏性能：备份流程标记前台；文案无后台全量承诺。
    func testIOS_PERM_05_ForegroundOnlyCopy() {
        let allCopy = UI_CopyScanner.allUserFacingStrings
        for forbidden in ["锁屏自动备份", "后台静默全量", "锁屏后自动", "后台自动全量"] {
            XCTAssertFalse(allCopy.contains(where: { $0.contains(forbidden) }),
                           "AC-14: UI 不得出现'\(forbidden)'承诺")
        }
        XCTAssertTrue(BackupFlow.isForegroundOnly, "AC-14: 备份须前台运行")
    }

    // IOS-PERM-06 Info.plist 不声明 fetch/remote-notification 做全量上传（AC-14）。
    func testIOS_PERM_06_NoBackgroundModesAbuse() throws {
        let plist = try PlistReader.infoPlist()
        let modes = plist["UIBackgroundModes"] as? [String] ?? []
        XCTAssertFalse(modes.contains("fetch"), "AC-14: 禁止声明 fetch 做全量上传")
        XCTAssertFalse(modes.contains("remote-notification"), "AC-14: 禁止声明 remote-notification 做全量上传")
    }
}
