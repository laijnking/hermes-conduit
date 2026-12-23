import XCTest

/// Phase 0 §6.1 #6：代理断开时录音仍保存本机、强杀 App 后待传不丢；隧道恢复后重开 App 自动续传。
/// 两个测试由主机侧脚本分两段执行：A（隧道停止时录 10s 并强杀）→ 主机恢复隧道 → B（重开续传）。
final class RBRecordingOutageUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testRecordWhileProxyDownLeavesPendingAfterKill() throws {
        let app = XCUIApplication.conduit()
        app.launch()
        openRecordingPage(in: app)

        let toggle = app.buttons["recording.toggle"]
        toggle.tap()
        allowMicrophoneIfNeeded(in: app)
        expectation(for: NSPredicate(format: "label == %@", "停止录音"), evaluatedWith: toggle)
        waitForExpectations(timeout: 15)
        Thread.sleep(forTimeInterval: 10.5)
        toggle.tap()

        let pending = app.descendants(matching: .any).matching(identifier: "recording.pendingCount").firstMatch
        XCTAssertTrue(pending.waitForExistence(timeout: 15), "录音页未显示待上传计数。Tree:\n\(app.debugDescription)")
        expectation(for: NSPredicate(format: "label == '1'"), evaluatedWith: pending)
        waitForExpectations(timeout: 30)
        // 强杀 App：待上传队列必须持久化在本地，等隧道恢复后续传。
        app.terminate()
    }

    func testRelaunchResumesPendingUpload() throws {
        let app = XCUIApplication.conduit()
        app.launch()
        openRecordingPage(in: app)

        let pending = app.descendants(matching: .any).matching(identifier: "recording.pendingCount").firstMatch
        XCTAssertTrue(pending.waitForExistence(timeout: 15), "录音页未显示待上传计数。Tree:\n\(app.debugDescription)")
        expectation(for: NSPredicate(format: "label == '0'"), evaluatedWith: pending)
        waitForExpectations(timeout: 90)

        let connected = app.descendants(matching: .any).matching(identifier: "recording.connection.connected").firstMatch
        XCTAssertTrue(connected.waitForExistence(timeout: 20), "续传成功后应显示已连接。Tree:\n\(app.debugDescription)")
    }

    /// §6.1 #6：错 token 401 时保留本地队列并提示重新登录；换成正确 token 后自动续传。
    func testWrongTokenKeepsPendingThenCorrectTokenUploads() throws {
        let token = ProcessInfo.processInfo.environment["RB_DEPLOY_TOKEN"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !token.isEmpty else {
            throw XCTSkip("RB_DEPLOY_TOKEN 未设置")
        }
        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_UITEST_BYPASS_FACEID"] = "1"
        app.launch()
        openRecordingPage(in: app)

        // 先把 token 换成错误的：去设置页保存后，健康态应转为 needsLogin。
        openSettings(in: app)
        let tokenField = app.secureTextFields["recording.connection.token"]
        scrollToHittable(in: app, tokenField)
        XCTAssertTrue(tokenField.waitForExistence(timeout: 8), "设置页未显示 token 输入框")
        tokenField.tap()
        tokenField.typeText("p0-wrong-token")
        tapKeyboardDone(in: app)
        tapSave(in: app)
        returnToRecordingRoot(in: app)
        let needsLogin = app.descendants(matching: .any).matching(identifier: "recording.connection.needsLogin").firstMatch
        XCTAssertTrue(needsLogin.waitForExistence(timeout: 25), "错 token 后应显示需重新登录。Tree:\n\(app.debugDescription)")

        // 错 token 状态下录 10s：上传 401 后本地待上传必须保留为 1。
        let pending = app.descendants(matching: .any).matching(identifier: "recording.pendingCount").firstMatch
        XCTAssertTrue(pending.waitForExistence(timeout: 10), "录音页未显示待上传计数")
        let before = Int(pending.label) ?? 0
        let toggle = app.buttons["recording.toggle"]
        toggle.tap()
        allowMicrophoneIfNeeded(in: app)
        expectation(for: NSPredicate(format: "label == %@", "停止录音"), evaluatedWith: toggle)
        waitForExpectations(timeout: 15)
        Thread.sleep(forTimeInterval: 10.5)
        toggle.tap()
        // 留时间让停录落盘 + 上传尝试 401 后保留队列
        Thread.sleep(forTimeInterval: 5)
        XCTAssertEqual(pending.label, String(before + 1), "401 后本地待上传应保留。Tree:\n\(app.debugDescription)")

        // 换成正确 token：去设置页保存后自动续传归零并显示已连接。
        openSettings(in: app)
        let tokenFieldAgain = app.secureTextFields["recording.connection.token"]
        scrollToHittable(in: app, tokenFieldAgain)
        XCTAssertTrue(tokenFieldAgain.waitForExistence(timeout: 8), "设置页未显示 token 输入框")
        tokenFieldAgain.tap()
        tokenFieldAgain.typeText(token)
        tapKeyboardDone(in: app)
        tapSave(in: app)
        returnToRecordingRoot(in: app)
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline {
            if pending.exists, pending.label == "0" { break }
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertEqual(pending.label, "0", "换正确 token 后应自动续传归零。Tree:\n\(app.debugDescription)")
        let connected = app.descendants(matching: .any).matching(identifier: "recording.connection.connected").firstMatch
        XCTAssertTrue(connected.waitForExistence(timeout: 20), "正确 token 续传后应显示已连接。Tree:\n\(app.debugDescription)")
    }

    private func tapKeyboardDone(in app: XCUIApplication) {
        for label in ["Done", "完成"] {
            let button = app.buttons[label]
            if button.waitForExistence(timeout: 2) {
                button.tap()
                return
            }
        }
    }

    private func tapSave(in app: XCUIApplication) {
        let save = app.buttons["recording.connection.save"]
        scrollToHittable(in: app, save)
        XCTAssertTrue(save.waitForExistence(timeout: 5), "未显示保存连接按钮。Tree:\n\(app.debugDescription)")
        XCTAssertTrue(save.isHittable, "保存连接按钮不可点。Tree:\n\(app.debugDescription)")
        save.tap()
        let saved = app.descendants(matching: .any).matching(identifier: "recording.connection.saved").firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 25), "保存连接后设置页未显示已保存提示。Tree:\n\(app.debugDescription)")
    }

    private func openSettings(in app: XCUIApplication) {
        let entry = app.descendants(matching: .any).matching(identifier: "rb.entry.settings").firstMatch
        scrollToHittable(in: app, entry)
        XCTAssertTrue(entry.waitForExistence(timeout: 8), "录音页未显示设置入口。Tree:\n\(app.debugDescription)")
        entry.tap()
        let settings = app.descendants(matching: .any).matching(identifier: "rb.screen.07").firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 15), "未进入设置页。Tree:\n\(app.debugDescription)")
    }

    private func scrollToHittable(in app: XCUIApplication, _ element: XCUIElement, maxSwipes: Int = 12) {
        for _ in 0..<maxSwipes where !(element.exists && element.isHittable) {
            app.swipeUp()
        }
    }

    private func returnToRecordingRoot(in app: XCUIApplication) {
        let root = app.descendants(matching: .any).matching(identifier: "rb.screen.01").firstMatch
        if root.exists && root.isHittable { return }
        for _ in 0..<3 {
            let back = app.navigationBars.buttons.element(boundBy: 0)
            if back.exists && back.isHittable { back.tap() }
            if root.waitForExistence(timeout: 3) && root.isHittable { return }
        }
        XCTFail("未能返回录音根页。Tree:\n\(app.debugDescription)")
    }

    private func openRecordingPage(in app: XCUIApplication) {
        let root = app.descendants(matching: .any).matching(identifier: "rb.screen.01").firstMatch
        let tab = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier == ''", "录音")).firstMatch
        if tab.waitForExistence(timeout: 15) {
            for _ in 0..<3 {
                if tab.isHittable { tab.tap() }
                if root.waitForExistence(timeout: 4) && root.isHittable { break }
            }
        } else {
            let entry = app.buttons["recording.loginEntry"]
            XCTAssertTrue(entry.waitForExistence(timeout: 8), "未找到登录页录音入口或录音 tab。Tree:\n\(app.debugDescription)")
            XCTAssertTrue(entry.isHittable, "录音入口不可点。Tree:\n\(app.debugDescription)")
            entry.tap()
            XCTAssertTrue(root.waitForExistence(timeout: 12), "录音页未出现。Tree:\n\(app.debugDescription)")
        }
        let phone = app.buttons["sourceSwitcher.phone"]
        if phone.waitForExistence(timeout: 5), phone.isHittable { phone.tap() }
        XCTAssertTrue(app.buttons["recording.toggle"].waitForExistence(timeout: 12), "录音页未显示起停按钮。Tree:\n\(app.debugDescription)")
    }

    private func allowMicrophoneIfNeeded(in app: XCUIApplication) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let labels = ["允许", "Allow", "使用 App 时允许", "Allow While Using App", "好", "OK"]
        for label in labels {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: 1.5) {
                button.tap()
                return
            }
        }
        for label in labels {
            let button = app.buttons[label]
            if button.waitForExistence(timeout: 1.0) {
                button.tap()
                return
            }
        }
    }
}
