import XCTest

/// 方案 50 Phase 0 真机验收（可自动化部分）：
/// 未登录登录页 → 录音入口 → 真机录 10s 停止（离线本地保存）→ 在录音页填入
/// Hermes 地址与部署 session-token → 保存连接 → 待上传经代理自动上传归零。
///
/// 部署 token 通过 `TEST_RUNNER_RB_DEPLOY_TOKEN` 传入测试 runner 环境变量
/// （xcodebuild 会剥掉 `TEST_RUNNER_` 前缀），本测试只读不写日志、不打印。
final class RBRecordingDeviceUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testOfflineRecordThenConnectAndUpload() throws {
        let token = ProcessInfo.processInfo.environment["RB_DEPLOY_TOKEN"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !token.isEmpty else {
            throw XCTSkip("RB_DEPLOY_TOKEN 未设置（用 TEST_RUNNER_RB_DEPLOY_TOKEN 传入部署 session-token）")
        }

        // 启动前清掉可能残留在 SpringBoard 上的系统弹窗（如上次运行留下的 Face ID 询问）。
        dismissSpringBoardAlerts()

        let app = XCUIApplication.conduit()
        // 真机 Keychain 跨卸载保留：用 DEBUG 启动钩子清掉旧登录态，保证从未登录登录页开始。
        app.launchEnvironment["RB_UITEST_RESET_KEYCHAIN"] = "1"
        // 启动后若 App 仍弹系统 Face ID 询问，选择「不允许」。
        addUIInterruptionMonitor(withDescription: "System Face ID prompt") { alert in
            for label in ["不允许", "Don’t Allow", "Don't Allow"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }
        app.launch()

        // 1) 未登录登录页的录音入口；若已处于主界面（残留登录态），回落到「录音」tab。
        let entry = app.buttons["recording.loginEntry"]
        if entry.waitForExistence(timeout: 12) {
            XCTAssertTrue(entry.isHittable, "录音入口不可点。Tree:\n\(app.debugDescription)")
            entry.tap()
            if !app.buttons["recording.toggle"].waitForExistence(timeout: 6) {
                // 启动动画未结束时偶发首击不生效，补一次点击。
                entry.tap()
            }
        } else {
            let tab = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier == ''", "录音")).firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: 8), "未找到登录页录音入口或录音 tab。Tree:\n\(app.debugDescription)")
            tab.tap()
        }

        let phone = app.buttons["sourceSwitcher.phone"]
        if phone.waitForExistence(timeout: 5), phone.isHittable { phone.tap() }
        let toggle = app.buttons["recording.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 12), "录音页未显示起停按钮。Tree:\n\(app.debugDescription)")

        // 2) 离线录 10 秒。
        toggle.tap()
        allowMicrophoneIfNeeded(in: app)
        let stopLabel = NSPredicate(format: "label == %@", "停止录音")
        expectation(for: stopLabel, evaluatedWith: toggle)
        waitForExpectations(timeout: 15)
        Thread.sleep(forTimeInterval: 10.5)
        toggle.tap()

        let pending = app.descendants(matching: .any).matching(identifier: "recording.pendingCount").firstMatch
        XCTAssertTrue(pending.waitForExistence(timeout: 15), "录音页未显示待上传计数。Tree:\n\(app.debugDescription)")
        expectation(for: NSPredicate(format: "label == '1'"), evaluatedWith: pending)
        waitForExpectations(timeout: 25)

        // 3) 到设置页填 Hermes 地址与部署 session-token，保存连接。
        openSettings(app)
        let address = app.textFields["recording.connection.url"]
        scrollToHittable(app, address)
        XCTAssertTrue(address.waitForExistence(timeout: 8), "设置页未显示 Hermes 地址输入框。Tree:\n\(app.debugDescription)")
        address.tap()
        let currentRaw = (address.value as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let currentHost = currentRaw
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if currentHost != "hermes.51jhow.com" {
            address.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 80))
            address.typeText("hermes.51jhow.com")
            let addressDone = app.buttons["recording.keyboard.done"]
            if addressDone.waitForExistence(timeout: 2) { addressDone.tap() }
        }

        let tokenField = app.secureTextFields["recording.connection.token"]
        scrollToHittable(app, tokenField)
        XCTAssertTrue(tokenField.waitForExistence(timeout: 8), "设置页未显示 token 输入框。Tree:\n\(app.debugDescription)")
        tokenField.tap()
        tokenField.typeText(token)

        let keyboardDone = app.buttons["recording.keyboard.done"]
        if keyboardDone.waitForExistence(timeout: 3) {
            keyboardDone.tap()
        }
        let save = app.buttons["recording.connection.save"]
        scrollToHittable(app, save)
        XCTAssertTrue(save.waitForExistence(timeout: 5), "设置页未显示保存连接按钮。Tree:\n\(app.debugDescription)")
        XCTAssertTrue(save.isHittable, "保存连接按钮不可点。Tree:\n\(app.debugDescription)")
        save.tap()
        let saved = app.descendants(matching: .any).matching(identifier: "recording.connection.saved").firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 25), "保存连接后设置页未显示已保存提示。Tree:\n\(app.debugDescription)")
        returnToRecordingRoot(app)

