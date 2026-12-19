import XCTest

/// P1-7 / Phase 1 UI 验收（冻结无障碍标识）：
/// 1. 未登录登录页的录音入口 → 录音根页（`rb.screen.01`）；
/// 2. 三顶层 tab 文案「收件箱/任务」「工作台」「录音」可见，点入各自根页看到
///    `rb.screen.03` / `rb.screen.06` / `rb.screen.01`；
/// 3. 录音根页入口（今天/全部录音/本机待处理/设置/首次连接/搜索/导出）可点达，
///    目标页出现对应 `rb.screen.*`。
///
/// 登录态说明（不写假通过）：
/// - 测试优先复用模拟器/真机上已保存的登录态（`RB_UITEST_BYPASS_FACEID=1` 仅 DEBUG 绕过 Face ID 弹窗）。
/// - 未保存登录态时，只有提供 `RB_LOGIN_USER` / `RB_LOGIN_PASSWORD`
///   （宿主用 `TEST_RUNNER_RB_LOGIN_USER` / `TEST_RUNNER_RB_LOGIN_PASSWORD` 传入）才执行登录；
///   两者都没有时，三顶层 tab / 录音入口用例 `XCTSkip` 并明确写「未验证」，
///   由 `work/flow/phase1/README.md` 与 `device_checklist.md` 记录为未验证项。
/// - 不重置已保存会话（除登录页入口用例按既有约定用 `RB_UITEST_RESET_KEYCHAIN=1` 清 Keychain）。
final class RBPhase1UITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - Frozen identifiers

    private enum Frozen {
        static let recordingEntry = "recording.loginEntry"
        static let recordingToggle = "recording.toggle"
        static let recordingScreen = "rb.screen.01"
        static let hubScreen = "rb.screen.03"
        static let workbenchScreen = "rb.screen.06"
        static let todayEntry = "rb.entry.today"
        static let todayScreen = "rb.screen.04"
        static let recordingsEntry = "rb.entry.recordings"
        static let recordingsScreen = "rb.screen.23"
        static let pendingEntry = "rb.entry.pending"
        static let pendingScreen = "rb.screen.12"
        static let settingsEntry = "rb.entry.settings"
        static let settingsScreen = "rb.screen.07"
        static let connectEntry = "rb.entry.connect"
        static let connectScreen = "rb.screen.11"
        static let searchEntry = "rb.entry.search"
        static let searchScreen = "rb.screen.16"
        static let exportEntry = "rb.entry.export"
        static let exportScreen = "rb.screen.22"
    }

    private struct RecordingEntry {
        let identifier: String
        let targetScreen: String
        let title: String
    }

    private let recordingEntries: [RecordingEntry] = [
        RecordingEntry(identifier: Frozen.todayEntry, targetScreen: Frozen.todayScreen, title: "今天"),
        RecordingEntry(identifier: Frozen.recordingsEntry, targetScreen: Frozen.recordingsScreen, title: "全部录音"),
        RecordingEntry(identifier: Frozen.pendingEntry, targetScreen: Frozen.pendingScreen, title: "本机待处理"),
        RecordingEntry(identifier: Frozen.settingsEntry, targetScreen: Frozen.settingsScreen, title: "设置"),
        RecordingEntry(identifier: Frozen.connectEntry, targetScreen: Frozen.connectScreen, title: "首次连接"),
        RecordingEntry(identifier: Frozen.searchEntry, targetScreen: Frozen.searchScreen, title: "搜索"),
        RecordingEntry(identifier: Frozen.exportEntry, targetScreen: Frozen.exportScreen, title: "导出")
    ]

    // MARK: - 1. 登录页录音入口 → 录音根页

    func testZOfflineLoginRecordingEntryUsesFrozenIdentifiers() throws {
        let app = XCUIApplication.conduit()
        // DEBUG 钩子：清本机 Keychain，确保从未登录登录页开始（不删 UserDefaults 里的自定义 tab 布局）。
        app.launchEnvironment["RB_UITEST_RESET_KEYCHAIN"] = "1"
        app.launch()

        let entry = app.buttons[Frozen.recordingEntry]
        XCTAssertTrue(
            entry.waitForExistence(timeout: 20),
            "未登录登录页未显示录音入口 `\(Frozen.recordingEntry)`。Tree:\n\(app.debugDescription)"
        )
        XCTAssertTrue(entry.isHittable, "录音入口不可点。Tree:\n\(app.debugDescription)")
        entry.tap()

        let toggle = app.buttons[Frozen.recordingToggle]
        XCTAssertTrue(
            toggle.waitForExistence(timeout: 12),
            "录音页未显示起停按钮 `\(Frozen.recordingToggle)`。Tree:\n\(app.debugDescription)"
        )
        XCTAssertTrue(
            anyElement(app, Frozen.recordingScreen).waitForExistence(timeout: 8),
            "录音根页缺少冻结标识 `\(Frozen.recordingScreen)`。Tree:\n\(app.debugDescription)"
        )
    }

    // MARK: - 1b. 离线录音根页入口（不依赖登录态）

    func testZOfflineRecordingRootEntriesOpenFrozenScreens() throws {
        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_UITEST_RESET_KEYCHAIN"] = "1"
        app.launch()

        let entry = app.buttons[Frozen.recordingEntry]
        XCTAssertTrue(entry.waitForExistence(timeout: 20), "未登录登录页未显示录音入口。Tree:\n\(app.debugDescription)")
        entry.tap()
        XCTAssertTrue(
            anyElement(app, Frozen.recordingScreen).waitForExistence(timeout: 12),
            "录音根页缺少 \(Frozen.recordingScreen)。Tree:\n\(app.debugDescription)"
        )

        for item in recordingEntries {
            scrollToTop(app)
            let element = anyElement(app, item.identifier)
            scrollTo(app, element)
            guard element.exists, element.isHittable else {
                XCTFail("录音根页缺少可点入口「\(item.title)」(\(item.identifier))。Tree:\n\(app.debugDescription)")
                continue
            }
            element.tap()
            let target = anyElement(app, item.targetScreen)
            XCTAssertTrue(
                target.waitForExistence(timeout: 15),
                "入口「\(item.title)」(\(item.identifier)) 未到达目标屏 \(item.targetScreen)。Tree:\n\(app.debugDescription)"
            )
            returnToRecordingRoot(app)
            XCTAssertTrue(
                anyElement(app, Frozen.todayEntry).waitForExistence(timeout: 8),
                "从「\(item.title)」返回录音根页失败。Tree:\n\(app.debugDescription)"
            )
        }
    }

    // MARK: - 2. 三顶层 tab

    func testThreeTopLevelTabsShowFrozenTitlesAndOpenRoots() throws {
        let app = try launchShellOrSkip()

        for title in ["收件箱/任务", "工作台", "录音"] {
            let tab = app.buttons[title].firstMatch
            XCTAssertTrue(
                tab.waitForExistence(timeout: 15),
                "顶层 tab「\(title)」不可见。Tree:\n\(app.debugDescription)"
            )
            XCTAssertTrue(tab.isHittable, "顶层 tab「\(title)」不可点。Tree:\n\(app.debugDescription)")
        }

        app.buttons["收件箱/任务"].firstMatch.tap()
        XCTAssertTrue(
            anyElement(app, Frozen.hubScreen).waitForExistence(timeout: 12),
            "「收件箱/任务」根页缺少冻结标识 `\(Frozen.hubScreen)`。Tree:\n\(app.debugDescription)"
        )

        app.buttons["工作台"].firstMatch.tap()
        XCTAssertTrue(
            anyElement(app, Frozen.workbenchScreen).waitForExistence(timeout: 12),
            "「工作台」根页缺少冻结标识 `\(Frozen.workbenchScreen)`。Tree:\n\(app.debugDescription)"
        )

        app.buttons["录音"].firstMatch.tap()
        XCTAssertTrue(
            anyElement(app, Frozen.recordingScreen).waitForExistence(timeout: 12),
            "「录音」根页缺少冻结标识 `\(Frozen.recordingScreen)`。Tree:\n\(app.debugDescription)"
        )
    }

    // MARK: - 2b. 工作台入口 → 目标屏（需要登录态）

    func testWorkbenchEntriesOpenFrozenScreens() throws {
        let app = try launchShellOrSkip()
        let workbenchTab = app.buttons["工作台"].firstMatch
        XCTAssertTrue(workbenchTab.waitForExistence(timeout: 15), "找不到「工作台」tab。Tree:\n\(app.debugDescription)")
        workbenchTab.tap()
        XCTAssertTrue(
            anyElement(app, Frozen.workbenchScreen).waitForExistence(timeout: 15),
            "工作台根页缺少 \(Frozen.workbenchScreen)。Tree:\n\(app.debugDescription)"
        )

        let entries: [(String, String, String)] = [
            ("rb.entry.projects", "rb.screen.24", "全部项目"),
            ("rb.entry.people", "rb.screen.18", "人"),
            ("rb.entry.meeting", "rb.screen.20", "会议"),
            ("rb.entry.dailyReview", "rb.screen.21", "昨日回顾"),
            ("rb.entry.research", "rb.screen.19", "查证"),
            ("rb.entry.reminders", "rb.screen.17", "提醒"),
            ("rb.entry.search", "rb.screen.16", "搜索"),
            ("rb.entry.export", "rb.screen.22", "导出"),
            ("rb.entry.settings", "rb.screen.07", "设置")
        ]
        for (entryID, targetID, title) in entries {
            for _ in 0..<6 { app.swipeDown() }
            let element = anyElement(app, entryID)
            scrollTo(app, element, maxSwipes: 14)
            guard element.exists, element.isHittable else {
                XCTFail("工作台缺少可点入口「\(title)」(\(entryID))。Tree:\n\(app.debugDescription)")
                continue
            }
            element.tap()
            XCTAssertTrue(
                anyElement(app, targetID).waitForExistence(timeout: 20),
                "工作台入口「\(title)」未到达 \(targetID)。Tree:\n\(app.debugDescription)"
            )
            returnToRoot(app, marker: Frozen.workbenchScreen) {
                app.buttons["工作台"].firstMatch.tap()
            }
        }
    }

    // MARK: - 2c. 收件箱/任务 Hub 分段 + 录音详情（需要登录态）

    func testHubSegmentsAndRecordingDetailOpen() throws {
        let app = try launchShellOrSkip()
        let hubTab = app.buttons["收件箱/任务"].firstMatch
        XCTAssertTrue(hubTab.waitForExistence(timeout: 15), "找不到「收件箱/任务」tab")
        hubTab.tap()
        XCTAssertTrue(anyElement(app, Frozen.hubScreen).waitForExistence(timeout: 15), "Hub 未显示 \(Frozen.hubScreen)")

        // 录音豆任务分段
        let taskSegment = anyElement(app, "hub.bean.segment.tasks")
        if taskSegment.waitForExistence(timeout: 5), taskSegment.isHittable {
            taskSegment.tap()
            XCTAssertTrue(anyElement(app, "rb.screen.05").waitForExistence(timeout: 15), "收件箱/任务 的录音豆任务分段未到达 rb.screen.05")
            let composerEntry = anyElement(app, "rb.entry.taskComposer")
            if composerEntry.waitForExistence(timeout: 5) {
                if !composerEntry.isHittable { app.swipeUp() }
                if composerEntry.isHittable {
                    composerEntry.tap()
                    XCTAssertTrue(anyElement(app, "rb.screen.05.composer").waitForExistence(timeout: 12), "任务新建页未出现")
                    let close = anyElement(app, "rb.screen.05.composer.close")
                    if close.waitForExistence(timeout: 3) { close.tap() } else { returnToRoot(app, marker: "rb.screen.05") { hubTab.tap(); anyElement(app, "hub.bean.segment.tasks").tap() } }
                }
            }
        } else {
            XCTFail("Hub 未显示录音豆任务分段入口 hub.bean.tasks")
        }

        // 回录音 tab → 全部录音 → 详情
        let recordingTab = app.buttons["录音"].firstMatch
        recordingTab.tap()
        let allEntry = anyElement(app, Frozen.recordingsEntry)
        scrollTo(app, allEntry)
        XCTAssertTrue(allEntry.waitForExistence(timeout: 8), "录音根页缺少全部录音入口")
        allEntry.tap()
        XCTAssertTrue(anyElement(app, Frozen.recordingsScreen).waitForExistence(timeout: 15), "全部录音未显示 \(Frozen.recordingsScreen)")
        let item = app.buttons["recording.library.item"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 25), "全部录音列表没有可点条目。Tree:\n\(app.debugDescription)")
        item.tap()
        XCTAssertTrue(anyElement(app, "rb.screen.02").waitForExistence(timeout: 20), "录音详情未显示 rb.screen.02")
        XCTAssertTrue(anyElement(app, "recording.detail.title").waitForExistence(timeout: 15), "录音详情缺少标题")
    }

    // MARK: - 2d. 详情增强（13/14/27）与项目表单/删除确认（25/26）

    func testDetailExtrasAndProjectSheetsOpen() throws {
        let app = try launchShellOrSkip()
        // 录音详情：13 问 / 14 分享 / 27 追问条组件
        app.buttons["录音"].firstMatch.tap()
        let allEntry = anyElement(app, Frozen.recordingsEntry)
        scrollTo(app, allEntry)
        XCTAssertTrue(allEntry.waitForExistence(timeout: 8))
        allEntry.tap()
        XCTAssertTrue(anyElement(app, Frozen.recordingsScreen).waitForExistence(timeout: 15))
        let item = app.buttons["recording.library.item"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 25))
        item.tap()
        XCTAssertTrue(anyElement(app, "rb.screen.02").waitForExistence(timeout: 20))

        let followUp = anyElement(app, "rb.screen.27")
        XCTAssertTrue(followUp.waitForExistence(timeout: 8), "录音详情未显示屏 27 组件 rb.screen.27。Tree:\n\(app.debugDescription)")
        let followUpAsk = anyElement(app, "followUpAskButton")
        XCTAssertTrue(followUpAsk.waitForExistence(timeout: 5), "屏 27 组件缺少 followUpAskButton")

        let chatEntry = anyElement(app, "recording.detail.ideaChat")
        for _ in 0..<10 where !chatEntry.exists { app.swipeUp() }
        XCTAssertTrue(chatEntry.waitForExistence(timeout: 5), "录音详情缺少问入口 recording.detail.ideaChat")
        chatEntry.tap()
        XCTAssertTrue(anyElement(app, "rb.screen.13").waitForExistence(timeout: 15), "未到达屏 13 RBIdeaChatView")
        returnToRoot(app, marker: "rb.screen.02") {}

        let shareEntry = anyElement(app, "recording.detail.share")
        for _ in 0..<8 where !shareEntry.exists { app.swipeUp() }
        XCTAssertTrue(shareEntry.waitForExistence(timeout: 5), "录音详情缺少分享入口 recording.detail.share")
        shareEntry.tap()
        XCTAssertTrue(anyElement(app, "rb.screen.14").waitForExistence(timeout: 15), "未到达屏 14 RBShareView")

        // 项目 24 -> 25 新建表单；项目 15 -> 编辑 25 / 删除确认 26
        app.buttons["工作台"].firstMatch.tap()
        XCTAssertTrue(anyElement(app, Frozen.workbenchScreen).waitForExistence(timeout: 15))
        let projectsEntry = anyElement(app, "rb.entry.projects")
        scrollTo(app, projectsEntry)
        XCTAssertTrue(projectsEntry.waitForExistence(timeout: 8))
        projectsEntry.tap()
        XCTAssertTrue(anyElement(app, "rb.screen.24").waitForExistence(timeout: 15))

        let newBtn = anyElement(app, "rb.entry.projectNew")
        XCTAssertTrue(newBtn.waitForExistence(timeout: 8), "全部项目缺少新建入口")
        newBtn.tap()
        XCTAssertTrue(anyElement(app, "rb.screen.25").waitForExistence(timeout: 15), "新建项目未显示 rb.screen.25")
        let closeEdit = anyElement(app, "rb.project25.close")
        if closeEdit.waitForExistence(timeout: 4) { closeEdit.tap() }
        XCTAssertTrue(anyElement(app, "rb.screen.24").waitForExistence(timeout: 8))

        let firstRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "rb.projects.row.")).firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 20), "全部项目列表为空，无法进入项目详情")
        firstRow.tap()
        XCTAssertTrue(anyElement(app, "rb.screen.15").waitForExistence(timeout: 20), "未进入项目详情 rb.screen.15")
        let editBtn = anyElement(app, "rb.project15.edit")
        scrollTo(app, editBtn, maxSwipes: 14)
        XCTAssertTrue(editBtn.waitForExistence(timeout: 8), "项目详情缺少编辑入口")
        editBtn.tap()
        XCTAssertTrue(anyElement(app, "rb.screen.25").waitForExistence(timeout: 15), "项目详情编辑未显示 rb.screen.25")
        let closeEdit2 = anyElement(app, "rb.project25.close")
        if closeEdit2.waitForExistence(timeout: 4) { closeEdit2.tap() }
        XCTAssertTrue(anyElement(app, "rb.screen.15").waitForExistence(timeout: 10))

        let deleteBtn = anyElement(app, "rb.project15.delete")
        for _ in 0..<8 where !deleteBtn.exists { app.swipeUp() }
        XCTAssertTrue(deleteBtn.waitForExistence(timeout: 8), "项目详情缺少删除入口")
        deleteBtn.tap()
        XCTAssertTrue(anyElement(app, "rb.screen.26").waitForExistence(timeout: 15), "删除确认未显示 rb.screen.26")
        let closeDelete = anyElement(app, "rb.project26.close")
        if closeDelete.waitForExistence(timeout: 4) { closeDelete.tap() }
    }

    // MARK: - 2f. 本机待处理已上传行 → 录音详情（方案 51：卡录音入库后跳转）

    func testZPendingUploadedRowOpensRecordingDetail() throws {
        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_UITEST_RESET_KEYCHAIN"] = "1"
        app.launch()

        let entry = app.buttons[Frozen.recordingEntry]
        XCTAssertTrue(entry.waitForExistence(timeout: 20), "未显示登录页录音入口")
        entry.tap()
        XCTAssertTrue(
            anyElement(app, Frozen.recordingScreen).waitForExistence(timeout: 12),
            "录音根页未显示 \(Frozen.recordingScreen)"
        )

        let pendingEntry = anyElement(app, Frozen.pendingEntry)
        scrollTo(app, pendingEntry)
        XCTAssertTrue(pendingEntry.exists && pendingEntry.isHittable, "录音根页缺少可点的本机待处理入口")
        pendingEntry.tap()
        XCTAssertTrue(
            anyElement(app, Frozen.pendingScreen).waitForExistence(timeout: 15),
            "未进入本机待处理 rb.screen.12"
        )

        let openButtons = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "rb.pending.open."
        ))
        let first = openButtons.firstMatch
        if !first.waitForExistence(timeout: 10) {
            throw XCTSkip("本机没有已上传本机副本，无法验证待处理行跳转")
        }
        // 优先点 A5 录音卡那行；若夹具里没有则点任意已上传行（同一套行组件）。
        let a5 = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "rb.pending.open.", "A5 录音卡"
        )).firstMatch
        let target = a5.exists ? a5 : first
        target.tap()
        XCTAssertTrue(
            anyElement(app, "rb.screen.02").waitForExistence(timeout: 20),
            "点本机待处理已上传行未进入录音详情 rb.screen.02。Tree:\n\(app.debugDescription)"
        )
    }

    // MARK: - 2g. 卡片文件行 → 录音详情（Mock 卡 + 本机索引夹具）

    func testZCardFileRowOpensRecordingDetailWhenIngested() throws {
        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_CARD_MOCK"] = "1"
        app.launchEnvironment["RB_CARD_FETCH"] = "0"
        app.launchEnvironment["RB_UITEST_BYPASS_FACEID"] = "1"
        app.launch()

        let entry = app.buttons[Frozen.recordingEntry]
        if entry.waitForExistence(timeout: 12) {
            entry.tap()
        } else {
            let tab = app.buttons["录音"].firstMatch
            if tab.waitForExistence(timeout: 8) { tab.tap() }
        }
        XCTAssertTrue(anyElement(app, Frozen.recordingScreen).waitForExistence(timeout: 15), "未进入录音根页")
        let cardSource = anyElement(app, "sourceSwitcher.card")
        XCTAssertTrue(cardSource.waitForExistence(timeout: 10), "没有来源分段")
        cardSource.tap()
        XCTAssertTrue(anyElement(app, "cardRecordButton").waitForExistence(timeout: 30), "Mock 卡面板未就绪")

        // Mock 卡种子文件 CARD_20261123_091500.opus 若预置了 ingested stub + 已上传本机记录，行应可点开详情。
        let open = anyElement(app, "cardFileOpen.mock-1h")
        if !open.waitForExistence(timeout: 5) {
            throw XCTSkip("Mock 卡种子文件没有预置 ingested stub / 已上传本机副本夹具，跳过卡片行跳转")
        }
        open.tap()
        XCTAssertTrue(
            anyElement(app, "rb.screen.02").waitForExistence(timeout: 20),
            "点卡片面板已入库行未进入录音详情 rb.screen.02。Tree:\n\(app.debugDescription)"
        )

        // 管理页（sheet 自带 NavigationStack）里的同一行也要能跳详情。
        app.terminate()
        app.launch()
        let entry2 = app.buttons[Frozen.recordingEntry]
        if entry2.waitForExistence(timeout: 12) {
            entry2.tap()
        } else {
            let tab = app.buttons["录音"].firstMatch
            if tab.waitForExistence(timeout: 8) { tab.tap() }
        }
        XCTAssertTrue(anyElement(app, Frozen.recordingScreen).waitForExistence(timeout: 15), "重开后未进入录音根页")
        let cardSource2 = anyElement(app, "sourceSwitcher.card")
        XCTAssertTrue(cardSource2.waitForExistence(timeout: 10), "重开后没有来源分段")
        cardSource2.tap()
        XCTAssertTrue(anyElement(app, "cardRecordButton").waitForExistence(timeout: 30), "重开后 Mock 卡面板未就绪")
        let manage = anyElement(app, "cardManageButton")
        XCTAssertTrue(manage.waitForExistence(timeout: 10), "重开后没有管理按钮")
        manage.tap()
        XCTAssertTrue(anyElement(app, "cardFetchButton").waitForExistence(timeout: 15), "管理页未打开")
        let sheetOpen = app.buttons.matching(identifier: "cardFileOpen.mock-1h")
            .allElementsBoundByIndex.first(where: { $0.isHittable })
        XCTAssertNotNil(sheetOpen, "管理页已入库行不可点。Tree:\n\(app.debugDescription)")
        sheetOpen?.tap()
        XCTAssertTrue(
            anyElement(app, "rb.screen.02").waitForExistence(timeout: 20),
            "点管理页已入库行未进入录音详情 rb.screen.02。Tree:\n\(app.debugDescription)"
        )
    }

    private func returnToRoot(_ app: XCUIApplication, marker: String, reopen: () -> Void) {
        if anyElement(app, marker).exists, anyElement(app, marker).isHittable { return }
        let labels = ["Back", "BackButton", "返回", "Done", "完成", "关闭"]
        for label in labels {
            let button = app.navigationBars.buttons[label].firstMatch
            if button.exists, button.isHittable { button.tap(); break }
        }
        if anyElement(app, marker).waitForExistence(timeout: 2) { return }
        let firstNavButton = app.navigationBars.buttons.element(boundBy: 0)
        if firstNavButton.exists, firstNavButton.isHittable { firstNavButton.tap() }
        if anyElement(app, marker).waitForExistence(timeout: 2) { return }
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
        if !anyElement(app, marker).waitForExistence(timeout: 3) { reopen() }
    }

    // MARK: - 2e. 屏 09 录音中基础态（离线本地录音，不产生服务端数据）

    func testZRecordingStatePauseCollapseAndStopOffline() throws {
        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_UITEST_RESET_KEYCHAIN"] = "1"
        app.launch()

        let entry = app.buttons[Frozen.recordingEntry]
        XCTAssertTrue(entry.waitForExistence(timeout: 20), "未显示登录页录音入口")
        entry.tap()
        let toggle = app.buttons[Frozen.recordingToggle]
        XCTAssertTrue(toggle.waitForExistence(timeout: 12), "录音根页未显示起录按钮")
        toggle.tap()

        // 首次录音的系统麦克风权限弹窗（模拟器同样会出现）
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["允许", "Allow", "使用 App 时允许", "Allow While Using App", "好", "OK"] {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: 1.5) { button.tap(); break }
        }

        let pause = anyElement(app, "recording.pause")
        if !pause.waitForExistence(timeout: 6) {
            for label in ["允许", "Allow", "使用 App 时允许", "Allow While Using App", "好", "OK"] {
                let button = springboard.buttons[label]
                if button.exists { button.tap(); break }
            }
        }
        XCTAssertTrue(pause.waitForExistence(timeout: 8), "屏 09 起录后缺少暂停按钮 recording.pause。Tree:\n\(app.debugDescription)")
        pause.tap()
        let resume = anyElement(app, "recording.pause")
        XCTAssertTrue(resume.waitForExistence(timeout: 5))

        let collapse = anyElement(app, "recording.collapse")
        XCTAssertTrue(collapse.waitForExistence(timeout: 5), "屏 09 缺少折叠按钮 recording.collapse")
        collapse.tap()
        let expand = anyElement(app, "recording.expand")
        XCTAssertTrue(expand.waitForExistence(timeout: 8), "折叠后缺少展开按钮 recording.expand")
        if !expand.isHittable { app.swipeUp() }
        expand.tap()
        XCTAssertTrue(anyElement(app, "recording.stop").waitForExistence(timeout: 6), "展开后缺少停止按钮 recording.stop")

        let stop = anyElement(app, "recording.stop")
        if !stop.isHittable { app.swipeUp() }
        stop.tap()
        XCTAssertTrue(anyElement(app, "recording.toggle").waitForExistence(timeout: 12), "停止后未回到可再次起录态")
    }

    // MARK: - 3. 录音根页入口 → 目标屏

    func testRecordingRootEntriesOpenFrozenScreens() throws {
        let app = try launchShellOrSkip()

        let recordingTab = app.buttons["录音"].firstMatch
        XCTAssertTrue(recordingTab.waitForExistence(timeout: 15), "找不到「录音」tab。Tree:\n\(app.debugDescription)")
        recordingTab.tap()
        XCTAssertTrue(
            anyElement(app, Frozen.recordingScreen).waitForExistence(timeout: 12),
            "录音根页缺少冻结标识 `\(Frozen.recordingScreen)`。Tree:\n\(app.debugDescription)"
        )

        for entry in recordingEntries {
            scrollToTop(app)
            let element = anyElement(app, entry.identifier)
            scrollTo(app, element)

            guard element.exists, element.isHittable else {
                XCTFail("录音根页缺少可点入口「\(entry.title)」(`\(entry.identifier)`)。Tree:\n\(app.debugDescription)")
                continue
            }
            element.tap()

            let target = anyElement(app, entry.targetScreen)
            XCTAssertTrue(
                target.waitForExistence(timeout: 15),
                "入口「\(entry.title)」(`\(entry.identifier)`) 未到达目标屏 `\(entry.targetScreen)`。Tree:\n\(app.debugDescription)"
            )

            returnToRecordingRoot(app)
            XCTAssertTrue(
                anyElement(app, Frozen.todayEntry).waitForExistence(timeout: 8),
                "从「\(entry.title)」返回录音根页失败。Tree:\n\(app.debugDescription)"
            )
        }
    }

    // MARK: - Launch / login helpers

    private func credentials() -> (user: String, password: String) {
        let env = ProcessInfo.processInfo.environment
        let user = env["RB_LOGIN_USER"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let password = env["RB_LOGIN_PASSWORD"] ?? ""
        return (user, password)
    }

    /// 进入已登录的 V2 shell。未登录且无凭据时抛 `XCTSkip`（明确未验证，不假通过）。
    private func launchShellOrSkip() throws -> XCUIApplication {
        let app = XCUIApplication.conduit()
        app.launchEnvironment["RB_UITEST_BYPASS_FACEID"] = "1"
        app.launch()

        // 已保存会话冷启动先出现「欢迎回来/选择仪表板」；点第一行即恢复。
        let dashboardRow = app.buttons["login.dashboard.row"].firstMatch
        if dashboardRow.waitForExistence(timeout: 6) {
            dashboardRow.tap()
        }

        let serverField = app.textFields["login.server-url"]
        let loginEntry = app.buttons[Frozen.recordingEntry]
        let onLoginPage = serverField.waitForExistence(timeout: 4) || loginEntry.waitForExistence(timeout: 1)
        if onLoginPage {
            let (user, password) = credentials()
            guard !user.isEmpty, !password.isEmpty else {
                throw XCTSkip(
                    "未验证：模拟器/真机未登录，无法验证三顶层 tab 与录音根页入口。" +
                    "需要已保存登录态，或通过 TEST_RUNNER_RB_LOGIN_USER / TEST_RUNNER_RB_LOGIN_PASSWORD 提供登录凭据。"
                )
            }
            performLogin(app, user: user, password: password)
        }

        // 登录/恢复后可能仍停在会话恢复选择或 Face ID 提示。
        let anyTab = app.buttons["收件箱/任务"].firstMatch
        let recordingTab = app.buttons["录音"].firstMatch
        if !recordingTab.waitForExistence(timeout: 10), !anyTab.waitForExistence(timeout: 1) {
            if app.buttons["login.dashboard.row"].waitForExistence(timeout: 3) {
                app.buttons["login.dashboard.row"].firstMatch.tap()
            }
            if !recordingTab.waitForExistence(timeout: 30), !anyTab.waitForExistence(timeout: 1) {
                if onLoginPage {
                    XCTFail("提供凭据后仍未能进入主界面（登录失败/地址不可达/会话恢复失败）。Tree:\n\(app.debugDescription)")
                } else {
                    XCTFail("未能进入 Conduit 主 shell。Tree:\n\(app.debugDescription)")
                }
                return app
            }
        }
        return app
    }

    /// 与 `RBRecordingBasicLoginUITests` 相同的登录路径（地址 → 用户名密码 → 登录）。
    private func performLogin(_ app: XCUIApplication, user: String, password: String) {
        let address = app.textFields["login.server-url"]
        if address.waitForExistence(timeout: 5) {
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
            if connect.waitForExistence(timeout: 5) {
                if !connect.isHittable { app.swipeUp() }
                connect.tap()
            }
        }

        let username = app.textFields["login.username"]
        guard username.waitForExistence(timeout: 30) else {
            if app.buttons[Frozen.recordingEntry].exists {
                // 地址已保存或不需要地址时，登录页可能已直接显示用户名/密码。
                return
            }
            XCTFail("未进入用户名密码登录页。Tree:\n\(app.debugDescription)")
            return
        }
        username.tap()
        username.typeText(user)

        let passwordField = app.secureTextFields["login.password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 8), "未显示密码框。Tree:\n\(app.debugDescription)")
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
        XCTAssertTrue(signIn.waitForExistence(timeout: 5), "未显示登录按钮。Tree:\n\(app.debugDescription)")
        for _ in 0..<4 where !signIn.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(signIn.isHittable, "登录按钮不可点。Tree:\n\(app.debugDescription)")
        signIn.tap()
    }

    // MARK: - Element / scrolling helpers

    private func anyElement(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func scrollToTop(_ app: XCUIApplication) {
        for _ in 0..<4 {
            app.swipeDown()
        }
    }

    private func scrollTo(_ app: XCUIApplication, _ element: XCUIElement, maxSwipes: Int = 10) {
        if element.exists, element.isHittable { return }
        for _ in 0..<maxSwipes {
            if element.exists, element.isHittable { return }
            app.swipeUp()
        }
    }

    private func returnToRecordingRoot(_ app: XCUIApplication) {
        let rootEntry = anyElement(app, Frozen.todayEntry)
        if rootEntry.exists, rootEntry.isHittable { return }

        let labels = ["Back", "BackButton", "返回", "Done", "完成", "关闭"]
        for label in labels {
            let button = app.navigationBars.buttons[label].firstMatch
            if button.exists, button.isHittable {
                button.tap()
                break
            }
        }
        if rootEntry.waitForExistence(timeout: 3), rootEntry.isHittable { return }

        let firstNavButton = app.navigationBars.buttons.element(boundBy: 0)
        if firstNavButton.exists, firstNavButton.isHittable {
            firstNavButton.tap()
        }
        if rootEntry.waitForExistence(timeout: 3), rootEntry.isHittable { return }

        // 导航栏返回不可用时，用左边缘右滑手势返回。
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
        _ = rootEntry.waitForExistence(timeout: 3)
    }
}
