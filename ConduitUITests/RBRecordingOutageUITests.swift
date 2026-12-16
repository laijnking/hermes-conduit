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
        app.launch()
        openRecordingPage(in: app)

        // 先把 token 换成错误的：健康态应转为 needsLogin。
        let tokenField = app.secureTextFields["recording.connection.token"]
        XCTAssertTrue(tokenField.waitForExistence(timeout: 8), "未显示 token 输入框")
        tokenField.tap()
        tokenField.typeText("p0-wrong-token")
        tapKeyboardDone(in: app)
        tapSave(in: app)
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

        // 换成正确 token：自动续传归零并显示已连接。
        tokenField.tap()
        tokenField.typeText(token)
        tapKeyboardDone(in: app)
        tapSave(in: app)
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
        XCTAssertTrue(save.waitForExistence(timeout: 5), "未显示保存连接按钮。Tree:\n\(app.debugDescription)")
        for _ in 0..<4 where !save.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(save.isHittable, "保存连接按钮不可点。Tree:\n\(app.debugDescription)")
        save.tap()
    }

    private func openRecordingPage(in app: XCUIApplication) {
        let entry = app.buttons["recording.loginEntry"]
        if entry.waitForExistence(timeout: 12) {
            XCTAssertTrue(entry.isHittable, "录音入口不可点。Tree:\n\(app.debugDescription)")
            entry.tap()
        } else {
            let tab = app.buttons["录音"].firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: 8), "未找到登录页录音入口或录音 tab。Tree:\n\(app.debugDescription)")
            tab.tap()
        }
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
