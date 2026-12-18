import XCTest

/// 方案 51 真机验收（A5 卡在场）：扫描 → 连接 → 卡上录 8s → 停止 → 取回最新一份 → 入库 → 代理上传。
/// 与 `RBCardUITests`（Mock）不同：这里 `RB_CARD_MOCK=0`，走真实 CoreBluetooth/GATT。
/// 不重置 Keychain（保留手机登录与已有绑定）；关闭自动取回（`RB_CARD_FETCH=0`），
/// 只手动取回刚录的那一份，避免连上后把卡上历史文件全部排队、拖长验收。
final class RBCardDeviceUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func allowSystemPrompt() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["允许", "好", "OK", "Allow", "允许一次", "使用 App 时允许"] {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: 1.2) { button.tap(); return }
        }
    }

    func testRealCardScanConnectRecordFetch() throws {
        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_CARD_MOCK"] = "0"
        app.launchEnvironment["RB_CARD_FETCH"] = "0"
        app.launchEnvironment["RB_UITEST_BYPASS_FACEID"] = "1"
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

        // 1) 录音卡分段
        XCTAssertTrue(any(app, "sourceSwitcher.card").waitForExistence(timeout: 15), "没有来源分段")
        any(app, "sourceSwitcher.card").tap()

        // 2) 已绑定会直接连；否则连接 → 扫描 → 点设备
        let connect = any(app, "cardConnectButton")
        let manage = any(app, "cardManageButton")
        XCTAssertTrue(connect.waitForExistence(timeout: 30) || manage.waitForExistence(timeout: 5),
                      "卡面板既没有连接也没有管理入口。Tree:\n\(app.debugDescription)")
        if !connect.exists, manage.exists {
            // 已连接：继续
        } else if connect.exists {
            connect.tap()
        }
        if any(app, "cardScanButton").waitForExistence(timeout: 10) {
            any(app, "cardScanButton").tap()
            allowSystemPrompt()
            let deviceRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "cardDeviceRow.")).firstMatch
            XCTAssertTrue(deviceRow.waitForExistence(timeout: 25), "扫描后没有发现录音卡。Tree:\n\(app.debugDescription)")
            deviceRow.tap()
        }
        // 连上以后列表页会被连接页替换；管理页可能已自行关闭，回到面板再判断。
        let disconnect = any(app, "cardDisconnectButton")
        if !disconnect.waitForExistence(timeout: 25) {
            let done = any(app, "cardSheetDone")
            if done.exists { done.tap() }
        }
        XCTAssertTrue(any(app, "cardRecordButton").waitForExistence(timeout: 30),
                      "卡面板不可用（可能未连接）。Tree:\n\(app.debugDescription)")
        XCTAssertTrue(any(app, "rb.screen.01").exists || any(app, "rb.screen.01").waitForExistence(timeout: 5),
                      "不在录音根页")

        // 3) 卡上录 8s
        let start = any(app, "cardRecordButton")
        XCTAssertTrue(start.waitForExistence(timeout: 25), "卡面板没有起录按钮")
        start.tap()
        XCTAssertTrue(any(app, "cardPauseButton").waitForExistence(timeout: 15), "起录后没有暂停按钮")
        Thread.sleep(forTimeInterval: 8.0)
        any(app, "cardStopButton").tap()
        XCTAssertTrue(start.waitForExistence(timeout: 30), "停止后没有回到可起录态。Tree:\n\(app.debugDescription)")

        // 4) 管理页取回最新一份（文件列表按时间倒序，第一行就是刚录的）
        any(app, "cardManageButton").tap()
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "cardFileRow.")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 25), "管理页没有文件行。Tree:\n\(app.debugDescription)")
        let fetch = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "cardFileIngestButton.")).firstMatch
        if fetch.waitForExistence(timeout: 10), fetch.isHittable {
            fetch.tap()
        } else {
            // 刚录的文件被自动取回/已在本机：继续核对上传结果。
        }

        // 5) 取回完成：行状态变成「已入库」（或该行已并入本机库而消失）。
        //    Mac 侧是否真的多了一条 A5 录音由验收人另查 receiver 日志与 meta.deviceName（列表投影不含该字段）。
        let ingested = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ OR label CONTAINS %@", "已入库", "已取回"
        )).firstMatch
        var reached = false
        let deadline = Date().addingTimeInterval(240)
        while Date() < deadline {
            if ingested.exists { reached = true; break }
            if !row.exists { reached = true; break }
            Thread.sleep(forTimeInterval: 5)
        }
        XCTAssertTrue(reached, "取回后 240s 内文件未显示「已入库/已取回」。Tree:\n\(app.debugDescription)")
    }
}
