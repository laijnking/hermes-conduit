import XCTest

/// 方案 50 §6.1 #2：用 basic 用户名/密码走 Conduit 登录页，验证 cookie/密码登录未受代理与录音改动影响。
/// 凭据只从 TEST_RUNNER_* 环境变量读取，不写入文件、日志或断言消息。
final class RBRecordingBasicLoginUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testBasicPasswordLoginConnectsDashboard() throws {
        let env = ProcessInfo.processInfo.environment
        let user = env["RB_LOGIN_USER"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let password = env["RB_LOGIN_PASSWORD"] ?? ""
        guard !user.isEmpty, !password.isEmpty else {
            throw XCTSkip("RB_LOGIN_USER / RB_LOGIN_PASSWORD 未设置")
        }

        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_UITEST_RESET_KEYCHAIN"] = "1"
        app.launch()

        let address = app.textFields["login.server-url"]
        XCTAssertTrue(address.waitForExistence(timeout: 15), "登录页未显示地址框。Tree:\n\(app.debugDescription)")
        address.tap()
        if let current = address.value as? String, !current.isEmpty, current != "mac.tailnet.ts.net:9119" {
            address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: min(current.count + 4, 80)))
        }
        address.typeText("hermes.51jhow.com")
        let connect = app.buttons["login.connect"]
        XCTAssertTrue(connect.waitForExistence(timeout: 5), "登录页未显示继续按钮")
        if !connect.isHittable { app.swipeUp() }
        connect.tap()

        let username = app.textFields["login.username"]
        XCTAssertTrue(username.waitForExistence(timeout: 30), "未进入用户名密码登录页（地址探测或登录路由异常）。Tree:\n\(app.debugDescription)")
        username.tap()
        username.typeText(user)

        let passwordField = app.secureTextFields["login.password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 8), "未显示密码框")
        passwordField.tap()
        passwordField.typeText(password)

        for label in ["Done", "完成"] {
            let done = app.buttons[label]
            if done.waitForExistence(timeout: 1.5) {
                done.tap()
                break
            }
        }

        let signIn = app.buttons["login.sign-in"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 5), "未显示登录按钮")
        for _ in 0..<4 where !signIn.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(signIn.isHittable, "登录按钮不可点。Tree:\n\(app.debugDescription)")
        signIn.tap()

        // 登录成功后进入主界面（录音 tab 可见），且不再停留在登录页。
        let recordingTab = app.buttons["录音"].firstMatch
        XCTAssertTrue(recordingTab.waitForExistence(timeout: 45), "登录后未进入主界面。Tree:\n\(app.debugDescription)")
        XCTAssertFalse(app.textFields["login.server-url"].exists, "登录成功后仍停留在登录页")
        // 登录后 Bots 首页异步加载真实机器人；等待其渲染完成，确认不会在泛型元数据解析处闪退。
        Thread.sleep(forTimeInterval: 8)
        XCTAssertEqual(app.state, .runningForeground, "登录进入 Bots 首页后 App 应保持前台运行（若崩溃会变为 notRunning/background）")
    }

    /// 保存登录态（关闭 Face ID 保护）后强杀重开，验证恢复会话进入主界面不会闪退。
    func testSavedSessionRelaunchStaysInForeground() throws {
        let env = ProcessInfo.processInfo.environment
        let user = env["RB_LOGIN_USER"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let password = env["RB_LOGIN_PASSWORD"] ?? ""
        guard !user.isEmpty, !password.isEmpty else {
            throw XCTSkip("RB_LOGIN_USER / RB_LOGIN_PASSWORD 未设置")
        }

        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_UITEST_RESET_KEYCHAIN"] = "1"
        app.launch()
        let address = app.textFields["login.server-url"]
        XCTAssertTrue(address.waitForExistence(timeout: 15), "登录页未显示地址框")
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
        }
        let connect = app.buttons["login.connect"]
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        if !connect.isHittable { app.swipeUp() }
        connect.tap()

        let username = app.textFields["login.username"]
        XCTAssertTrue(username.waitForExistence(timeout: 30), "未进入用户名密码登录页。Tree:\n\(app.debugDescription)")
        username.tap()
        username.typeText(user)
        let passwordField = app.secureTextFields["login.password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 8))
        passwordField.tap()
        passwordField.typeText(password)
        for label in ["Done", "完成"] {
            let done = app.buttons[label]
            if done.waitForExistence(timeout: 1.5) { done.tap(); break }
        }
        // 关闭 Face ID 保护，便于自动化验证保存会话的重开恢复路径。
        let toggle = app.switches["login.biometric-toggle"]
        if toggle.waitForExistence(timeout: 2), (toggle.value as? String) == "1" {
            toggle.tap()
        }
        let signIn = app.buttons["login.sign-in"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 5))
        for _ in 0..<4 where !signIn.isHittable { app.swipeUp() }
        signIn.tap()
        let recordingTab = app.buttons["录音"].firstMatch
        XCTAssertTrue(recordingTab.waitForExistence(timeout: 45), "登录后未进入主界面。Tree:\n\(app.debugDescription)")
        Thread.sleep(forTimeInterval: 2)
        app.terminate()

        // 重开：不再传 reset 环境，走保存凭据恢复。
        let relaunched = XCUIApplication.conduit()
        relaunched.launch()
        let tab = relaunched.buttons["录音"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "重开未恢复进入主界面。Tree:\n\(relaunched.debugDescription)")
        Thread.sleep(forTimeInterval: 8)
        XCTAssertEqual(relaunched.state, .runningForeground, "恢复会话后 App 应保持前台运行")
    }

    /// 保存登录态并开启 Face ID 保护，重开时模拟 Face ID 成功后的恢复路径，确认进入主界面不闪退。
    func testFaceIDProtectedSavedSessionStaysInForeground() throws {
        let env = ProcessInfo.processInfo.environment
        let user = env["RB_LOGIN_USER"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let password = env["RB_LOGIN_PASSWORD"] ?? ""
        guard !user.isEmpty, !password.isEmpty else {
            throw XCTSkip("RB_LOGIN_USER / RB_LOGIN_PASSWORD 未设置")
        }

        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_UITEST_RESET_KEYCHAIN"] = "1"
        app.launch()
        let address = app.textFields["login.server-url"]
        XCTAssertTrue(address.waitForExistence(timeout: 15), "登录页未显示地址框")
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
        }
        let connect = app.buttons["login.connect"]
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        if !connect.isHittable { app.swipeUp() }
        connect.tap()

        let username = app.textFields["login.username"]
        XCTAssertTrue(username.waitForExistence(timeout: 30), "未进入用户名密码登录页。Tree:\n\(app.debugDescription)")
        username.tap()
        username.typeText(user)
        let passwordField = app.secureTextFields["login.password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 8))
        passwordField.tap()
        passwordField.typeText(password)
        for label in ["Done", "完成"] {
            let done = app.buttons[label]
            if done.waitForExistence(timeout: 1.5) { done.tap(); break }
        }
        // 确保 Face ID 保护为开启。
        let toggle = app.switches["login.biometric-toggle"]
        if toggle.waitForExistence(timeout: 2), (toggle.value as? String) != "1" {
            toggle.tap()
        }
        let signIn = app.buttons["login.sign-in"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 5))
        for _ in 0..<4 where !signIn.isHittable { app.swipeUp() }
        signIn.tap()
        let recordingTab = app.buttons["录音"].firstMatch
        XCTAssertTrue(recordingTab.waitForExistence(timeout: 45), "登录后未进入主界面。Tree:\n\(app.debugDescription)")
        Thread.sleep(forTimeInterval: 2)
        app.terminate()

        let relaunched = XCUIApplication.conduit()
        relaunched.launchEnvironment["RB_UITEST_BYPASS_FACEID"] = "1"
        relaunched.launch()
        // 冷启动有保存的 Face ID 凭据时会先到「欢迎回来/选择仪表板」；点该仪表板即触发 Face ID。
        let dashboardRow = relaunched.buttons["login.dashboard.row"].firstMatch
        if dashboardRow.waitForExistence(timeout: 12) {
            dashboardRow.tap()
        }
        let inbox = relaunched.buttons["收件箱"].firstMatch
        XCTAssertTrue(inbox.waitForExistence(timeout: 30), "Face ID 解锁后未进入主界面。Tree:\n\(relaunched.debugDescription)")
        Thread.sleep(forTimeInterval: 8)
        XCTAssertEqual(relaunched.state, .runningForeground, "Face ID 解锁后 App 应保持前台运行")
    }
}

