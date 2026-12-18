import XCTest

/// 方案 51 模拟器验收（MockCardDevice，不写录音库/不上传）：
/// 录音根页「手机/录音卡」来源分段 → 卡面板计时/起停 → 取回状态 → 管理页 → 设置入口。
final class RBCardUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(atLoginEntry: Bool = true) -> XCUIApplication {
        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_CARD_MOCK"] = "1"
        app.launchEnvironment["RB_UITEST_BYPASS_FACEID"] = "1"
        app.launchEnvironment["RB_CARD_FETCH"] = "1"
        app.launch()
        let entry = app.buttons["recording.loginEntry"]
        if entry.waitForExistence(timeout: 12) {
            entry.tap()
            if !app.buttons["recording.toggle"].waitForExistence(timeout: 6) { entry.tap() }
        } else {
            let tab = app.buttons["录音"].firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: 10), "没有登录页录音入口，也没有录音 tab。Tree:\n\(app.debugDescription)")
            tab.tap()
        }
        return app
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    func testMockCardPanelRecordStopAndManage() throws {
        let app = launch()
        XCTAssertTrue(any(app, "sourceSwitcher").waitForExistence(timeout: 15), "录音根页没有来源分段")
        any(app, "sourceSwitcher.card").tap()

        // Mock 卡启动后自动连接；没有连接按钮时说明已在连接中。
        let start = any(app, "cardRecordButton")
        XCTAssertTrue(start.waitForExistence(timeout: 30), "录音卡面板没有起录按钮。Tree:\n\(app.debugDescription)")
        XCTAssertTrue(any(app, "cardTimerText").waitForExistence(timeout: 10), "录音卡面板没有计时")
        start.tap()
        XCTAssertTrue(any(app, "cardPauseButton").waitForExistence(timeout: 15), "起录后没有暂停按钮")
        Thread.sleep(forTimeInterval: 2.0)
        XCTAssertTrue(any(app, "cardStopButton").waitForExistence(timeout: 5), "录音中缺少停止按钮")
        any(app, "cardStopButton").tap()
        XCTAssertTrue(start.waitForExistence(timeout: 20), "停止后没有回到可起录态")

        any(app, "cardManageButton").tap()
        XCTAssertTrue(any(app, "cardMockNotice").waitForExistence(timeout: 10), "管理页没有模拟设备提示")
        XCTAssertTrue(any(app, "cardDisconnectButton").waitForExistence(timeout: 10), "管理页没有断开按钮")
        any(app, "cardSheetDone").tap()
        XCTAssertTrue(start.waitForExistence(timeout: 10), "关闭管理页后没有回到卡面板")
    }

    func testSettingsOffersCardSection() throws {
        let app = launch()
        any(app, "sourceSwitcher.card").tap()
        XCTAssertTrue(any(app, "cardRecordButton").waitForExistence(timeout: 30), "卡面板未就绪")
        // 从卡面板进入设置：先回手机分段，再点设置入口（录音根页快捷入口）。
        any(app, "sourceSwitcher.phone").tap()
        let settingsEntry = any(app, "rb.entry.settings")
        for _ in 0..<12 where !(settingsEntry.exists && settingsEntry.isHittable) { app.swipeUp() }
        XCTAssertTrue(settingsEntry.waitForExistence(timeout: 10), "录音根页没有设置入口")
        settingsEntry.tap()
        XCTAssertTrue(any(app, "rb.screen.07").waitForExistence(timeout: 20), "未进入设置页")
        let section = any(app, "card.settings.section")
        for _ in 0..<12 where !section.exists { app.swipeUp() }
        XCTAssertTrue(section.waitForExistence(timeout: 10), "设置页没有 A5 录音卡分组")
        XCTAssertTrue(any(app, "card.settings.manage").waitForExistence(timeout: 10), "卡分组没有管理入口")
    }
}
