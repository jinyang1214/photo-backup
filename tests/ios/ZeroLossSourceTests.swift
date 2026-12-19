// 单元 + 静态扫描测试：零丢失禁止项 —— AC-13（P0 命门）
// 依据：SPEC AC-13；technical-research §1.5/§9.1（禁止解码再编码）；
//       technical-research §7.1 坑1/坑2（禁用 API 清单）；UIUX §六（图标库）。
//
// 双重防线：
//   A) 运行时断言：上传源类型必须是 PHAssetResource（raw），不得是 UIImage/PHLivePhoto 派生。
//   B) 源码静态扫描：用进程读取源码文本，正则匹配禁用 API（Xcode 环境可读仓库源码）。
//      Windows 环境等价命令见 tests/README.md §5 S5。
import XCTest
import Foundation
import Photos
@testable import BaBe

final class ZeroLossSourceTests: XCTestCase {

    // IOS-ZERO-01 【核心】上传源类型必须是 raw PHAssetResourceData，不得来自 UIImage。
    // 若导出层改用 PHImageManager.requestImage/jpegData —— 本用例必须变红。
    func testIOS_ZERO_01_UploadSourceIsRawResource() throws {
        // 被测接口契约：AssetExporter.exportSources(for:) -> [ExportSource]
        //   enum ExportSource { case rawData(PHAssetResource); case decoded(UIImage) }
        let exporter = AssetExporter()
        let sources = try exporter.exportSources(for: Fixtures.livePhotoLocalIdentifier)
        XCTAssertFalse(sources.isEmpty, "应导出至少两个原始资源（photo + pairedVideo）")
        for source in sources {
            guard case .rawData = source else {
                return XCTFail("AC-13: 上传源必须为原始 PHAssetResource 字节，禁止 decoded(UIImage)")
            }
        }
    }

    // IOS-ZERO-02 实况照片必须导出恰好两个必需原始资源（.photo + .pairedVideo）。
    func testIOS_ZERO_02_LivePhotoExportsTwoRawResources() throws {
        let sources = try AssetExporter().exportSources(for: Fixtures.livePhotoLocalIdentifier)
        let types = sources.compactMap { source -> String? in
            guard case .rawData(let r) = source else { return nil }
            return r.type.rawValue
        }
        XCTAssertTrue(types.contains("photo"), "应含 .photo 原始资源")
        XCTAssertTrue(types.contains("pairedVideo"), "应含 .pairedVideo 原始资源（声音+配对）")
    }

    // IOS-ZERO-03 视频导出走 writeData(toFile:)，产物字节等于原件（无重编码）。
    // 依据 technical-research §1.2 步骤3（大文件禁止 requestData 累积到内存）。
    func testIOS_ZERO_03_VideoWrittenVerbatim() throws {
        let url = try AssetExporter().exportPairedVideoFile(for: Fixtures.livePhotoLocalIdentifier)
        let data = try Data(contentsOf: url)
        // Fixtures.expectedPairedVideoSHA256 为预先记录的原件哈希（Spec AC-01）
        XCTAssertEqual(sha256Hex(data), Fixtures.expectedPairedVideoSHA256,
                       "AC-13: 视频字节必须与原件逐字节一致，禁止重编码")
    }

    // IOS-ZERO-04 配对编号保留：静态图 MakerNote["17"] 与视频 content.identifier 一致。
    // 依据 technical-research §1.1；AC-01（配对编号一致）。
    func testIOS_ZERO_04_ContentIdentifierPreserved() throws {
        let pair = try AssetExporter().exportLivePair(for: Fixtures.livePhotoLocalIdentifier)
        XCTAssertEqual(pair.photoContentIdentifier, pair.videoContentIdentifier,
                       "AC-01: HEIC MakerNote 键17 必须与 MOV content.identifier 相同")
        XCTAssertFalse(pair.photoContentIdentifier.isEmpty, "配对编号不得丢失")
    }

    // ---- B) 源码静态扫描（Xcode 环境）----

