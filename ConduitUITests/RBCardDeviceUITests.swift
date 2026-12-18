import XCTest

/// 方案 51 真机验收（A5 卡在场）：扫描/重连、卡上录短/暂停/继续/停止、取回→入库→上传、
/// 本机待处理来源、与手机录音互斥、卡上删除、强杀时卡仍在录（pendingStop）。
/// 真机走真实 CoreBluetooth/GATT；`RB_CARD_MOCK=0`，`RB_CARD_FETCH=0` 只手动取回刚录的一份。
final class RBCardDeviceUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func attachScreenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func allowSystemPrompt() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["允许", "好", "OK", "Allow", "允许一次", "使用 App 时允许"] {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: 1.2) { button.tap(); return }
        }
    }

    private func launchCardApp(resetBinding: Bool = false) -> XCUIApplication {
        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_CARD_MOCK"] = "0"
        app.launchEnvironment["RB_CARD_FETCH"] = "0"
        app.launchEnvironment["RB_UITEST_BYPASS_FACEID"] = "1"
        if resetBinding { app.launchEnvironment["RB_CARD_RESET_BINDING"] = "1" }
        app.launch()
        return app
    }

    private func openRecordingRoot(_ app: XCUIApplication) {
        let entry = app.buttons["recording.loginEntry"]
        let tab = app.buttons["录音"].firstMatch
        let deadline = Date().addingTimeInterval(18)
        while Date() < deadline {
            if tab.exists && tab.isHittable {
                tab.tap()
                break
            }
            if entry.exists && entry.isHittable {
                entry.tap()
                if app.buttons["recording.toggle"].waitForExistence(timeout: 6) { break }
            }
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(any(app, "sourceSwitcher.card").waitForExistence(timeout: 15),
                      "没有录音入口/来源分段。Tree:\n\(app.debugDescription)")
    }

    /// 已绑定会直接自动连接；绑定丢失或找不到入口时才走连接→扫描→点设备。
    private func ensureCardConnected(_ app: XCUIApplication) {
        XCTAssertTrue(any(app, "sourceSwitcher.card").waitForExistence(timeout: 15), "没有来源分段")
        any(app, "sourceSwitcher.card").tap()

        var tappedConnect = false
        var tappedScan = false
        var tappedRow = false
        let deadline = Date().addingTimeInterval(75)
        while Date() < deadline {
            if any(app, "cardRecordButton").exists || any(app, "cardStopButton").exists { break }
            let connect = any(app, "cardConnectButton")
            if !tappedConnect, connect.exists, connect.isHittable {
                connect.tap()
                tappedConnect = true
                Thread.sleep(forTimeInterval: 1.0)
                continue
            }
            let scan = any(app, "cardScanButton")
            if !tappedScan, scan.exists, scan.isHittable {
                scan.tap()
                allowSystemPrompt()
                tappedScan = true
                Thread.sleep(forTimeInterval: 1.0)
                continue
            }
            if tappedScan, !tappedRow {
                let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "cardDeviceRow.")).firstMatch
                if row.exists, row.isHittable {
                    row.tap()
                    tappedRow = true
                    Thread.sleep(forTimeInterval: 1.0)
                    continue
                }
            }
            Thread.sleep(forTimeInterval: 1.5)
        }
        let done = any(app, "cardSheetDone")
        if done.exists, any(app, "cardRecordButton").exists || any(app, "cardStopButton").exists {
            done.tap()
        }
        let connected = any(app, "cardRecordButton").waitForExistence(timeout: 30) || any(app, "cardStopButton").exists
        XCTAssertTrue(connected, "卡未连接。Tree:\n\(app.debugDescription)")
        Thread.sleep(forTimeInterval: 1.0)
    }

    private func minutePrefixNow() -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone.current
        fmt.dateFormat = "yyyyMMdd-HHmm"
        return "note\(fmt.string(from: Date()))"
    }

    private func startCardRecording(_ app: XCUIApplication) {
        let start = any(app, "cardRecordButton")
        XCTAssertTrue(start.waitForExistence(timeout: 25), "卡面板没有起录按钮")
        start.tap()
        XCTAssertTrue(any(app, "cardPauseButton").waitForExistence(timeout: 15), "起录后没有暂停按钮")
    }

    private func stopCardRecording(_ app: XCUIApplication) {
        let stop = any(app, "cardStopButton")
        XCTAssertTrue(stop.waitForExistence(timeout: 10), "缺少卡停止按钮")
        stop.tap()
        XCTAssertTrue(any(app, "cardRecordButton").waitForExistence(timeout: 40), "停止后没有回到可起录态")
        // 停录后卡片面板会切换控件并回填最近文件，等动画/重排稳定再继续点击。
        Thread.sleep(forTimeInterval: 1.0)
    }

    private func openCardSheet(_ app: XCUIApplication) {
        let manage = any(app, "cardManageButton")
        XCTAssertTrue(manage.waitForExistence(timeout: 15), "卡面板没有管理按钮。Tree:\n\(app.debugDescription)")
        for _ in 0..<8 where !(manage.exists && manage.isHittable) {
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertTrue(manage.exists && manage.isHittable, "管理按钮不可点。Tree:\n\(app.debugDescription)")
        manage.tap()
        XCTAssertTrue(any(app, "cardFetchButton").waitForExistence(timeout: 20),
                      "管理页未打开。Tree:\n\(app.debugDescription)")
    }

    private func closeCardSheet(_ app: XCUIApplication) {
        let done = any(app, "cardSheetDone")
        if done.waitForExistence(timeout: 3), done.isHittable { done.tap() }
        Thread.sleep(forTimeInterval: 1)
    }

    private func assertDeviceInfoVisible(_ app: XCUIApplication) {
        for label in ["序列号", "固件", "电量", "剩余容量"] {
            let el = app.staticTexts.matching(NSPredicate(
                format: "label == %@ OR label BEGINSWITH %@", label, label + "、"
            )).firstMatch
            XCTAssertTrue(el.waitForExistence(timeout: 10),
                          "管理页缺少设备信息「\(label)」。Tree:\n\(app.debugDescription)")
        }
    }

    private func newestFileRow(_ app: XCUIApplication, minutePrefix: String) -> XCUIElement {
        let pred = NSPredicate(format: "identifier BEGINSWITH %@ AND identifier CONTAINS %@",
                               "cardFileRow.", minutePrefix)
        var bestID: String?
        var refreshed = false
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            let ids = app.descendants(matching: .any).matching(pred).allElementsBoundByIndex.map { $0.identifier }
            let candidates = ids.filter { $0.contains(".opus") }
            if let maxID = candidates.max() {
                bestID = maxID
                break
            }
            if !refreshed {
                let refresh = any(app, "cardRefreshListButton")
                if refresh.exists, refresh.isHittable {
                    refresh.tap()
                    refreshed = true
                }
            }
            Thread.sleep(forTimeInterval: 1.5)
        }
        XCTAssertNotNil(bestID, "管理页没有新录的文件 \(minutePrefix)*。Tree:\n\(app.debugDescription)")
        return app.descendants(matching: .any).matching(identifier: bestID!).firstMatch
    }

    private func fileID(from row: XCUIElement) -> String {
        let rowID = row.identifier
        return rowID.hasPrefix("cardFileRow.") ? String(rowID.dropFirst("cardFileRow.".count)) : rowID
    }

    private func fileStateLabel(_ app: XCUIApplication, fileID: String) -> String {
        let el = app.staticTexts.matching(identifier: "cardFileState.\(fileID)").firstMatch
        return el.exists ? el.label : ""
    }

    private static func durationSeconds(from label: String) -> Int {
        for part in label.split(separator: " ") {
            let bits = part.split(separator: ":")
            if bits.count == 2, let minutes = Int(bits[0]), let seconds = Int(bits[1]) {
                return minutes * 60 + seconds
            }
        }
        return 0
    }

    private func findHittableRowButton(_ app: XCUIApplication, rowID: String, identifier: String, label: String) -> XCUIElement? {
        if let b = app.buttons.matching(identifier: identifier).allElementsBoundByIndex
            .first(where: { $0.isHittable && $0.label == label }) {
            return b
        }
        return app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", rowID, label))
            .allElementsBoundByIndex.first(where: { $0.isHittable })
    }

    private func tapRowButton(_ app: XCUIApplication, rowID: String, identifier: String, label: String) {
        var button = findHittableRowButton(app, rowID: rowID, identifier: identifier, label: label)
        var scrolls = 0
        while button == nil && scrolls < 12 {
            app.swipeUp()
            scrolls += 1
            button = findHittableRowButton(app, rowID: rowID, identifier: identifier, label: label)
        }
        guard let button else {
            XCTFail("找不到可点的 \(label) 按钮（row=\(rowID)）。Tree:\n\(app.debugDescription)")
            return
        }
        button.tap()
    }

    private func waitForIngested(_ app: XCUIApplication, rowID: String, fileID: String, timeout: TimeInterval = 120) -> Bool {
        let stateID = "cardFileState.\(fileID)"
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let stateText = app.staticTexts.matching(identifier: stateID).firstMatch
            if stateText.exists && (stateText.label.contains("已入库") || stateText.label.contains("已取回")) {
                return true
            }
            if app.descendants(matching: .any).matching(identifier: rowID).count == 0 {
                return true
            }
            Thread.sleep(forTimeInterval: 2)
        }
        return false
    }

    private func openPendingScreen(_ app: XCUIApplication) {
        let entry = any(app, "rb.entry.pending")
        var scrolls = 0
        while !(entry.exists && entry.isHittable) && scrolls < 12 {
            app.swipeUp()
            scrolls += 1
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertTrue(entry.exists && entry.isHittable,
                      "录音根页找不到本机待处理入口。Tree:\n\(app.debugDescription)")
        entry.tap()
        XCTAssertTrue(any(app, "rb.screen.12").waitForExistence(timeout: 15), "未进入本机待处理页")
    }

    private func confirmDeleteDialog(_ app: XCUIApplication) {
        let pred = NSPredicate(format: "label == %@", "删除")
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            // 确认弹层按钮不带卡片行标识；排除管理页行内的「删除」按钮。
            let candidates = app.buttons.matching(pred).allElementsBoundByIndex.filter {
                $0.isHittable && !$0.identifier.contains("cardFileMenu") && !$0.identifier.contains("cardFileRow")
            }
            if let b = candidates.last {
                b.tap()
                return
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTFail("删除确认弹层没有出现。Tree:\n\(app.debugDescription)")
    }

    // MARK: - C1 / C2：清绑后扫描连接，重开自动重连

    func testCardScanResetConnectAndRebind() throws {
        let app = launchCardApp(resetBinding: true)
        openRecordingRoot(app)
        any(app, "sourceSwitcher.card").tap()

        let connect = any(app, "cardConnectButton")
        XCTAssertTrue(connect.waitForExistence(timeout: 20), "清空绑定后没有连接入口。Tree:\n\(app.debugDescription)")
        connect.tap()
        let scan = any(app, "cardScanButton")
        XCTAssertTrue(scan.waitForExistence(timeout: 15), "连接页没有扫描按钮")
        scan.tap()
        allowSystemPrompt()
        let deviceRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "cardDeviceRow.")).firstMatch
        XCTAssertTrue(deviceRow.waitForExistence(timeout: 25), "扫描后没有发现录音卡。Tree:\n\(app.debugDescription)")
        deviceRow.tap()

        let disconnect = any(app, "cardDisconnectButton")
        XCTAssertTrue(disconnect.waitForExistence(timeout: 30), "扫描连接后管理页没有显示已连接。Tree:\n\(app.debugDescription)")
        assertDeviceInfoVisible(app)
        attachScreenshot(app, "C1-card-device-info")
        any(app, "cardSheetDone").tap()
        XCTAssertTrue(any(app, "cardRecordButton").waitForExistence(timeout: 20), "关闭管理页后卡面板没有起录按钮")
        attachScreenshot(app, "C1-card-connected-panel")

        app.terminate()
        let relaunched = launchCardApp()
        openRecordingRoot(relaunched)
        any(relaunched, "sourceSwitcher.card").tap()
        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline {
            if any(relaunched, "cardRecordButton").exists { break }
            if any(relaunched, "cardConnectButton").exists {
                XCTFail("重开 App 后没有自动重连，出现连接按钮。Tree:\n\(relaunched.debugDescription)")
                return
            }
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(any(relaunched, "cardRecordButton").exists, "重开 App 后 45s 内未自动重连")
        XCTAssertFalse(any(relaunched, "cardConnectButton").exists, "自动重连后不应出现连接按钮")
        attachScreenshot(relaunched, "C2-card-rebound")
    }

    // MARK: - C3 / C5 / C6 / C7：卡上短录 → 取回入库 → 上传闭环 → 待处理来源

    func testRealCardScanConnectRecordFetch() throws {
        let app = launchCardApp()
        openRecordingRoot(app)
        ensureCardConnected(app)

        let prefix = minutePrefixNow()
        startCardRecording(app)
        Thread.sleep(forTimeInterval: 8.0)
        let timerBeforeStop = any(app, "cardTimerText").label
        stopCardRecording(app)
        print("[CardDeviceUITests] C3 recorded timer=\(timerBeforeStop) expectedPrefix=\(prefix)")

        openCardSheet(app)
        let row = newestFileRow(app, minutePrefix: prefix)
        let rowID = row.identifier
        let fileID = fileID(from: row)
        let initialLabel = fileStateLabel(app, fileID: fileID)
        print("[CardDeviceUITests] C3 new row=\(rowID) state=\(initialLabel)")
        XCTAssertTrue(initialLabel.contains("未取回"), "刚录的文件应显示未取回，实际：\(initialLabel)")

        tapRowButton(app, rowID: rowID, identifier: "cardFileIngestButton.\(fileID)", label: "取回")
        XCTAssertTrue(waitForIngested(app, rowID: rowID, fileID: fileID),
                      "取回后 120s 内文件未显示已入库/已取回。Tree:\n\(app.debugDescription)")
        print("[CardDeviceUITests] C5 ingested state=\(fileStateLabel(app, fileID: fileID))")
        attachScreenshot(app, "C5-card-ingested")

        closeCardSheet(app)
        openPendingScreen(app)
        let a5Title = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "A5 录音卡 · 00ED")).firstMatch
        XCTAssertTrue(a5Title.waitForExistence(timeout: 20), "本机待处理页没有 A5 录音卡标题行。Tree:\n\(app.debugDescription)")
        let a5Meta = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "来源 A5 录音卡")).firstMatch
        XCTAssertTrue(a5Meta.waitForExistence(timeout: 20), "本机待处理页没有来源 A5 录音卡副标题")
        attachScreenshot(app, "C7-pending-a5-row")

        Thread.sleep(forTimeInterval: 3)
        let pendingCount = any(app, "rb.pending.count")
        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline {
            if pendingCount.exists && pendingCount.label == "0" { break }
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertEqual(pendingCount.label, "0", "卡录音上传后待传数应归零")
    }

    // MARK: - C4 / C12：暂停继续（时长含两段）→ 入库 → 卡上删除不影响本机

    func testCardPauseResumeIngestAndDelete() throws {
        let app = launchCardApp()
        openRecordingRoot(app)
        ensureCardConnected(app)

        let prefix = minutePrefixNow()
        startCardRecording(app)
        Thread.sleep(forTimeInterval: 3)
        let timerBeforePause = any(app, "cardTimerText").label
        any(app, "cardPauseButton").tap()
        XCTAssertTrue(any(app, "cardResumeButton").waitForExistence(timeout: 15), "暂停后没有继续按钮")
        let pausedState = any(app, "cardStateText").label
        XCTAssertTrue(pausedState.contains("暂停"), "暂停状态文案不对：\(pausedState)")
        let frozen1 = any(app, "cardTimerText").label
        Thread.sleep(forTimeInterval: 2)
        let frozen2 = any(app, "cardTimerText").label
        XCTAssertEqual(frozen1, frozen2, "暂停期间计时未冻结：\(frozen1) -> \(frozen2)")

        any(app, "cardResumeButton").tap()
        XCTAssertTrue(any(app, "cardPauseButton").waitForExistence(timeout: 15), "继续后没有暂停按钮")
        Thread.sleep(forTimeInterval: 3)
        let timerBeforeStop = any(app, "cardTimerText").label
        stopCardRecording(app)
        print("[CardDeviceUITests] C4 beforePause=\(timerBeforePause) frozen=\(frozen1) beforeStop=\(timerBeforeStop)")

        openCardSheet(app)
        let row = newestFileRow(app, minutePrefix: prefix)
        let rowID = row.identifier
        let fileID = fileID(from: row)
        let stateLabel = fileStateLabel(app, fileID: fileID)
        print("[CardDeviceUITests] C4 card file state=\(stateLabel)")
        let seconds = Self.durationSeconds(from: stateLabel)
        XCTAssertGreaterThanOrEqual(seconds, 5, "暂停/继续后的文件时长应包含两段：\(stateLabel)")

        tapRowButton(app, rowID: rowID, identifier: "cardFileIngestButton.\(fileID)", label: "取回")
        XCTAssertTrue(waitForIngested(app, rowID: rowID, fileID: fileID),
                      "暂停继续的文件取回后 120s 内未入库。Tree:\n\(app.debugDescription)")
        print("[CardDeviceUITests] C4 ingested=\(fileStateLabel(app, fileID: fileID))")
        attachScreenshot(app, "C4-card-file-ingested")

        tapRowButton(app, rowID: rowID, identifier: "cardFileMenu.\(fileID)", label: "删除")
        confirmDeleteDialog(app)
        let goneDeadline = Date().addingTimeInterval(30)
        while Date() < goneDeadline {
            if app.descendants(matching: .any).matching(identifier: rowID).count == 0 { break }
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: rowID).count, 0,
                       "删除后卡片列表仍显示该文件")
        attachScreenshot(app, "C12-after-delete")
    }

    // MARK: - C8：手机录音与卡录音互斥

    func testCardInterlockWithPhone() throws {
        let app = launchCardApp()
        openRecordingRoot(app)
        ensureCardConnected(app)

        // 卡录音中：手机起录应被拒并给人话提示。
        startCardRecording(app)
        Thread.sleep(forTimeInterval: 1.5)
        any(app, "sourceSwitcher.phone").tap()
        XCTAssertTrue(any(app, "recording.toggle").waitForExistence(timeout: 10), "切到手机后没有录音按钮")
        any(app, "recording.toggle").tap()
        let blocked = any(app, "recording.error")
        XCTAssertTrue(blocked.waitForExistence(timeout: 10), "卡录音中手机起录没有被拒。Tree:\n\(app.debugDescription)")
        XCTAssertTrue(blocked.label.contains("录音卡正在录音"), "手机侧拒绝文案不对：\(blocked.label)")
        XCTAssertFalse(any(app, "recording.stop").exists, "卡录音中手机侧不应进入录音态")
        attachScreenshot(app, "C8-phone-blocked-by-card")

        any(app, "sourceSwitcher.card").tap()
        XCTAssertTrue(any(app, "cardStopButton").waitForExistence(timeout: 10), "回卡面板后停止按钮不见了")
        stopCardRecording(app)

        // 手机录音中：卡起录应被拒并给人话提示。
        any(app, "sourceSwitcher.phone").tap()
        XCTAssertTrue(any(app, "recording.toggle").waitForExistence(timeout: 10), "手机侧没有录音按钮")
        any(app, "recording.toggle").tap()
        XCTAssertTrue(any(app, "recording.stop").waitForExistence(timeout: 20), "手机没有开始录音")
        Thread.sleep(forTimeInterval: 1.5)
        any(app, "sourceSwitcher.card").tap()
        let cardStart = any(app, "cardRecordButton")
        XCTAssertTrue(cardStart.waitForExistence(timeout: 10), "卡面板没有起录按钮")
        cardStart.tap()
        let cardError = any(app, "cardErrorText")
        XCTAssertTrue(cardError.waitForExistence(timeout: 10), "手机录音中卡起录没有被拒。Tree:\n\(app.debugDescription)")
        XCTAssertTrue(cardError.label.contains("手机正在录音"), "卡侧拒绝文案不对：\(cardError.label)")
        XCTAssertFalse(any(app, "cardPauseButton").exists, "手机录音中卡不应进入录音态")
        attachScreenshot(app, "C8-card-blocked-by-phone")

        // 收尾：停掉手机录音。
        any(app, "sourceSwitcher.phone").tap()
        let stop = any(app, "recording.stop")
        if stop.waitForExistence(timeout: 10), stop.isHittable { stop.tap() }
        Thread.sleep(forTimeInterval: 2)
    }

    // MARK: - C13：卡录音中强杀 App，重开先停止上一次卡录音

    func testCardPendingStopAfterKill() throws {
        let app = launchCardApp()
        openRecordingRoot(app)
        ensureCardConnected(app)

        // 清理上一次失败可能遗留的 pendingStop。
        if any(app, "cardPendingStopText").exists, any(app, "cardStopButton").exists {
            any(app, "cardStopButton").tap()
            XCTAssertTrue(any(app, "cardRecordButton").waitForExistence(timeout: 40), "清理遗留 pendingStop 失败")
        }

        let prefix = minutePrefixNow()
        startCardRecording(app)
        Thread.sleep(forTimeInterval: 2)

        // 不点停止，直接杀 App；卡片硬件继续录。
        app.terminate()
        Thread.sleep(forTimeInterval: 2)

        let relaunched = launchCardApp()
        openRecordingRoot(relaunched)
        any(relaunched, "sourceSwitcher.card").tap()
        let warning = any(relaunched, "cardPendingStopText")
        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline {
            if warning.exists { break }
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(warning.waitForExistence(timeout: 10),
                      "重开后未显示上一次卡录音可能还在继续。Tree:\n\(relaunched.debugDescription)")
        XCTAssertTrue(warning.label.contains("上一次卡录音可能还在继续"), "警告文案不对：\(warning.label)")
        XCTAssertFalse(any(relaunched, "cardRecordButton").exists, "pendingStop 时不应出现开始录音按钮")
        attachScreenshot(relaunched, "C13-pending-stop-warning")

        let stop = any(relaunched, "cardStopButton")
        XCTAssertTrue(stop.waitForExistence(timeout: 10), "pendingStop 时没有停止按钮")
        stop.tap()
        XCTAssertTrue(any(relaunched, "cardRecordButton").waitForExistence(timeout: 40),
                      "停止上次卡录音后未回到可起录态。Tree:\n\(relaunched.debugDescription)")
        XCTAssertFalse(any(relaunched, "cardPendingStopText").exists, "停止后 pendingStop 文案未消失")
        attachScreenshot(relaunched, "C13-after-stop")

        openCardSheet(relaunched)
        _ = newestFileRow(relaunched, minutePrefix: prefix)
        closeCardSheet(relaunched)
    }
}
