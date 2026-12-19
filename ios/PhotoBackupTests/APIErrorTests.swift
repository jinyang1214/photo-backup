import XCTest
@testable import BaBe

/// 409 有两种来源（tus offset / 配对标识冲突），必须保留服务端消息供用户定位。
final class APIErrorTests: XCTestCase {

    func testConflictPreservesServerMessage() {
        let detail = "contentIdentifier conflict: registered=uuid-A got=uuid-B"
        let error = APIError(code: 40900, message: detail)
        guard case .conflict(let message) = error else {
            return XCTFail("期望 .conflict，实际：\(error)")
        }
        XCTAssertEqual(message, detail)
        XCTAssertTrue(error.localizedDescription.contains("registered=uuid-A"))
        XCTAssertTrue(error.localizedDescription.contains("got=uuid-B"))
    }

    func testConflictIsNotBlindlyRetried() {
        // tus offset 冲突走专门重新 HEAD，配对冲突应上报，均不进通用退避重试。
        XCTAssertFalse(APIError(code: 40900, message: "x").isRetryable)
    }
}
