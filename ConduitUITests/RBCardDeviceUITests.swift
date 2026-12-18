import XCTest

/// 方案 51 真机验收（A5 卡在场）：扫描 → 连接 → 卡上录 8s → 停止 → 列表 → 取回 → 入库 → 上传。
/// 与 `RBCardUITests`（Mock）不同：这里 `RB_CARD_MOCK=0`，走真实 CoreBluetooth/GATT。
/// 不重置 Keychain（保留手机登录/连接），只清卡绑定（`RB_CARD_RESET_BINDING=1`）。
final class RBCardDeviceUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func allowBluetoothIfNeeded() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["允许", "好", "OK", "Allow", "允许一次", "使用 App 时允许"] {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: 1.5) { button.tap(); return }
        }
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    func testRealCardScanConnectRecordFetch() throws {
        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_CARD_MOCK"] = "0"
        app.launchEnvironment["RB_UITEST_BYPASS_FACEID"] = "1"
        app.launchEnvironment["RB_CARD_RESET_BINDING"] = "1"
        addUIInterruptionMonitor(withDescription: "Bluetooth") { alert in
            for label in ["允许", "好", "OK", "Allow", "允许一次", "使用 App 时允许"] {
                let button = alert.buttons[label]
                if button.exists { button.tap(); return true }
            }
            return false
        }
        app.launch()

        let entry = app.buttons["recording.loginEntry"]
        if entry.waitForExistence(timeout: 12) {
            entry.tap()
            if !app.buttons["recording.toggle"].waitForExistence(timeout: 6) { entry.tap() }
        } else {
            let tab = app.buttons["录音"].firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: 10), "没有录音入口。Tree:\n\(app.debugDescription)")
            tab.tap()
        }

        XCTAssertTrue(any(app, "sourceSwitcher.card").waitForExistence(timeout: 15), "没有来源分段")
        any(app, "sourceSwitcher.card").tap()

        let connect = any(app, "cardConnectButton")
        let manage = any(app, "cardManageButton")
        XCTAssertTrue(connect.waitForExistence(timeout: 30) || manage.waitForExistence(timeout: 5),
                      "卡面板既没有连接也没有管理入口。Tree:\n\(app.debugDescription)")
        if connect.exists { connect.tap() } else { manage.tap() }

        let scan = any(app, "cardScanButton")
        XCTAssertTrue(scan.waitForExistence(timeout: 15), "管理页没有扫描按钮")
        scan.tap()
        allowBluetoothIfNeeded()
        app.tap()

        let deviceRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "cardDeviceRow.")).firstMatch
        XCTAssertTrue(deviceRow.waitForExistence(timeout: 25), "扫描后没有发现录音卡。Tree:\n\(app.debugDescription)")
        deviceRow.tap()

        let disconnect = any(app, "cardDisconnectButton")
        XCTAssertTrue(disconnect.waitForExistence(timeout: 30), "连接后没有进入管理页。Tree:\n\(app.debugDescription)")
        XCTAssertTrue(any(app, "cardRefreshListButton").waitForExistence(timeout: 10), "管理页没有刷新列表")
        any(app, "cardSheetDone").tap()

        let start = any(app, "cardRecordButton")
        XCTAssertTrue(start.waitForExistence(timeout: 20), "卡面板没有起录按钮")
        start.tap()
        XCTAssertTrue(any(app, "cardPauseButton").waitForExistence(timeout: 15), "卡上起录后没有暂停按钮")
        Thread.sleep(forTimeInterval: 8.0)
        XCTAssertTrue(any(app, "cardStopButton").waitForExistence(timeout: 5), "卡录像缺少停止按钮")
        any(app, "cardStopButton").tap()
        XCTAssertTrue(start.waitForExistence(timeout: 25), "停止后没有回到可起录态。Tree:\n\(app.debugDescription)")

        // 停止后卡列表出现新文件；取回第一份未取回的录音。
        any(app, "cardManageButton").tap()
        let fileRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "cardFileRow.")).firstMatch
        XCTAssertTrue(fileRow.waitForExistence(timeout: 20) || disconnect.waitForExistence(timeout: 10),
                      "管理页没有文件行。Tree:\n\(app.debugDescription)")
        let fetch = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "cardFileIngestButton.")).firstMatch
        if fetch.waitForExistence(timeout: 10) {
            fetch.tap()
        } else {
            // 起录后若已经自动取回，则直接看「已入库/已取回」状态。
        }
        // 等取回/入库状态或者待传计数发生变化；最长 90s（短录音）。
        let done = any(app, "cardFileRow").waitForExistence(timeout: 5)
        _ = done
        let ingested = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "已入库", "已取回"))
            .firstMatch
        XCTAssertTrue(ingested.waitForExistence(timeout: 90), "取回后没有出现「已入库/已取回」。Tree:\n\(app.debugDescription)")
        any(app, "cardSheetDone").tap()

        // 本机待传最终归零（代理上传成功后）。
        let pending = any(app, "recording.pendingCount")
        any(app, "sourceSwitcher.phone").tap()
        XCTAssertTrue(pending.waitForExistence(timeout: 10), "没有待传计数")
        let zero = NSPredicate(format: "label == '0'")
        expectation(for: zero, evaluatedWith: pending)
        waitForExpectations(timeout: 120)
    }
}
