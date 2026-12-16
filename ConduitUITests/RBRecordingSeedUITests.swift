import XCTest

/// 真机一次性配置辅助：在已保存 Conduit 登录态（可 Face ID 解锁）的情况下，
/// 进入「录音」tab 保存部署 session-token，让用户之后无需重复输入。
/// 不清 Keychain，不重置登录态；仅在提供 RB_DEPLOY_TOKEN 时运行。
final class RBRecordingSeedUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testSaveRecordingConnectionFromSavedSession() throws {
        let token = ProcessInfo.processInfo.environment["RB_DEPLOY_TOKEN"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !token.isEmpty else { throw XCTSkip("RB_DEPLOY_TOKEN 未设置") }

        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_UITEST_BYPASS_FACEID"] = "1"
        app.launch()

        let dashboardRow = app.buttons["login.dashboard.row"].firstMatch
        if dashboardRow.waitForExistence(timeout: 8) {
            dashboardRow.tap()
        }

        let recordingTab = app.buttons["录音"].firstMatch
        XCTAssertTrue(recordingTab.waitForExistence(timeout: 30), "未进入主界面。Tree:\n\(app.debugDescription)")
        recordingTab.tap()
        XCTAssertTrue(app.buttons["recording.toggle"].waitForExistence(timeout: 12), "录音页未显示起停按钮。Tree:\n\(app.debugDescription)")

        let address = app.textFields["recording.connection.url"]
        XCTAssertTrue(address.waitForExistence(timeout: 8), "录音页未显示地址框")
        let currentRaw = (address.value as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let currentHost = currentRaw
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if currentHost != "hermes.51jhow.com" {
            address.tap()
            address.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 80))
            address.typeText("hermes.51jhow.com")
            for label in ["Done", "完成"] {
                let done = app.buttons[label]
                if done.waitForExistence(timeout: 2) { done.tap(); break }
            }
        }

        let tokenField = app.secureTextFields["recording.connection.token"]
        XCTAssertTrue(tokenField.waitForExistence(timeout: 8), "录音页未显示 token 输入框")
        tokenField.tap()
        tokenField.typeText(token)
        for label in ["Done", "完成"] {
            let done = app.buttons[label]
            if done.waitForExistence(timeout: 2) { done.tap(); break }
        }
        let save = app.buttons["recording.connection.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5), "未显示保存连接按钮")
        for _ in 0..<4 where !save.isHittable { app.swipeUp() }
        XCTAssertTrue(save.isHittable, "保存连接按钮不可点。Tree:\n\(app.debugDescription)")
        save.tap()

        let connected = app.descendants(matching: .any).matching(identifier: "recording.connection.connected").firstMatch
        XCTAssertTrue(connected.waitForExistence(timeout: 25), "保存连接后未显示已连接。Tree:\n\(app.debugDescription)")
        let summary = app.descendants(matching: .any).matching(identifier: "recording.connection.savedSummary").firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5), "保存后未显示已保存连接摘要")
        let tokenAfterSave = (app.secureTextFields["recording.connection.token"].value as? String) ?? ""
        XCTAssertTrue(tokenAfterSave.isEmpty, "保存后 token 输入框应清空")
    }

    /// 重启后不改 token 直接保存：应预填地址、显示已保存摘要，留空 token 仍能保存并保持已连接。
    func testSavedConnectionPersistsAndEmptyTokenSaveWorks() throws {
        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_UITEST_BYPASS_FACEID"] = "1"
        app.launch()
        let dashboardRow = app.buttons["login.dashboard.row"].firstMatch
        if dashboardRow.waitForExistence(timeout: 8) { dashboardRow.tap() }
        let recordingTab = app.buttons["录音"].firstMatch
        XCTAssertTrue(recordingTab.waitForExistence(timeout: 30), "未进入主界面。Tree:\n\(app.debugDescription)")
        recordingTab.tap()
        XCTAssertTrue(app.buttons["recording.toggle"].waitForExistence(timeout: 12), "录音页未显示起停按钮")

        let summary = app.descendants(matching: .any).matching(identifier: "recording.connection.savedSummary").firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 8), "重启后未显示已保存连接摘要。Tree:\n\(app.debugDescription)")
        let address = app.textFields["recording.connection.url"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        XCTAssertTrue(((address.value as? String) ?? "").contains("hermes.51jhow.com"), "地址未预填：\((address.value as? String) ?? "")")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "recording.connection.hasSaved").firstMatch.exists, "未显示 token 已保存提示")
        let save = app.buttons["recording.connection.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        for _ in 0..<4 where !save.isHittable { app.swipeUp() }
        save.tap()
        let connected = app.descendants(matching: .any).matching(identifier: "recording.connection.connected").firstMatch
        XCTAssertTrue(connected.waitForExistence(timeout: 25), "留空 token 保存后未显示已连接。Tree:\n\(app.debugDescription)")
    }
}

