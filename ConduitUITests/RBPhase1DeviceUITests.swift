import XCTest

/// 方案 50d Phase 1 真机验收（iPhone 13 Pro Max / iOS 18.7.8）。
///
/// 与模拟器用例的区别：**不清 Keychain**（`RB_UITEST_RESET_KEYCHAIN` 会抹掉
/// 这台真实手机上已保存的 Conduit 登录与录音连接），改为复用已有会话；
/// 没有登录态时只跑登录页录音入口 → 录音/上传/详情链路（该链路不需要 Conduit 登录，
/// 只需录音模块已保存的 Hermes 地址 + 部署 token；缺失时用 `RB_DEPLOY_TOKEN` 填入）。
///
/// 覆盖：屏 01 真机 10s 录音 → 代理上传归零 → 最近录音 → 屏 02 详情/转写；
/// 屏 09 录音态暂停/折叠/展开/停止；三顶层 tab（03/06/01）；工作台入口（24/18/20/21/19/17/16/22/07）；
/// Hub 分段（05/composer）与详情增强（27 组件/13/14 + 24→25、15→25/26）。
final class RBPhase1DeviceUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private enum Id {
        static let recordingScreen = "rb.screen.01"
        static let todayScreen = "rb.screen.04"
        static let recordingsScreen = "rb.screen.23"
        static let pendingScreen = "rb.screen.12"
        static let settingsScreen = "rb.screen.07"
        static let connectScreen = "rb.screen.11"
        static let searchScreen = "rb.screen.16"
        static let exportScreen = "rb.screen.22"
        static let workbenchScreen = "rb.screen.06"
        static let hubScreen = "rb.screen.01.hub"
        static let tasksScreen = "rb.screen.05"
        static let taskComposer = "rb.screen.05.composer"
        static let projectScreen = "rb.screen.15"
        static let projectList = "rb.screen.24"
        static let projectEdit = "rb.screen.25"
        static let projectDelete = "rb.screen.26"
        static let detailScreen = "rb.screen.02"
        static let chatScreen = "rb.screen.13"
        static let shareScreen = "rb.screen.14"
        static let followUp = "rb.screen.27"
    }

    // MARK: - 0. 进入已登录外壳（没有登录态则跳过，不抹 Keychain）

    private func launchShellOrSkip() throws -> XCUIApplication {
        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_UITEST_BYPASS_FACEID"] = "1"
        app.launch()

        let dashboardRow = app.buttons["login.dashboard.row"].firstMatch
        if dashboardRow.waitForExistence(timeout: 10) {
            dashboardRow.tap()
        }
        let hubTab = app.buttons["收件箱/任务"].firstMatch
        guard hubTab.waitForExistence(timeout: 30) else {
            throw XCTSkip("真机没有已保存的 Conduit 登录态（未清 Keychain，避免抹掉用户登录）；需要用户先在 App 里登录后重跑")
        }
        return app
    }

    /// 登录页录音入口（不需要 Conduit 登录）。
    private func launchRecordingRoot() -> XCUIApplication {
        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_UITEST_BYPASS_FACEID"] = "1"
        app.launch()
        let entry = app.buttons["recording.loginEntry"]
        if entry.waitForExistence(timeout: 12) {
            entry.tap()
            if !app.buttons["recording.toggle"].waitForExistence(timeout: 6) { entry.tap() }
        } else {
            app.buttons.matching(NSPredicate(format: "label == %@ AND identifier == ''", "录音")).firstMatch.tap()
        }
        selectPhoneSource(app)
        return app
    }

    /// A5 录音卡接入后 record.source 会持久化为 card；只需手机起停按钮的用例先切回手机来源。
    private func selectPhoneSource(_ app: XCUIApplication) {
        let phone = app.buttons["sourceSwitcher.phone"]
        if phone.waitForExistence(timeout: 6), phone.isHittable { phone.tap() }
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func scrollTo(_ app: XCUIApplication, _ element: XCUIElement, maxSwipes: Int = 10) {
        for _ in 0..<maxSwipes where !(element.exists && element.isHittable) {
            app.swipeUp()
        }
    }

    private func scrollToTop(_ app: XCUIApplication) {
        for _ in 0..<8 { app.swipeDown() }
    }

    private func allowMicrophoneIfNeeded(in app: XCUIApplication) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["允许", "Allow", "使用 App 时允许", "Allow While Using App", "好", "OK"] {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: 1.5) { button.tap(); return }
        }
        for label in ["允许", "Allow", "使用 App 时允许", "Allow While Using App", "好", "OK"] {
            let button = app.buttons[label]
            if button.waitForExistence(timeout: 1.0) { button.tap(); return }
        }
    }

    /// 确保录音模块有可用的 Hermes 连接；没有就进设置页用 `RB_DEPLOY_TOKEN` 填表保存。
    private func ensureRecordingConnection(_ app: XCUIApplication) throws {
        let connected = any(app, "recording.connection.connected")
        if connected.waitForExistence(timeout: 4) { return }
        let token = ProcessInfo.processInfo.environment["RB_DEPLOY_TOKEN"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !token.isEmpty else {
            throw XCTSkip("录音模块未保存 Hermes 连接，且未提供 TEST_RUNNER_RB_DEPLOY_TOKEN")
        }
        openRecordingSettings(app)
        let address = app.textFields["recording.connection.url"]
        scrollToHittable(app, address)
        XCTAssertTrue(address.waitForExistence(timeout: 10), "设置页未显示地址输入框")
        address.tap()
        let raw = (address.value as? String ?? "")
        if !raw.contains("hermes.51jhow.com") {
            address.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 80))
            address.typeText("hermes.51jhow.com")
        }
        let done = app.buttons["recording.keyboard.done"]
        if done.waitForExistence(timeout: 2) { done.tap() }
        let tokenField = app.secureTextFields["recording.connection.token"]
        scrollToHittable(app, tokenField)
        XCTAssertTrue(tokenField.waitForExistence(timeout: 8), "设置页未显示 token 输入框")
        tokenField.tap()
        tokenField.typeText(token)
        if done.waitForExistence(timeout: 2) { done.tap() }
        let save = app.buttons["recording.connection.save"]
        scrollToHittable(app, save)
        XCTAssertTrue(save.isHittable, "保存连接按钮不可点")
        save.tap()
        let saved = any(app, "recording.connection.saved")
        XCTAssertTrue(saved.waitForExistence(timeout: 30), "保存连接后设置页未显示已保存提示")
        returnToRecordingRootFromSettings(app)
        XCTAssertTrue(connected.waitForExistence(timeout: 30), "保存连接后未显示已连接")
    }

    private func openRecordingSettings(_ app: XCUIApplication) {
        let entry = any(app, "rb.entry.settings")
        scrollToHittable(app, entry)
        XCTAssertTrue(entry.waitForExistence(timeout: 8), "录音页未显示设置入口")
        entry.tap()
        XCTAssertTrue(any(app, Id.settingsScreen).waitForExistence(timeout: 15), "未进入设置页")
    }

    private func scrollToHittable(_ app: XCUIApplication, _ element: XCUIElement, maxSwipes: Int = 12) {
        for _ in 0..<maxSwipes where !(element.exists && element.isHittable) {
            app.swipeUp()
        }
    }

    private func returnToRecordingRootFromSettings(_ app: XCUIApplication) {
        let root = any(app, Id.recordingScreen)
        if root.exists && root.isHittable { return }
        for _ in 0..<3 {
            let back = app.navigationBars.buttons.element(boundBy: 0)
            if back.exists && back.isHittable { back.tap() }
            if root.waitForExistence(timeout: 3) && root.isHittable { return }
        }
        XCTFail("未能返回录音根页。Tree:\n\(app.debugDescription)")
    }

    // MARK: - 1. 屏 01 真机录音 → 代理上传 → 屏 02 详情

    func testDeviceRecordUploadAndOpenDetail() throws {
        let app = launchRecordingRoot()
        let toggle = app.buttons["recording.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15), "录音页未显示起停按钮。Tree:\n\(app.debugDescription)")
        try ensureRecordingConnection(app)

        let pending = any(app, "recording.pendingCount")
        XCTAssertTrue(pending.waitForExistence(timeout: 10), "录音页未显示待上传计数")
        // 录前记下「最近录音」卡片文案：上传后它应变化（条数或最新标题）。
        let recentEntryBefore = app.buttons["recording.library.entry"]
        scrollToTop(app)
        let cardBefore = recentEntryBefore.exists ? recentEntryBefore.label : ""
        scrollToTop(app)

        toggle.tap()
        allowMicrophoneIfNeeded(in: app)
        let stopLabel = NSPredicate(format: "label == %@", "停止录音")
        expectation(for: stopLabel, evaluatedWith: toggle)
        waitForExpectations(timeout: 15)
        Thread.sleep(forTimeInterval: 10.5)
        toggle.tap()

        // 上传很快时 pending 可能已回到 0，所以先等它归零（允许一开始就是 0），
        // 再用「最近录音」卡片文案变化证明这条录音已进服务端列表。
        let connected = any(app, "recording.connection.connected")
        XCTAssertTrue(connected.waitForExistence(timeout: 30), "上传前连接状态丢失")
        expectation(for: NSPredicate(format: "label == '0'"), evaluatedWith: pending)
        waitForExpectations(timeout: 150)
        XCTAssertTrue(connected.exists, "上传后应保持已连接")

        let recentEntry = app.buttons["recording.library.entry"]
        scrollToTop(app)
        XCTAssertTrue(recentEntry.waitForExistence(timeout: 15), "录音页未显示最近录音入口")
        let changed = NSPredicate(format: "label != %@", cardBefore)
        expectation(for: changed, evaluatedWith: recentEntry)
        waitForExpectations(timeout: 90)
        if !recentEntry.isHittable { app.swipeDown() }
        recentEntry.tap()
        let item = app.buttons["recording.library.item"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 30), "最近录音列表没有显示刚上传的录音。Tree:\n\(app.debugDescription)")
        item.tap()
        XCTAssertTrue(any(app, Id.detailScreen).waitForExistence(timeout: 20), "未打开录音详情 rb.screen.02")
        XCTAssertTrue(any(app, "recording.detail.title").waitForExistence(timeout: 15), "详情缺少标题")
        let transcript = any(app, "recording.detail.transcript.content")
        XCTAssertTrue(transcript.waitForExistence(timeout: 90), "详情未加载到转写原文（代理文本端点）")
    }

    // MARK: - 2. 屏 09 真机录音态：暂停 / 折叠 / 展开 / 停止

    func testDeviceRecordingStatePauseCollapseAndStop() throws {
        let app = launchRecordingRoot()
        let toggle = app.buttons["recording.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15), "录音页未显示起停按钮")
        toggle.tap()
        allowMicrophoneIfNeeded(in: app)

        let pause = any(app, "recording.pause")
        XCTAssertTrue(pause.waitForExistence(timeout: 10), "屏 09 起录后缺少暂停按钮")
        pause.tap()
        XCTAssertTrue(any(app, "recording.pause").waitForExistence(timeout: 6))

        let collapse = any(app, "recording.collapse")
        XCTAssertTrue(collapse.waitForExistence(timeout: 6), "屏 09 缺少折叠按钮")
        collapse.tap()
        let expand = any(app, "recording.expand")
        XCTAssertTrue(expand.waitForExistence(timeout: 10), "折叠后缺少展开按钮")
        if !expand.isHittable { app.swipeUp() }
        expand.tap()

        let stop = any(app, "recording.stop")
        XCTAssertTrue(stop.waitForExistence(timeout: 8), "展开后缺少停止按钮")
        for _ in 0..<6 where !stop.isHittable { app.swipeUp() }
        stop.tap()
        XCTAssertTrue(any(app, "recording.toggle").waitForExistence(timeout: 15), "停止后未回到可再次起录态")
    }

    // MARK: - 3. 三顶层 tab + 录音根页入口

    func testDeviceShellTabsAndRecordingEntries() throws {
        let app = try launchShellOrSkip()
        for title in ["收件箱/任务", "工作台", "录音"] {
            XCTAssertTrue(app.buttons[title].firstMatch.waitForExistence(timeout: 20), "缺少顶层 tab「\(title)」。Tree:\n\(app.debugDescription)")
        }
        app.buttons["收件箱/任务"].firstMatch.tap()
        XCTAssertTrue(any(app, Id.hubScreen).waitForExistence(timeout: 20), "Hub 未显示")
        app.buttons["工作台"].firstMatch.tap()
        XCTAssertTrue(any(app, Id.workbenchScreen).waitForExistence(timeout: 20), "工作台未显示")
        app.buttons.matching(NSPredicate(format: "label == %@ AND identifier == ''", "录音")).firstMatch.tap()
        XCTAssertTrue(any(app, Id.recordingScreen).waitForExistence(timeout: 20), "录音根页未显示")
        selectPhoneSource(app)

        let entries: [(String, String, String)] = [
            ("rb.entry.today", Id.todayScreen, "今天"),
            ("rb.entry.recordings", Id.recordingsScreen, "全部录音"),
            ("rb.entry.pending", Id.pendingScreen, "本机待处理"),
            ("rb.entry.settings", Id.settingsScreen, "设置"),
            ("rb.entry.connect", Id.connectScreen, "首次连接"),
            ("rb.entry.search", Id.searchScreen, "搜索"),
            ("rb.entry.export", Id.exportScreen, "导出")
        ]
        for (entryID, targetID, title) in entries {
            scrollToTop(app)
            let element = any(app, entryID)
            scrollTo(app, element)
            guard element.exists, element.isHittable else {
                XCTFail("录音根页缺少可点入口「\(title)」(\(entryID))。Tree:\n\(app.debugDescription)")
                continue
            }
            element.tap()
            XCTAssertTrue(any(app, targetID).waitForExistence(timeout: 20), "入口「\(title)」未到达 \(targetID)。Tree:\n\(app.debugDescription)")
            returnToRoot(app, marker: Id.recordingScreen) {}
            XCTAssertTrue(any(app, "rb.entry.today").waitForExistence(timeout: 10), "从「\(title)」返回录音根页失败")
        }
    }

    // MARK: - 导航辅助：可靠切 tab / 回根页

    @discardableResult
    private func switchTab(_ app: XCUIApplication, _ title: String, marker: String) -> Bool {
        for _ in 0..<3 {
            let tab = title == "录音"
                ? app.buttons.matching(NSPredicate(format: "label == %@ AND identifier == ''", "录音")).firstMatch
                : app.buttons[title].firstMatch
            if tab.waitForExistence(timeout: 6), tab.isHittable { tab.tap() }
            if any(app, marker).waitForExistence(timeout: 8) { return true }
        }
        return false
    }

    private func popToRoot(_ app: XCUIApplication, marker: String, tabTitle: String, tabMarker: String) {
        guard !any(app, marker).waitForExistence(timeout: 2) else { return }
        for _ in 0..<3 {
            let firstNavButton = app.navigationBars.buttons.element(boundBy: 0)
            if firstNavButton.exists, firstNavButton.isHittable { firstNavButton.tap() }
            if any(app, marker).waitForExistence(timeout: 3) { return }
        }
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
        if any(app, marker).waitForExistence(timeout: 3) { return }
        _ = switchTab(app, tabTitle, marker: tabMarker)
    }

    // MARK: - 3b. 屏 02 真机写入：改名走代理 PATCH，随后恢复原名

    func testDeviceDetailRenameWritesThroughProxy() throws {
        let app = launchRecordingRoot()
        try ensureRecordingConnection(app)
        let recentEntry = app.buttons["recording.library.entry"]
        scrollToTop(app)
        XCTAssertTrue(recentEntry.waitForExistence(timeout: 10), "录音页未显示最近录音入口")
        if !recentEntry.isHittable { app.swipeDown() }
        recentEntry.tap()
        let item = app.buttons["recording.library.item"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 30), "最近录音列表为空或未加载")
        item.tap()
        XCTAssertTrue(any(app, Id.detailScreen).waitForExistence(timeout: 20), "未进入详情")

        let titleLabel = any(app, "recording.detail.title")
        XCTAssertTrue(titleLabel.waitForExistence(timeout: 15), "详情缺少标题")
        let original = titleLabel.label
        let rename = any(app, "recording.detail.rename")
        XCTAssertTrue(rename.waitForExistence(timeout: 10), "详情缺少改名入口")
        rename.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 8), "改名弹窗未出现。Tree:\n\(app.debugDescription)")
        let field = alert.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6), "改名弹窗未出现输入框")
        let stamp = "p1device-" + Self.timestamp()
        field.tap()
        let clear = String(repeating: XCUIKeyboardKey.delete.rawValue, count: 80)
        field.typeText(clear + stamp)
        let save = alert.buttons["保存"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 6), "改名弹窗缺少保存按钮")
        save.tap()
        let renamed = NSPredicate(format: "label CONTAINS %@", stamp)
        expectation(for: renamed, evaluatedWith: titleLabel)
        waitForExpectations(timeout: 20)
        XCTAssertTrue(titleLabel.label.contains(stamp), "改名未生效：\(titleLabel.label)")

        // 真机软键盘无法稳定输入中文，恢复原名改用同一代理 PATCH（把测试标题清掉）。
        restoreTitleViaProxy(matching: stamp, to: original)
    }

    /// 用与 App 相同的部署 token 调代理，把带测试标记的录音标题恢复原名。
    private func restoreTitleViaProxy(matching marker: String, to original: String) {
        let token = ProcessInfo.processInfo.environment["RB_DEPLOY_TOKEN"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !token.isEmpty else { return }
        var listRequest = URLRequest(url: URL(string: "https://hermes.51jhow.com/api/plugins/recorderbean/v1/recordings?view=all&limit=5")!)
        listRequest.setValue(token, forHTTPHeaderField: "X-Hermes-Session-Token")
        let list = URLSession.shared.dataTask(with: listRequest) { data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["items"] as? [[String: Any]],
                  let target = items.first(where: { ($0["title"] as? String)?.contains(marker) == true }),
                  let id = target["id"] as? String,
                  let url = URL(string: "https://hermes.51jhow.com/api/plugins/recorderbean/v1/recordings/\(id)") else { return }
            var patch = URLRequest(url: url)
            patch.httpMethod = "PATCH"
            patch.setValue(token, forHTTPHeaderField: "X-Hermes-Session-Token")
            patch.setValue("application/json", forHTTPHeaderField: "Content-Type")
            patch.httpBody = try? JSONSerialization.data(withJSONObject: ["title": original])
            URLSession.shared.dataTask(with: patch).resume()
        }
        list.resume()
    }

    static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HHmmss"
        return formatter.string(from: Date())
    }

    // MARK: - 3c. 屏 03 收件箱：打开一条通知正文（真实读）

    func testDeviceInboxOpensNotificationBody() throws {
        let app = try launchShellOrSkip()
        XCTAssertTrue(switchTab(app, "收件箱/任务", marker: Id.hubScreen), "Hub 未显示")
        let inboxSegment = any(app, "hub.bean.segment.inbox")
        if inboxSegment.waitForExistence(timeout: 8) {
            inboxSegment.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(any(app, "rb.screen.03").waitForExistence(timeout: 20), "收件箱屏未显示")
        // 跳过私密通知（它们只显示「内容已隐藏」，没有正文），取一条可读的正文。
        let readable = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND NOT (label CONTAINS %@)", "rb.inbox.row.", "私密"
        )).firstMatch
        let anyRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "rb.inbox.row.")).firstMatch
        XCTAssertTrue(anyRow.waitForExistence(timeout: 25), "收件箱没有可点条目。Tree:\n\(app.debugDescription)")
        let row = readable.exists ? readable : anyRow
        row.tap()
        XCTAssertTrue(any(app, "rb.screen.03.detail").waitForExistence(timeout: 20), "通知正文页未打开")
        XCTAssertTrue(any(app, "rb.screen.03.detail.title").waitForExistence(timeout: 15), "通知标题未显示")
        // 正文文本被合并进 bodyCard 的可访问元素（标识是 bodyCard，label 是正文），
        // 因此按 bodyCard 是否存在且带内容判断，私密通知则看 secret。
        let bodyCards = app.descendants(matching: .any)
            .matching(identifier: "rb.screen.03.detail.bodyCard")
        let hasText = NSPredicate { _, _ in
            bodyCards.allElementsBoundByIndex.contains { $0.label.count > 40 }
        }
        let textExpectation = XCTNSPredicateExpectation(predicate: hasText, object: nil)
        let outcome = XCTWaiter().wait(for: [textExpectation], timeout: 40)
        XCTAssertTrue(
            outcome == .completed || any(app, "rb.screen.03.detail.secret").exists,
            "通知正文未加载（也不是私密隐藏态）。Tree:\n\(app.debugDescription)"
        )
    }

    // MARK: - 3d. 今天/待处理/设置/搜索/导出：真机内容读取

    func testDeviceReadScreensRenderContent() throws {
        let app = try launchShellOrSkip()
        XCTAssertTrue(switchTab(app, "录音", marker: Id.recordingScreen), "未能进入录音根页")

        scrollToTop(app)
        let todayEntry = any(app, "rb.entry.today")
        scrollTo(app, todayEntry, maxSwipes: 18)
        XCTAssertTrue(todayEntry.waitForExistence(timeout: 10), "录音根页缺少今天入口")
        todayEntry.tap()
        XCTAssertTrue(any(app, Id.todayScreen).waitForExistence(timeout: 20), "未到达屏 04")
        XCTAssertTrue(any(app, "rb.today.summary").waitForExistence(timeout: 15), "今天页没有摘要")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "rb.today.item").firstMatch.waitForExistence(timeout: 20),
                      "今天页没有时间线条目（当日应有录音）")

        popToRoot(app, marker: Id.recordingScreen, tabTitle: "录音", tabMarker: Id.recordingScreen)
        XCTAssertTrue(any(app, Id.recordingScreen).waitForExistence(timeout: 10), "未能回到录音根页")
        scrollToTop(app)
        let pendingEntry = any(app, "rb.entry.pending")
        scrollTo(app, pendingEntry, maxSwipes: 18)
        XCTAssertTrue(pendingEntry.waitForExistence(timeout: 10), "录音根页缺少待处理入口")
        pendingEntry.tap()
        XCTAssertTrue(any(app, Id.pendingScreen).waitForExistence(timeout: 20), "未到达屏 12")
        XCTAssertTrue(any(app, "rb.pending.health").waitForExistence(timeout: 20), "待处理页没有队列健康摘要")

        popToRoot(app, marker: Id.recordingScreen, tabTitle: "录音", tabMarker: Id.recordingScreen)
        XCTAssertTrue(any(app, Id.recordingScreen).waitForExistence(timeout: 10), "未能回到录音根页")
        scrollToTop(app)
        let settingsEntry = any(app, "rb.entry.settings")
        scrollTo(app, settingsEntry, maxSwipes: 18)
        XCTAssertTrue(settingsEntry.waitForExistence(timeout: 10), "录音根页缺少设置入口")
        settingsEntry.tap()
        XCTAssertTrue(any(app, Id.settingsScreen).waitForExistence(timeout: 20), "未到达屏 07")
        XCTAssertTrue(any(app, "settings.recording.connectionSummary").waitForExistence(timeout: 15),
                      "设置页没有 Hermes 连接摘要")

        popToRoot(app, marker: Id.recordingScreen, tabTitle: "录音", tabMarker: Id.recordingScreen)
        XCTAssertTrue(any(app, Id.recordingScreen).waitForExistence(timeout: 10), "未能回到录音根页")
        scrollToTop(app)
        let searchEntry = any(app, "rb.entry.search")
        scrollTo(app, searchEntry, maxSwipes: 18)
        XCTAssertTrue(searchEntry.waitForExistence(timeout: 10), "录音根页缺少搜索入口")
        searchEntry.tap()
        XCTAssertTrue(any(app, Id.searchScreen).waitForExistence(timeout: 20), "未到达屏 16")
        let field = app.textFields["searchField"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "搜索页没有输入框")
        field.tap()
        field.typeText("a")
        XCTAssertTrue(any(app, "searchResultsSummary").waitForExistence(timeout: 25), "搜索没有结果摘要")

        popToRoot(app, marker: Id.recordingScreen, tabTitle: "录音", tabMarker: Id.recordingScreen)
        XCTAssertTrue(any(app, Id.recordingScreen).waitForExistence(timeout: 10), "未能回到录音根页")
        scrollToTop(app)
        let exportEntry = any(app, "rb.entry.export")
        scrollTo(app, exportEntry, maxSwipes: 18)
        XCTAssertTrue(exportEntry.waitForExistence(timeout: 10), "录音根页缺少导出入口")
        exportEntry.tap()
        XCTAssertTrue(any(app, Id.exportScreen).waitForExistence(timeout: 20), "未到达屏 22")
        XCTAssertTrue(any(app, "exportExplanation").waitForExistence(timeout: 15), "导出页没有说明内容")
    }

    // MARK: - 3e. 屏 13 真机写入：向已整理录音提问并等待回复

    func testDeviceAskIdeaChatWrites() throws {
        let app = launchRecordingRoot()
        try ensureRecordingConnection(app)
        let recentEntry = app.buttons["recording.library.entry"]
        scrollToTop(app)
        XCTAssertTrue(recentEntry.waitForExistence(timeout: 10), "录音页未显示最近录音入口")
        if !recentEntry.isHittable { app.swipeDown() }
        recentEntry.tap()
        // 取列表第二条：第一条可能已被别的验收提问占着 pending（发送按钮会禁用）。
        let items = app.buttons.matching(identifier: "recording.library.item")
        let item = items.count > 1 ? items.element(boundBy: 1) : items.firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 30), "最近录音列表为空")
        item.tap()
        XCTAssertTrue(any(app, Id.detailScreen).waitForExistence(timeout: 20), "未进入详情")
        let chatEntry = any(app, "recording.detail.ideaChat")
        scrollTo(app, chatEntry, maxSwipes: 18)
        XCTAssertTrue(chatEntry.waitForExistence(timeout: 10), "详情缺少问入口")
        if chatEntry.isHittable { chatEntry.tap() }
        XCTAssertTrue(any(app, Id.chatScreen).waitForExistence(timeout: 20), "未到达屏 13")

        let input = app.textFields["chatInput"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10), "问页没有输入框")
        input.tap()
        input.typeText("Summarize this recording in one sentence.")
        let send = app.buttons["chatSend"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 8), "问页没有发送按钮")
        // 软键盘收起的那一下可能吞掉首次点击：最多点三次，直到用户消息出现。
        let userBubble = app.descendants(matching: .any).matching(identifier: "chatUserBubble").firstMatch
        for _ in 0..<3 where !userBubble.exists {
            if send.isHittable { send.tap() } else { send.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
            _ = userBubble.waitForExistence(timeout: 4)
        }
        XCTAssertTrue(userBubble.waitForExistence(timeout: 10), "发送后没有出现用户消息。Tree:\n\(app.debugDescription)")
        XCTAssertTrue(userBubble.label.contains("Summarize"), "用户消息内容异常：\(userBubble.label)")
        let reply = app.descendants(matching: .any).matching(identifier: "chatAssistantBubble").firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 30), "提问后没有等到助手气泡。Tree:\n\(app.debugDescription)")
        let hasText = NSPredicate { _, _ in reply.exists && reply.label.count > 5 }
        let textExpectation = XCTNSPredicateExpectation(predicate: hasText, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [textExpectation], timeout: 120), .completed,
                       "助手回复在 120s 内仍为空。Tree:\n\(app.debugDescription)")
    }

    // MARK: - 3f. 屏 14 分享卡生成与系统分享面板

    func testDeviceShareCardAndSystemSheet() throws {
        let app = launchRecordingRoot()
        try ensureRecordingConnection(app)
        let recentEntry = app.buttons["recording.library.entry"]
        scrollToTop(app)
        XCTAssertTrue(recentEntry.waitForExistence(timeout: 10))
        if !recentEntry.isHittable { app.swipeDown() }
        recentEntry.tap()
        let item = app.buttons["recording.library.item"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 30), "最近录音列表为空")
        item.tap()
        XCTAssertTrue(any(app, Id.detailScreen).waitForExistence(timeout: 20))
        let shareEntry = any(app, "recording.detail.share")
        scrollTo(app, shareEntry, maxSwipes: 18)
        XCTAssertTrue(shareEntry.waitForExistence(timeout: 10), "详情缺少分享入口")
        if shareEntry.isHittable { shareEntry.tap() }
        XCTAssertTrue(any(app, Id.shareScreen).waitForExistence(timeout: 20), "未到达屏 14")
        XCTAssertTrue(any(app, "shareCardPreview").waitForExistence(timeout: 10), "分享卡预览未渲染")

        let save = any(app, "shareSave")
        XCTAssertTrue(save.waitForExistence(timeout: 10), "分享页缺少生成按钮")
        if save.isHittable { save.tap() }
        XCTAssertTrue(
            any(app, "shareSavedPath").waitForExistence(timeout: 30)
                || any(app, "shareSavedCard").waitForExistence(timeout: 30),
            "分享卡 PNG 未生成。Tree:\n\(app.debugDescription)"
        )

        let system = any(app, "shareSystem")
        XCTAssertTrue(system.waitForExistence(timeout: 15), "分享页缺少系统分享按钮")
        if !system.isHittable { app.swipeUp() }
        system.tap()
        let sheet = app.otherElements["ActivityListView"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 20), "系统分享面板未出现。Tree:\n\(app.debugDescription)")
        // 关闭面板，避免挡住后续用例。
        let close = app.buttons["Close"].firstMatch
        if close.waitForExistence(timeout: 3) { close.tap() }
        else { app.swipeDown() }
    }

    // MARK: - 3g. 屏 03 已读切换写入（连点两次恢复原状态）

    func testDeviceInboxToggleReadWrites() throws {
        let app = try launchShellOrSkip()
        XCTAssertTrue(switchTab(app, "收件箱/任务", marker: Id.hubScreen), "Hub 未显示")
        let inboxSegment = any(app, "hub.bean.segment.inbox")
        if inboxSegment.waitForExistence(timeout: 8) {
            inboxSegment.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(any(app, "rb.screen.03").waitForExistence(timeout: 20), "收件箱屏未显示")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "rb.inbox.row.")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 25), "收件箱没有可点条目")
        row.tap()
        XCTAssertTrue(any(app, "rb.screen.03.detail").waitForExistence(timeout: 20), "通知正文页未打开。Tree:\n\(app.debugDescription)")
        let toggle = any(app, "rb.screen.03.detail.toggleRead")
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "详情缺少已读切换按钮")
        let before = toggle.label
        toggle.tap()
        let flipped = NSPredicate(format: "label != %@", before)
        expectation(for: flipped, evaluatedWith: toggle)
        waitForExpectations(timeout: 20)
        XCTAssertTrue(any(app, "rb.screen.03.detail.readState").waitForExistence(timeout: 5), "已读状态未更新")
        let afterFirst = toggle.label
        toggle.tap()
        let restored = NSPredicate(format: "label == %@", before)
        expectation(for: restored, evaluatedWith: toggle)
        waitForExpectations(timeout: 20)
        XCTAssertEqual(toggle.label, before, "两次切换后未恢复原状态（first=\(afterFirst)）")
    }

    // MARK: - 3h. Phase 0 #6b：停录后强杀 App，重开补传

    func testDeviceForceQuitResumesUpload() throws {
        let token = ProcessInfo.processInfo.environment["RB_DEPLOY_TOKEN"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !token.isEmpty else { throw XCTSkip("需要 TEST_RUNNER_RB_DEPLOY_TOKEN 才能核对上传总数") }
        let before = proxyRecordingTotal(token: token)
        XCTAssertGreaterThanOrEqual(before, 0, "读取上传总数失败")

        var app = launchRecordingRoot()
        try ensureRecordingConnection(app)
        let toggle = app.buttons["recording.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15), "录音页未显示起停按钮")
        toggle.tap()
        allowMicrophoneIfNeeded(in: app)
        let stopLabel = NSPredicate(format: "label == %@", "停止录音")
        expectation(for: stopLabel, evaluatedWith: toggle)
        waitForExpectations(timeout: 15)
        Thread.sleep(forTimeInterval: 6.0)
        toggle.tap()
        // 停录后立刻强杀，让上传中断在队列里。
        app.terminate()
        Thread.sleep(forTimeInterval: 1.0)

        app = launchRecordingRoot()
        let pending = any(app, "recording.pendingCount")
        XCTAssertTrue(pending.waitForExistence(timeout: 15), "重开后未显示待上传计数")
        let seen = pending.label
        let attachment = XCTAttachment(string: "pending at relaunch=\(seen)")
        attachment.name = "force-quit-pending"
        attachment.lifetime = .keepAlways
        add(attachment)
        expectation(for: NSPredicate(format: "label == '0'"), evaluatedWith: pending)
        waitForExpectations(timeout: 180)
        let after = proxyRecordingTotal(token: token)
        XCTAssertEqual(after, before + 1, "强杀重开后未补传成功（before=\(before) after=\(after) pendingAtRelaunch=\(seen)）")
    }

    /// 代理 GET /recordings?view=all 的 total（用部署 token，与 App 同口径）。
    private func proxyRecordingTotal(token: String) -> Int {
        var request = URLRequest(url: URL(string: "https://hermes.51jhow.com/api/plugins/recorderbean/v1/recordings?view=all&limit=1000")!)
        request.setValue(token, forHTTPHeaderField: "X-Hermes-Session-Token")
        var total = -1
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, _, _ in
            if let data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                total = (json["total"] as? Int)
                    ?? (json["count"] as? Int)
                    ?? (json["items"] as? [Any])?.count
                    ?? -1
            }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 25)
        return total
    }

    // MARK: - 3i. 屏 05 真机写入：新建任务后用代理软删

    func testDeviceTaskComposerCreatesTask() throws {
        let app = try launchShellOrSkip()
        XCTAssertTrue(switchTab(app, "收件箱/任务", marker: Id.hubScreen), "Hub 未显示")
        let tasksSegment = any(app, "hub.bean.segment.tasks")
        if tasksSegment.waitForExistence(timeout: 8) {
            tasksSegment.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(any(app, Id.tasksScreen).waitForExistence(timeout: 20), "未到达屏 05")
        let composerEntry = any(app, "rb.entry.taskComposer")
        scrollTo(app, composerEntry, maxSwipes: 12)
        XCTAssertTrue(composerEntry.waitForExistence(timeout: 10), "任务列表缺少新建入口")
        composerEntry.tap()
        XCTAssertTrue(any(app, Id.taskComposer).waitForExistence(timeout: 20), "新建任务页未出现")

        let stamp = Self.timestamp()
        let title = "p1device-task-\(stamp)"
        let field = app.textFields["rb.screen.05.composer.title"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "新建任务页没有标题输入框")
        field.tap()
        field.typeText(title)
        let save = app.buttons["rb.screen.05.composer.save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 8), "新建任务页没有创建按钮")
        if !save.isHittable { app.swipeUp() }
        save.tap()
        XCTAssertTrue(any(app, Id.taskComposer).waitForNonExistence(timeout: 25), "创建任务后未关闭表单")
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 25), "任务列表没有出现新建任务「\(title)」")

        cleanupTaskViaProxy(title: title)
    }

    /// 把本用例新建的任务软删（PATCH deleted=true），避免留在任务列表。
    private func cleanupTaskViaProxy(title: String) {
        let token = ProcessInfo.processInfo.environment["RB_DEPLOY_TOKEN"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !token.isEmpty else { return }
        var listRequest = URLRequest(url: URL(string: "https://hermes.51jhow.com/api/plugins/recorderbean/v1/tasks?limit=30")!)
        listRequest.setValue(token, forHTTPHeaderField: "X-Hermes-Session-Token")
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: listRequest) { data, _, _ in
            defer { done.signal() }
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["items"] as? [[String: Any]],
                  let target = items.first(where: { ($0["title"] as? String) == title }),
                  let id = target["id"] as? String,
                  let url = URL(string: "https://hermes.51jhow.com/api/plugins/recorderbean/v1/tasks/\(id)") else { return }
            var patch = URLRequest(url: url)
            patch.httpMethod = "PATCH"
            patch.setValue(token, forHTTPHeaderField: "X-Hermes-Session-Token")
            patch.setValue("application/json", forHTTPHeaderField: "Content-Type")
            patch.httpBody = try? JSONSerialization.data(withJSONObject: ["deleted": true])
            let inner = DispatchSemaphore(value: 0)
            URLSession.shared.dataTask(with: patch) { _, _, _ in inner.signal() }.resume()
            _ = inner.wait(timeout: .now() + 20)
        }.resume()
        _ = done.wait(timeout: .now() + 30)
    }

    // MARK: - 3j. 屏 22 真机写入：生成导出包 zip

    func testDeviceExportGeneratesZip() throws {
        let app = try launchShellOrSkip()
        XCTAssertTrue(switchTab(app, "录音", marker: Id.recordingScreen), "未能进入录音根页")
        scrollToTop(app)
        let exportEntry = any(app, "rb.entry.export")
        scrollTo(app, exportEntry, maxSwipes: 18)
        XCTAssertTrue(exportEntry.waitForExistence(timeout: 10), "录音根页缺少导出入口")
        exportEntry.tap()
        XCTAssertTrue(any(app, Id.exportScreen).waitForExistence(timeout: 20), "未到达屏 22")

        let start = any(app, "exportStart")
        XCTAssertTrue(start.waitForExistence(timeout: 15), "导出页缺少生成按钮")
        if !start.isEnabled {
            let todayRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "exportTodayRow-")).firstMatch
            let multiRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "exportMultiRow-")).firstMatch
            let row = todayRow.exists ? todayRow : multiRow
            if row.exists {
                scrollTo(app, row, maxSwipes: 18)
                row.tap()
            }
        }
        XCTAssertTrue(start.isEnabled, "导出页没有可生成的选择（先选一条录音/项目）")
        start.tap()

        let done = any(app, "exportSavedPath").waitForExistence(timeout: 120)
            || any(app, "exportFileName").waitForExistence(timeout: 10)
        XCTAssertTrue(done, "导出包未生成。Tree:\n\(app.debugDescription)")
        let file = any(app, "exportFileName")
        if file.exists {
            XCTAssertTrue(file.label.contains(".zip") || file.label.contains("导出"), "导出文件名异常：\(file.label)")
        }
    }

    // MARK: - 4a. 工作台入口（屏 24/18/20/21/19/17/16/22/07）

    func testDeviceWorkbenchEntries() throws {
        let app = try launchShellOrSkip()
        let entries: [(String, String, String)] = [
            ("rb.entry.projects", Id.projectList, "全部项目"),
            ("rb.entry.people", "rb.screen.18", "人"),
            ("rb.entry.meeting", "rb.screen.20", "会议"),
            ("rb.entry.dailyReview", "rb.screen.21", "昨日回顾"),
            ("rb.entry.research", "rb.screen.19", "查证"),
            ("rb.entry.reminders", "rb.screen.17", "提醒"),
            ("rb.entry.search", Id.searchScreen, "搜索"),
            ("rb.entry.export", Id.exportScreen, "导出"),
            ("rb.entry.settings", Id.settingsScreen, "设置")
        ]
        for (entryID, targetID, title) in entries {
            XCTAssertTrue(switchTab(app, "工作台", marker: Id.workbenchScreen), "未能回到工作台根页（切「\(title)」前）")
            scrollToTop(app)
            let element = any(app, entryID)
            scrollTo(app, element, maxSwipes: 18)
            guard element.exists, element.isHittable else {
                XCTFail("工作台缺少可点入口「\(title)」(\(entryID))。Tree:\n\(app.debugDescription)")
                continue
            }
            element.tap()
            if !any(app, targetID).waitForExistence(timeout: 25) {
                // 首击偶发落在滚动或动画中：重来一次。
                _ = switchTab(app, "工作台", marker: Id.workbenchScreen)
                scrollToTop(app)
                let again = any(app, entryID)
                scrollTo(app, again, maxSwipes: 18)
                if again.exists, again.isHittable { again.tap() }
                XCTAssertTrue(
                    any(app, targetID).waitForExistence(timeout: 25),
                    "工作台入口「\(title)」未到达 \(targetID)。Tree:\n\(app.debugDescription)"
                )
            }
            popToRoot(app, marker: Id.workbenchScreen, tabTitle: "工作台", tabMarker: Id.workbenchScreen)
        }
    }

    // MARK: - 4b. Hub 任务分段 + 详情增强（27/13/14）

    func testDeviceHubTasksAndDetailExtras() throws {
        let app = try launchShellOrSkip()
        XCTAssertTrue(switchTab(app, "收件箱/任务", marker: Id.hubScreen), "Hub 未显示 \(Id.hubScreen)")
        let taskSegment = any(app, "hub.bean.segment.tasks")
        XCTAssertTrue(taskSegment.waitForExistence(timeout: 10), "Hub 未显示录音豆任务分段入口。Tree:\n\(app.debugDescription)")
        // 真机的 isHittable 在分段控件上偶发为 false，按存在即用坐标点击。
        taskSegment.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(any(app, Id.tasksScreen).waitForExistence(timeout: 20), "Hub 任务分段未到达屏 05。Tree:\n\(app.debugDescription)")

        let composer = any(app, "rb.entry.taskComposer")
        scrollTo(app, composer, maxSwipes: 12)
        XCTAssertTrue(composer.exists, "任务列表缺少新建入口")
        if composer.isHittable { composer.tap() }
        XCTAssertTrue(any(app, Id.taskComposer).waitForExistence(timeout: 20), "任务新建页未出现。Tree:\n\(app.debugDescription)")
        let close = any(app, "rb.screen.05.composer.close")
        if close.waitForExistence(timeout: 5) { close.tap() }

        // 全部录音 → 详情
        popToRoot(app, marker: Id.recordingScreen, tabTitle: "录音", tabMarker: Id.recordingScreen)
        XCTAssertTrue(any(app, Id.recordingScreen).waitForExistence(timeout: 10), "未能回到录音根页")
        scrollToTop(app)
        let allEntry = any(app, "rb.entry.recordings")
        scrollTo(app, allEntry, maxSwipes: 18)
        XCTAssertTrue(allEntry.waitForExistence(timeout: 10), "录音根页缺少全部录音入口")
        allEntry.tap()
        XCTAssertTrue(any(app, Id.recordingsScreen).waitForExistence(timeout: 20), "全部录音未显示")
        let item = app.buttons["recording.library.item"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 30), "全部录音列表没有可点条目")
        item.tap()
        XCTAssertTrue(any(app, Id.detailScreen).waitForExistence(timeout: 20), "未进入详情")
        XCTAssertTrue(any(app, Id.followUp).waitForExistence(timeout: 12), "详情缺少屏 27 组件")
        XCTAssertTrue(any(app, "followUpAskButton").waitForExistence(timeout: 8), "屏 27 缺少追问按钮")

        let chatEntry = any(app, "recording.detail.ideaChat")
        scrollTo(app, chatEntry, maxSwipes: 18)
        XCTAssertTrue(chatEntry.waitForExistence(timeout: 10), "详情缺少问入口")
        if chatEntry.isHittable { chatEntry.tap() }
        XCTAssertTrue(any(app, Id.chatScreen).waitForExistence(timeout: 20), "未到达屏 13")
        popToRoot(app, marker: Id.detailScreen, tabTitle: "录音", tabMarker: Id.recordingScreen)

        let shareEntry = any(app, "recording.detail.share")
        scrollTo(app, shareEntry, maxSwipes: 18)
        XCTAssertTrue(shareEntry.waitForExistence(timeout: 10), "详情缺少分享入口")
        if shareEntry.isHittable { shareEntry.tap() }
        XCTAssertTrue(any(app, Id.shareScreen).waitForExistence(timeout: 20), "未到达屏 14")
    }

    // MARK: - 4c. 项目列表/新建/详情/编辑/删除确认（24/25/15/26）

    func testDeviceProjectsForms() throws {
        let app = try launchShellOrSkip()
        XCTAssertTrue(switchTab(app, "工作台", marker: Id.workbenchScreen), "未能进入工作台")
        let projects = any(app, "rb.entry.projects")
        scrollToTop(app)
        scrollTo(app, projects, maxSwipes: 18)
        XCTAssertTrue(projects.waitForExistence(timeout: 10), "工作台缺少全部项目入口")
        projects.tap()
        XCTAssertTrue(any(app, Id.projectList).waitForExistence(timeout: 20), "未进入全部项目")

        let newProject = any(app, "rb.entry.projectNew")
        XCTAssertTrue(newProject.waitForExistence(timeout: 10), "全部项目缺少新建入口")
        newProject.tap()
        XCTAssertTrue(any(app, Id.projectEdit).waitForExistence(timeout: 20), "新建项目未显示 rb.screen.25")
        let closeEdit = any(app, "rb.project25.close")
        if closeEdit.waitForExistence(timeout: 5) { closeEdit.tap() }
        XCTAssertTrue(any(app, Id.projectList).waitForExistence(timeout: 10), "关闭新建表单未回到项目列表")

        let firstRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "rb.projects.row.")).firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 25), "项目列表为空，无法进入项目详情")
        firstRow.tap()
        XCTAssertTrue(any(app, Id.projectScreen).waitForExistence(timeout: 25), "未进入项目详情")

        let edit = any(app, "rb.project15.edit")
        scrollTo(app, edit, maxSwipes: 20)
        XCTAssertTrue(edit.waitForExistence(timeout: 10), "项目详情缺少编辑入口")
        if edit.isHittable { edit.tap() }
        XCTAssertTrue(any(app, Id.projectEdit).waitForExistence(timeout: 20), "项目详情编辑未显示 rb.screen.25")
        let closeEdit2 = any(app, "rb.project25.close")
        if closeEdit2.waitForExistence(timeout: 5) { closeEdit2.tap() }
        XCTAssertTrue(any(app, Id.projectScreen).waitForExistence(timeout: 10), "关闭编辑未回到项目详情")

        let delete = any(app, "rb.project15.delete")
        for _ in 0..<12 where !delete.exists { app.swipeUp() }
        XCTAssertTrue(delete.waitForExistence(timeout: 10), "项目详情缺少删除入口")
        if delete.isHittable { delete.tap() }
        XCTAssertTrue(any(app, Id.projectDelete).waitForExistence(timeout: 20), "删除确认未显示 rb.screen.26")
        let closeDelete = any(app, "rb.project26.close")
        if closeDelete.waitForExistence(timeout: 5) { closeDelete.tap() }
    }

    private func returnToRoot(_ app: XCUIApplication, marker: String, reopen: () -> Void) {
        if any(app, marker).waitForExistence(timeout: 2) { return }
        let labels = ["Back", "BackButton", "返回", "Done", "完成", "关闭"]
        for label in labels {
            let button = app.navigationBars.buttons[label].firstMatch
            if button.exists, button.isHittable { button.tap(); break }
        }
        if any(app, marker).waitForExistence(timeout: 3) { return }
        let firstNavButton = app.navigationBars.buttons.element(boundBy: 0)
        if firstNavButton.exists, firstNavButton.isHittable { firstNavButton.tap() }
        if any(app, marker).waitForExistence(timeout: 3) { return }
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
        if !any(app, marker).waitForExistence(timeout: 3) { reopen() }
    }
}
