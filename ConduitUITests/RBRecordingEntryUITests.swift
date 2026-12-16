import XCTest

/// 方案 50 Phase 0 §6.1 #7：未登录/未连接 Hermes 时，登录页应提供录音入口，
/// 点入后显示最小录音页（起停按钮 + 计时），关闭可返回登录页。
final class RBRecordingEntryUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testOfflineLoginOffersRecordingEntryAndOpensRecordingPage() throws {
        let app = XCUIApplication.conduit()
        app.launch()

        let entry = app.buttons["recording.loginEntry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 15), "登录页未显示录音入口。Tree:\n\(app.debugDescription)")
        XCTAssertTrue(entry.isHittable, "录音入口不可点。Tree:\n\(app.debugDescription)")
        entry.tap()

        let toggle = app.buttons["recording.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "录音页未显示起停按钮。Tree:\n\(app.debugDescription)")
        let timer = app.descendants(matching: .any)["recording.timer"]
        XCTAssertTrue(timer.waitForExistence(timeout: 5), "录音页未显示计时。Tree:\n\(app.debugDescription)")

        let close = app.buttons["recording.close"]
        if close.exists {
            close.tap()
            XCTAssertTrue(entry.waitForExistence(timeout: 5), "关闭录音页后未回到登录页。Tree:\n\(app.debugDescription)")
        }
    }
}
