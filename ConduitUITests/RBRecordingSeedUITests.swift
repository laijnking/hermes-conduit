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

        let recordingTab = recordingTabButton(app)
        XCTAssertTrue(recordingTab.waitForExistence(timeout: 30), "未进入主界面。Tree:\n\(app.debugDescription)")
        let root = app.descendants(matching: .any).matching(identifier: "rb.screen.01").firstMatch
        for _ in 0..<3 {
            recordingTab.tap()
            if root.waitForExistence(timeout: 4) && root.isHittable { break }
        }
        XCTAssertTrue(root.exists && root.isHittable, "未进入录音页。Tree:\n\(app.debugDescription)")
        selectPhoneSource(app)
        XCTAssertTrue(app.buttons["recording.toggle"].waitForExistence(timeout: 12), "录音页未显示起停按钮。Tree:\n\(app.debugDescription)")
        openSettings(app)

        let address = app.textFields["recording.connection.url"]
        scrollToHittable(app, address)
        XCTAssertTrue(address.waitForExistence(timeout: 8), "设置页未显示地址框")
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
            dismissKeyboard(app)
        }

        let tokenField = app.secureTextFields["recording.connection.token"]
        scrollToHittable(app, tokenField)
        XCTAssertTrue(tokenField.waitForExistence(timeout: 8), "设置页未显示 token 输入框")
        tokenField.tap()
        tokenField.typeText(token)
        dismissKeyboard(app)
        let save = app.buttons["recording.connection.save"]
        scrollToHittable(app, save)
        XCTAssertTrue(save.waitForExistence(timeout: 5), "未显示保存连接按钮")
        XCTAssertTrue(save.isHittable, "保存连接按钮不可点。Tree:\n\(app.debugDescription)")
        save.tap()

        let saved = app.descendants(matching: .any).matching(identifier: "recording.connection.saved").firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 25), "保存后未显示已保存提示。Tree:\n\(app.debugDescription)")
        let summary = app.descendants(matching: .any).matching(identifier: "recording.connection.savedSummary").firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5), "保存后未显示已保存连接摘要")
        let tokenAfterSave = (app.secureTextFields["recording.connection.token"].value as? String) ?? ""
        XCTAssertTrue(tokenAfterSave.isEmpty, "保存后 token 输入框应清空")
        returnToRecordingRoot(app)
        let connected = app.descendants(matching: .any).matching(identifier: "recording.connection.connected").firstMatch
        XCTAssertTrue(connected.waitForExistence(timeout: 25), "保存连接后未显示已连接。Tree:\n\(app.debugDescription)")
        XCTAssertFalse(app.textFields["recording.connection.url"].exists, "录音页不应再显示 Hermes 连接表单（已移到设置）")
    }

    /// 重启后不改 token 直接保存：应预填地址、显示已保存摘要，留空 token 仍能保存并保持已连接。
    func testSavedConnectionPersistsAndEmptyTokenSaveWorks() throws {
        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_UITEST_BYPASS_FACEID"] = "1"
        app.launch()
        let dashboardRow = app.buttons["login.dashboard.row"].firstMatch
        if dashboardRow.waitForExistence(timeout: 8) { dashboardRow.tap() }
        let recordingTab = recordingTabButton(app)
        XCTAssertTrue(recordingTab.waitForExistence(timeout: 30), "未进入主界面。Tree:\n\(app.debugDescription)")
        let root = app.descendants(matching: .any).matching(identifier: "rb.screen.01").firstMatch
        for _ in 0..<3 {
            recordingTab.tap()
            if root.waitForExistence(timeout: 4) && root.isHittable { break }
        }
        XCTAssertTrue(root.exists && root.isHittable, "未进入录音页。Tree:\n\(app.debugDescription)")
        selectPhoneSource(app)
        XCTAssertTrue(app.buttons["recording.toggle"].waitForExistence(timeout: 12), "录音页未显示起停按钮")
        openSettings(app)

        let summary = app.descendants(matching: .any).matching(identifier: "recording.connection.savedSummary").firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 8), "重启后未显示已保存连接摘要。Tree:\n\(app.debugDescription)")
        let address = app.textFields["recording.connection.url"]
        scrollToHittable(app, address)
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        XCTAssertTrue(((address.value as? String) ?? "").contains("hermes.51jhow.com"), "地址未预填：\((address.value as? String) ?? "")")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "recording.connection.hasSaved").firstMatch.exists, "未显示 token 已保存提示")
        let save = app.buttons["recording.connection.save"]
        scrollToHittable(app, save)
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        let saved = app.descendants(matching: .any).matching(identifier: "recording.connection.saved").firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 25), "留空 token 保存后未显示已保存提示。Tree:\n\(app.debugDescription)")
        returnToRecordingRoot(app)
        let connected = app.descendants(matching: .any).matching(identifier: "recording.connection.connected").firstMatch
        XCTAssertTrue(connected.waitForExistence(timeout: 25), "留空 token 保存后未显示已连接。Tree:\n\(app.debugDescription)")
    }

    // MARK: - Helpers

    private func recordingTabButton(_ app: XCUIApplication) -> XCUIElement {
        // 「录音」既是顶层 tab 标签，也是收件箱分段里的筛选项；后者带 identifier。
        app.buttons.matching(NSPredicate(format: "label == %@ AND identifier == ''", "录音")).firstMatch
    }

    private func selectPhoneSource(_ app: XCUIApplication) {
        let phone = app.buttons["sourceSwitcher.phone"]
        if phone.waitForExistence(timeout: 5), phone.isHittable { phone.tap() }
    }

    private func openSettings(_ app: XCUIApplication) {
        let entry = app.descendants(matching: .any).matching(identifier: "rb.entry.settings").firstMatch
        scrollToHittable(app, entry)
        XCTAssertTrue(entry.waitForExistence(timeout: 8), "录音页未显示设置入口")
        entry.tap()
        let settings = app.descendants(matching: .any).matching(identifier: "rb.screen.07").firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 15), "未进入设置页。Tree:\n\(app.debugDescription)")
    }

    private func scrollToHittable(_ app: XCUIApplication, _ element: XCUIElement, maxSwipes: Int = 12) {
        for _ in 0..<maxSwipes where !(element.exists && element.isHittable) {
            app.swipeUp()
        }
    }

    private func dismissKeyboard(_ app: XCUIApplication) {
        let done = app.buttons["recording.keyboard.done"]
        if done.waitForExistence(timeout: 2) { done.tap(); return }
        for label in ["Done", "完成"] {
            let button = app.buttons[label]
            if button.waitForExistence(timeout: 2) { button.tap(); return }
        }
    }

    private func returnToRecordingRoot(_ app: XCUIApplication) {
        let root = app.descendants(matching: .any).matching(identifier: "rb.screen.01").firstMatch
        if root.exists && root.isHittable { return }
        for _ in 0..<3 {
            let back = app.navigationBars.buttons.element(boundBy: 0)
            if back.exists && back.isHittable { back.tap() }
            if root.waitForExistence(timeout: 3) && root.isHittable { return }
        }
        XCTFail("未能返回录音根页。Tree:\n\(app.debugDescription)")
    }
}