    // IOS-ZERO-05 【AC-13 核心】上传/还原链路禁用 API 零命中。
    //
    // 扫描口径（按"上传源"语义，而非按字符串字面量）：
    //   - 强约束扫描根 = PhotoExporter / PhotoRestorer / TransferService / DownloadService /
    //     MetadataReader 这 5 个上传/还原链路文件；这些文件必须只走 PHAssetResourceManager 原始字节。
    //   - 显示层 allowlist：PhotoTile.swift(缩略图渲染) / DetailViewModel.swift(实况播放预览)
    //     使用 PHImageManager.default().requestImage / requestLivePhoto 是**合法**的——
    //     AC-13 红线只禁"用作上传源"，PHImageManager 产物是系统缓存的显示用表示，
    //     不写回、不参与备份；technical-research §9.1 明确区分 PHImageManager(显示) 与
    //     PHAssetResourceManager(备份/还原原始字节)。故不扫描这两个文件，避免误伤产品代码。
    //   - 禁用规则用"类名+行为"语义模式（uploadChainForbiddenCalls），覆盖 .default() 链式调用等
    //     真实形态；旧的字面量 "PHImageManager.requestImage" 对真实调用漏检，构成假绿，已废弃。
    func testIOS_ZERO_05_NoForbiddenAPIsInSource() throws {
        let sources = try SourceScanner.uploadChainSources(in: SourceScanner.productionRoot)
        // 反假绿 guard（保留）：空扫描不得判通过。
        XCTAssertFalse(sources.isEmpty, "IOS-ZERO-05: 生产源码目录无 swift 文件，请检查 REPO_ROOT/IOS_SOURCE_ROOT 配置（禁止空扫描假绿）")
        // 反漏扫加强：5 个链路文件必须全部找到，缺一即失败（防止改名/移动导致悄悄缩小覆盖面）。
        XCTAssertEqual(sources.count, SourceScanner.uploadChainFileNames.count,
                       "IOS-ZERO-05: 上传/还原链路文件不齐，禁止靠漏文件假绿；实际=\(sources.map(\.lastPathComponent))")
        // 口径自证：扫描根不含显示层 allowlist 文件，确保"显示层合法"不是靠扫不到的假象。
        let scanned = Set(sources.map(\.lastPathComponent))
        for allowed in SourceScanner.allowlistedDisplayFiles {
            XCTAssertFalse(scanned.contains(allowed), "IOS-ZERO-05: 显示层 allowlist 文件不应进入强约束扫描根")
        }

        var hits: [String] = []
        for file in sources {
            let text = try String(contentsOf: file, encoding: .utf8)
            for rule in uploadChainForbiddenCalls {
                let regex = try NSRegularExpression(pattern: rule.pattern)
                let range = NSRange(text.startIndex..., in: text)
                if regex.firstMatch(in: text, range: range) != nil {
                    hits.append("\(file.lastPathComponent): \(rule.label)")
                }
            }
        }
        XCTAssertTrue(hits.isEmpty, "AC-13: 上传/还原链路禁用 API 命中（必须改用 PHAssetResourceManager 原始字节）: \(hits)")
    }

    // IOS-ZERO-06 扫描 UI 源码：零 emoji 作功能图标、无紫粉渐变、无空洞文案（团队 P0/P1 规则）。
    func testIOS_ZERO_06_VisualComplianceScan() throws {
        let forbiddenText = ["Welcome to", "Lorem ipsum", "Sign up today", "from-purple", "to-pink"]
        let emojiRanges: [ClosedRange<Int>] = [
            0x1F300...0x1F9FF, 0x2600...0x26FF, 0x2700...0x27BF,
        ]
        let sources = try SourceScanner.swiftSources(in: SourceScanner.productionRoot)
        XCTAssertFalse(sources.isEmpty, "IOS-ZERO-06: 生产源码目录无 swift 文件，请检查 REPO_ROOT/IOS_SOURCE_ROOT（禁止空扫描假绿）")
        var hits: [String] = []
        for file in sources {
            let text = try String(contentsOf: file, encoding: .utf8)
            for token in forbiddenText where text.contains(token) {
                hits.append("\(file.lastPathComponent): \(token)")
            }
            for scalar in text.unicodeScalars where emojiRanges.contains(where: { $0.contains(Int(scalar.value)) }) {
                hits.append("\(file.lastPathComponent): emoji U+\(String(format: "%X", scalar.value))")
            }
        }
        XCTAssertTrue(hits.isEmpty, "团队 P0/P1 视觉规则命中: \(hits)")
    }
}

// 测试支撑类型（Fixtures / sha256Hex / SourceScanner）统一定义在 TestFixtures.swift，
// 供本 target 全部测试文件共享，避免重复声明。