        // 4) 连接成功 → 待上传自动经代理上传并归零。
        let connected = app.descendants(matching: .any).matching(identifier: "recording.connection.connected").firstMatch
        XCTAssertTrue(connected.waitForExistence(timeout: 30), "保存连接后未显示已连接。Tree:\n\(app.debugDescription)")
        expectation(for: NSPredicate(format: "label == '0'"), evaluatedWith: pending)
        waitForExpectations(timeout: 90)
        XCTAssertTrue(connected.exists, "上传后连接状态应保持已连接。Tree:\n\(app.debugDescription)")

        // 5) Phase 1 第一片：录音完成后有下一步——最近录音列表 → 详情 → 转写原文经代理加载。
        let recentEntry = app.buttons["recording.library.entry"]
        for _ in 0..<6 where !recentEntry.isHittable {
            app.swipeDown()
        }
        XCTAssertTrue(recentEntry.waitForExistence(timeout: 10), "录音页未显示最近录音入口。Tree:\n\(app.debugDescription)")
        if !recentEntry.isHittable { app.swipeDown() }
        recentEntry.tap()
        let item = app.buttons["recording.library.item"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 20), "最近录音列表没有显示刚上传的录音。Tree:\n\(app.debugDescription)")
        item.tap()
        let detailTitle = app.descendants(matching: .any).matching(identifier: "recording.detail.title").firstMatch
        XCTAssertTrue(detailTitle.waitForExistence(timeout: 15), "未打开录音详情。Tree:\n\(app.debugDescription)")
        let transcriptContent = app.descendants(matching: .any).matching(identifier: "recording.detail.transcript.content").firstMatch
        XCTAssertTrue(transcriptContent.waitForExistence(timeout: 60), "详情未加载到转写原文。Tree:\n\(app.debugDescription)")
    }

    // MARK: - Settings navigation

    private func openSettings(_ app: XCUIApplication) {
        let entry = app.descendants(matching: .any).matching(identifier: "rb.entry.settings").firstMatch
        scrollToHittable(app, entry)
        XCTAssertTrue(entry.waitForExistence(timeout: 8), "录音页未显示设置入口。Tree:\n\(app.debugDescription)")
        entry.tap()
        let settings = app.descendants(matching: .any).matching(identifier: "rb.screen.07").firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 15), "未进入设置页。Tree:\n\(app.debugDescription)")
    }

    private func scrollToHittable(_ app: XCUIApplication, _ element: XCUIElement, maxSwipes: Int = 12) {
        for _ in 0..<maxSwipes where !(element.exists && element.isHittable) {
            app.swipeUp()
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

    /// 启动前已有系统弹窗挡在 SpringBoard 上（例如 Face ID 询问）时，点「不允许」清掉。
    private func dismissSpringBoardAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["不允许", "Don’t Allow", "Don't Allow"] {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: 2) {
                button.tap()
                return
            }
        }
    }

    /// 首次录音的系统麦克风权限弹窗（按钮文案随系统语言）。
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
