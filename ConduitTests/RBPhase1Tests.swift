//
//  RBPhase1Tests.swift
//  ConduitTests
//
//  P1-7 / Phase 1 冻结契约单测（只依赖 P1-0 已存在类型，避免与并行包耦合）：
//  - V2TabLayout / V2TabLayoutStore：三顶层 tab、mostShown=5、旧布局迁移写回、幂等、
//    旧 inbox/tasks 隐藏但路由保留、收件箱/任务不隐藏；
//  - RBLibraryRecording 扩展字段解码与旧字段缺失降级；
//  - RBAPIError 状态码/服务端错误码/needsRelogin/错误文案；
//  - RBDate 解析与格式化；
//  - RBRecordingLibraryAPI.update 的本地参数校验（不发网络；完整请求体语义见文件末说明）。
//

import XCTest
@testable import Conduit

@MainActor
final class RBPhase1Tests: XCTestCase {

    // MARK: - Helpers

    private func decodeRecording(_ json: String) throws -> RBLibraryRecording {
        try JSONDecoder().decode(RBLibraryRecording.self, from: Data(json.utf8))
    }

    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "RBPhase1Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    // MARK: - V2TabLayout: 默认布局

    func testDefaultLayoutShowsThreeRecordingTabsPlusChatsAndSettings() {
        let layout = V2TabLayout(stored: nil)

        XCTAssertEqual(layout.shown, [.inboxTasks, .workbench, .recording, .chats, .settings])
        XCTAssertEqual(layout.first, .inboxTasks)
        XCTAssertEqual(layout.shown.count, V2TabLayout.mostShown)
        XCTAssertEqual(V2TabLayout.mostShown, 5)
        XCTAssertTrue(layout.isStandard)
        XCTAssertTrue(V2TabLayout.pinned.isEmpty, "Phase 1 起三个入口是正式存储 tab，不再旁挂 pinned")
        XCTAssertEqual(V2TabLayout.standardOrder,
                       [.inboxTasks, .workbench, .recording, .bots, .chats, .tasks, .settings])
        XCTAssertEqual(V2TabLayout.optional, [.pulse, .artifacts, .inbox, .pages])
        XCTAssertEqual(V2TabLayout.alwaysShown, [.inboxTasks, .chats, .settings])

        // 默认隐藏：旧 bots/tasks、可选 pulse/artifacts/inbox/pages。
        XCTAssertTrue(layout.isHidden(.bots))
        XCTAssertTrue(layout.isHidden(.tasks))
        XCTAssertTrue(layout.isHidden(.inbox))
        XCTAssertTrue(layout.isHidden(.pulse))
        XCTAssertTrue(layout.isHidden(.artifacts))
        XCTAssertTrue(layout.isHidden(.pages))
        XCTAssertFalse(layout.isHidden(.inboxTasks))
        XCTAssertFalse(layout.isHidden(.workbench))
        XCTAssertFalse(layout.isHidden(.recording))
        XCTAssertFalse(layout.isHidden(.chats))
        XCTAssertFalse(layout.isHidden(.settings))
    }

    func testFrozenTabRawValuesAndTitles() {
        XCTAssertEqual(V2Tab.inboxTasks.rawValue, "inboxTasks")
        XCTAssertEqual(V2Tab.workbench.rawValue, "workbench")
        XCTAssertEqual(V2Tab.recording.rawValue, "recording")
        XCTAssertEqual(V2Tab.inbox.rawValue, "inbox")
        XCTAssertEqual(V2Tab.tasks.rawValue, "tasks")
        XCTAssertEqual(V2Tab.chats.rawValue, "chats")
        XCTAssertEqual(V2Tab.settings.rawValue, "settings")

        XCTAssertEqual(V2Tab.inboxTasks.title, "收件箱/任务")
        XCTAssertEqual(V2Tab.workbench.title, "工作台")
        XCTAssertEqual(V2Tab.recording.title, "录音")
        XCTAssertEqual(V2Tab.inboxTasks.symbol, "tray.full")
        XCTAssertEqual(V2Tab.workbench.symbol, "square.grid.2x2")
        XCTAssertEqual(V2Tab.recording.symbol, "mic.fill")

        // `V2TabLayout.key` 是既有存储键，迁移不得改名。
        XCTAssertEqual(V2TabLayout.key, "conduit.v2.tabs")
    }

    func testUnknownTokensSurviveMigrationOnce() {
        let layout = V2TabLayout(stored: ["chats", "futureTab", "settings"])
        XCTAssertEqual(layout.unknown.map(\.token), ["futureTab"])
        XCTAssertEqual(layout.stored.filter { $0 == "futureTab" }.count, 1)

        let again = V2TabLayout(stored: layout.stored)
        XCTAssertEqual(again.stored, layout.stored)
        XCTAssertEqual(again.unknown.map(\.token), ["futureTab"])
    }

    // MARK: - V2TabLayout: 旧布局迁移

    func testLegacyStoredLayoutMigratesNewTabsToFrontAndHidesOldInboxTasks() {
        let legacy = ["chats", "bots", "tasks", "settings"]
        let layout = V2TabLayout(stored: legacy)

        // 三个新 tab 插到最前，顺序冻结。
        XCTAssertEqual(Array(layout.shown.prefix(3)), [.inboxTasks, .workbench, .recording])
        XCTAssertEqual(layout.first, .inboxTasks)
        XCTAssertFalse(layout.isHidden(.inboxTasks))
        XCTAssertFalse(layout.isHidden(.workbench))
        XCTAssertFalse(layout.isHidden(.recording))

        // 旧 inbox/tasks 默认隐藏，但仍在 order 里（路由/深链保留）。
        XCTAssertTrue(layout.isHidden(.inbox))
        XCTAssertTrue(layout.isHidden(.tasks))
        XCTAssertTrue(layout.order.contains(.inbox))
        XCTAssertTrue(layout.order.contains(.tasks))

        // mostShown=5：保留前三个新 tab + chats + settings，bots 被挤掉。
        XCTAssertEqual(layout.shown, [.inboxTasks, .workbench, .recording, .chats, .settings])
        XCTAssertTrue(layout.isHidden(.bots))
        XCTAssertLessThanOrEqual(layout.shown.count, V2TabLayout.mostShown)

        // 迁移后 stored 写回新顺序（不含旧值），且含三个新 tab。
        XCTAssertNotEqual(layout.stored, legacy)
        XCTAssertTrue(layout.stored.contains("inboxTasks"))
        XCTAssertTrue(layout.stored.contains("-inbox"))
        XCTAssertTrue(layout.stored.contains("-tasks"))
        XCTAssertTrue(layout.stored.filter { $0 == "workbench" }.count == 1)
        XCTAssertTrue(layout.stored.filter { $0 == "recording" }.count == 1)
    }

    func testLegacyMigrationKeepsOldInboxAndTasksHiddenEvenIfPreviouslyShown() {
        // 旧用户显式把 inbox/tasks 设为可见：迁移后仍隐藏（默认顶层不收它们）。
        let legacy = ["-pulse", "inbox", "tasks", "bots", "chats", "settings"]
        let layout = V2TabLayout(stored: legacy)

        XCTAssertEqual(Array(layout.shown.prefix(3)), [.inboxTasks, .workbench, .recording])
        XCTAssertTrue(layout.isHidden(.inbox))
        XCTAssertTrue(layout.isHidden(.tasks))
        XCTAssertTrue(layout.order.contains(.inbox))
        XCTAssertTrue(layout.order.contains(.tasks))
        XCTAssertLessThanOrEqual(layout.shown.count, V2TabLayout.mostShown)
    }

    func testLegacyMigrationIsIdempotent() {
        let legacy = ["chats", "bots", "tasks", "settings"]
        let once = V2TabLayout(stored: legacy)
        let twice = V2TabLayout(stored: once.stored)
        let thrice = V2TabLayout(stored: twice.stored)

        XCTAssertEqual(once.stored, twice.stored)
        XCTAssertEqual(once.shown, twice.shown)
        XCTAssertEqual(once.order, twice.order)
        XCTAssertEqual(once.hidden, twice.hidden)
        XCTAssertEqual(once.stored, thrice.stored)
        XCTAssertEqual(once.shown, thrice.shown)
    }

    func testExplicitlyHiddenInboxTasksIsRestoredAndNeverHidden() {
        // 存量里若含 inboxTasks 但被显式隐藏，迁移保护必须恢复显示且仍不超过 mostShown。
        let layout = V2TabLayout(stored: ["-inboxTasks", "workbench", "recording", "chats", "settings"])

        XCTAssertFalse(layout.isHidden(.inboxTasks))
        XCTAssertEqual(layout.first, .inboxTasks)
        XCTAssertEqual(layout.shown, [.inboxTasks, .workbench, .recording, .chats, .settings])
        XCTAssertLessThanOrEqual(layout.shown.count, V2TabLayout.mostShown)
    }

    func testMostShownCapsFromTheEndWhenAllTabsAreShown() {
        let all = V2TabLayout.allTabs.map(\.rawValue)
        let layout = V2TabLayout(stored: all)

        XCTAssertEqual(layout.shown, V2TabLayout.standardShown)
        XCTAssertEqual(layout.shown.count, V2TabLayout.mostShown)
        XCTAssertEqual(layout.first, .inboxTasks)
        // alwaysShown 永不被挤掉。
        XCTAssertFalse(layout.isHidden(.chats))
        XCTAssertFalse(layout.isHidden(.settings))
        XCTAssertTrue(layout.isHidden(.pages))
    }

    func testOldInboxAndTasksRoutesRemainReachableWhenHidden() {
        let layout = V2TabLayout(stored: nil)

        XCTAssertTrue(layout.isHidden(.inbox))
        XCTAssertTrue(layout.isHidden(.tasks))
        XCTAssertEqual(V2Tab(rawValue: "inbox"), .inbox)
        XCTAssertEqual(V2Tab(rawValue: "tasks"), .tasks)
        // 深链/历史路由选中被隐藏的 tab 时，bar(selected:) 仍把它临时放进 bar。
        XCTAssertTrue(layout.bar(selected: .inbox).contains(.inbox))
        XCTAssertTrue(layout.bar(selected: .tasks).contains(.tasks))
        // 默认 bar 不显示旧的 inbox/tasks。
        XCTAssertFalse(layout.bar(selected: .chats).contains(.inbox))
        XCTAssertFalse(layout.bar(selected: .chats).contains(.tasks))
        // 三个新 tab 仍是正式 tab。
        XCTAssertTrue(layout.order.contains(.inboxTasks))
        XCTAssertTrue(layout.order.contains(.workbench))
        XCTAssertTrue(layout.order.contains(.recording))
    }

    func testCanHideAndCanShowRespectAlwaysShownAndMostShown() {
        var layout = V2TabLayout(stored: nil)
        XCTAssertFalse(layout.canHide(.chats))
        XCTAssertFalse(layout.canHide(.settings))
        XCTAssertFalse(layout.canHide(.inboxTasks))

        // 默认已满 5 个：隐藏的 bots 不能直接打开（没有空位）。
        XCTAssertTrue(layout.isHidden(.bots))
        XCTAssertFalse(layout.canShow(.bots))
        XCTAssertFalse(layout.canSwitch(.bots, without: []))

        // 隐藏 recording 后腾出槽位，bots 才能打开。
        layout.setHidden(.recording, true)
        XCTAssertTrue(layout.isHidden(.recording))
        XCTAssertTrue(layout.canShow(.bots))
        XCTAssertTrue(layout.canSwitch(.bots, without: []))
        layout.setHidden(.bots, false)
        XCTAssertFalse(layout.isHidden(.bots))
        XCTAssertEqual(layout.shown.count, V2TabLayout.mostShown)

        // 恢复标准布局。
        layout.reset()
        XCTAssertEqual(layout.shown, V2TabLayout.standardShown)
        XCTAssertTrue(layout.isHidden(.inbox))
        XCTAssertTrue(layout.isHidden(.tasks))
    }

    // MARK: - V2TabLayoutStore: 迁移写回

    func testStoreWritesMigrationBackOnFirstReadAndIsIdempotent() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let legacy = ["chats", "bots", "tasks", "settings"]
        defaults.set(legacy, forKey: V2TabLayout.key)

        let store = V2TabLayoutStore(defaults: defaults)
        let written = defaults.stringArray(forKey: V2TabLayout.key)

        XCTAssertNotNil(written, "首次读取发生迁移时应写回 defaults")
        XCTAssertEqual(written, store.layout.stored)
        XCTAssertNotEqual(written, legacy)
        XCTAssertEqual(written?.first, "inboxTasks")
        XCTAssertTrue(written?.contains("-inbox") ?? false)
        XCTAssertTrue(written?.contains("-tasks") ?? false)
        XCTAssertEqual(store.layout.shown, [.inboxTasks, .workbench, .recording, .chats, .settings])

        // 再次创建 store（同 defaults）不改变存储值，布局相同（幂等）。
        let store2 = V2TabLayoutStore(defaults: defaults)
        XCTAssertEqual(defaults.stringArray(forKey: V2TabLayout.key), written)
        XCTAssertEqual(store2.layout, store.layout)
        XCTAssertEqual(store2.layout.stored, written)
    }

    func testStoreDoesNotWriteDefaultsWhenNothingWasStored() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertNil(defaults.stringArray(forKey: V2TabLayout.key))
        let store = V2TabLayoutStore(defaults: defaults)
        XCTAssertEqual(store.layout.shown, V2TabLayout.standardShown)
        XCTAssertNil(defaults.stringArray(forKey: V2TabLayout.key),
                     "无存值时不应写 defaults（保持未设置语义）")
    }

    func testStoreDoesNotRewriteAlreadyMigratedLayout() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let migrated = V2TabLayout(stored: ["chats", "bots", "tasks", "settings"]).stored
        defaults.set(migrated, forKey: V2TabLayout.key)
        let store = V2TabLayoutStore(defaults: defaults)
        XCTAssertEqual(store.layout.stored, migrated)
        XCTAssertEqual(defaults.stringArray(forKey: V2TabLayout.key), migrated)
    }

    // MARK: - RBLibraryRecording 解码与降级

    func testRecordingDecodesAllExtensionFields() throws {
        let json = """
        {
          "ok": true,
          "items": [
            {
              "id": "rec-0001",
              "localId": "11111111-2222-3333-4444-555555555555",
              "fileName": "rec-0001.m4a",
              "recordedAt": "2026-12-17T10:20:30+08:00",
              "durationMs": 90500,
              "durationSeconds": 90.5,
              "status": "summarized",
              "lastError": null,
              "summaryError": null,
              "title": "  项目复盘  ",
              "summary": "一句话概括",
              "category": "工作点子",
              "tags": ["复盘", "项目"],
              "hasNote": true,
              "archivedAt": null,
              "deletedAt": null,
              "chars": 1234,
              "summaryFile": "rec-0001.md",
              "failureReason": null,
              "failureDetail": null,
              "repairable": false,
              "hasSegments": true,
              "hasSummary": true,
              "template": "meeting",
              "templateName": "会议",
              "speakerCount": 3,
              "provisional": false,
              "privacy": "normal",
              "statusView": {
                "stage": "done",
                "label": "已整理",
                "detail": "完成",
                "technical": null,
                "degraded": false,
                "suppressedReason": null,
                "suppressedLabel": null,
                "queued": false,
                "queuePosition": null,
                "retryable": false,
                "repairable": false,
                "archived": false
              },
              "publishView": {
                "status": "published",
                "label": "已发布",
                "detail": "飞书",
                "hint": null,
                "at": "2026-12-17T10:25:00+08:00",
                "nextRetryAt": null,
                "privacy": "normal",
                "scope": "all"
              }
            }
          ]
        }
        """

        let response = try JSONDecoder().decode(RBRecordingListResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.ok, true)
        XCTAssertEqual(response.items?.count, 1)
        let item = try XCTUnwrap(response.items?.first)
        XCTAssertEqual(item.id, "rec-0001")
        XCTAssertEqual(item.localId, "11111111-2222-3333-4444-555555555555")
        XCTAssertEqual(item.fileName, "rec-0001.m4a")
        XCTAssertEqual(item.recordedAt, "2026-12-17T10:20:30+08:00")
        XCTAssertEqual(item.durationMs, 90500)
        XCTAssertEqual(item.durationSeconds ?? 0, 90.5, accuracy: 0.001)
        XCTAssertEqual(item.status, "summarized")
        XCTAssertEqual(item.title, "  项目复盘  ")
        XCTAssertEqual(item.displayTitle, "项目复盘")
        XCTAssertEqual(item.summary, "一句话概括")
        XCTAssertEqual(item.category, "工作点子")
        XCTAssertEqual(item.tags, ["复盘", "项目"])
        XCTAssertEqual(item.hasNote, true)
        XCTAssertEqual(item.chars, 1234)
        XCTAssertEqual(item.summaryFile, "rec-0001.md")
        XCTAssertEqual(item.repairable, false)
        XCTAssertEqual(item.hasSegments, true)
        XCTAssertEqual(item.hasSummary, true)
        XCTAssertEqual(item.template, "meeting")
        XCTAssertEqual(item.templateName, "会议")
        XCTAssertEqual(item.speakerCount, 3)
        XCTAssertEqual(item.provisional, false)
        XCTAssertEqual(item.privacy, "normal")
        XCTAssertEqual(item.statusView?.stage, "done")
        XCTAssertEqual(item.statusView?.label, "已整理")
        XCTAssertEqual(item.statusView?.queued, false)
        XCTAssertEqual(item.publishView?.status, "published")
        XCTAssertEqual(item.publishView?.label, "已发布")
        XCTAssertEqual(item.publishView?.privacy, "normal")
        XCTAssertEqual(item.publishView?.scope, "all")
        XCTAssertEqual(item.statusStage, "done")
        XCTAssertTrue(item.isSummarized)
        XCTAssertFalse(item.isArchived)
        XCTAssertFalse(item.isDeleted)
        XCTAssertFalse(item.isProcessing)
        XCTAssertNil(item.errorText)
        XCTAssertEqual(item.durationText, "01:30")
        XCTAssertNotNil(item.date)
    }

    func testRecordingDecodesWithMinimalOldFieldsAndFallsBack() throws {
        let item = try decodeRecording(#"{"id":"legacy-1"}"#)

        XCTAssertEqual(item.id, "legacy-1")
        XCTAssertNil(item.localId)
        XCTAssertNil(item.title)
        XCTAssertNil(item.tags)
        XCTAssertNil(item.status)
        XCTAssertNil(item.statusView)
        XCTAssertNil(item.publishView)
        XCTAssertEqual(item.displayTitle, RBRecordingText.untitled)
        XCTAssertEqual(item.displayTitle, "未命名录音")
        XCTAssertEqual(item.statusName, RBRecordingText.unknownStatus)
        XCTAssertEqual(item.statusName, "未知状态")
        XCTAssertEqual(item.durationText, "00:00")
        XCTAssertEqual(item.date.timeIntervalSince1970, 0)
        XCTAssertFalse(item.isArchived)
        XCTAssertFalse(item.isDeleted)
        XCTAssertFalse(item.isProcessing)
        XCTAssertFalse(item.isSummarized)
        XCTAssertNil(item.errorText)
        XCTAssertEqual(item.statusStage, "")
        XCTAssertEqual(item.privacy ?? "", "")
    }

    func testRecordingTitleFallsBackWhenBlankOrWhitespace() throws {
        let blank = try decodeRecording(#"{"id":"a","title":""}"#)
        let spaces = try decodeRecording(#"{"id":"b","title":" \n\t "}"#)
        let titled = try decodeRecording(#"{"id":"c","title":"  真实标题  "}"#)

        XCTAssertEqual(blank.displayTitle, "未命名录音")
        XCTAssertEqual(spaces.displayTitle, "未命名录音")
        XCTAssertEqual(titled.displayTitle, "真实标题")
    }

    func testRecordingWithoutIdFailsDecoding() {
        XCTAssertThrowsError(try decodeRecording(#"{"title":"没有 id"}"#)) { error in
            guard case DecodingError.keyNotFound = error else {
                return XCTFail("缺少 id 应抛 DecodingError.keyNotFound，实际：\(error)")
            }
        }
        XCTAssertThrowsError(try decodeRecording(#"{"id":""}"#))
    }

    func testRecordingDurationFallsBackToDurationSeconds() throws {
        let secondsOnly = try decodeRecording(#"{"id":"d","durationSeconds":125.9}"#)
        let millisOnly = try decodeRecording(#"{"id":"e","durationMs":61000}"#)
        let both = try decodeRecording(#"{"id":"f","durationMs":61000,"durationSeconds":125.9}"#)

        XCTAssertEqual(secondsOnly.durationText, "02:05")
        XCTAssertEqual(millisOnly.durationText, "01:01")
        XCTAssertEqual(both.durationText, "01:01", "durationMs 优先")
    }

    func testRecordingErrorTextPriority() throws {
        let all = try decodeRecording(#"{"id":"e1","lastError":"last","summaryError":"summary","failureDetail":"detail"}"#)
        let summary = try decodeRecording(#"{"id":"e2","lastError":"last","summaryError":"summary"}"#)
        let last = try decodeRecording(#"{"id":"e3","lastError":"last"}"#)
        let blank = try decodeRecording(#"{"id":"e4","failureDetail":"   ","summaryError":""}"#)

        XCTAssertEqual(all.errorText, "detail")
        XCTAssertEqual(summary.errorText, "summary")
        XCTAssertEqual(last.errorText, "last")
        XCTAssertNil(blank.errorText)
    }

    func testRecordingProcessingAndSummarizedSemantics() throws {
        for status in ["uploaded", "transcribing", "transcribed", "summarizing"] {
            let item = try decodeRecording("{\"id\":\"p-\(status)\",\"status\":\"\(status)\"}")
            XCTAssertTrue(item.isProcessing, "\(status) 应视为处理中")
            XCTAssertFalse(item.isSummarized)
        }
        let summarizedWithoutNote = try decodeRecording(#"{"id":"p1","status":"summarized","hasNote":false}"#)
        let summarizedWithNote = try decodeRecording(#"{"id":"p2","status":"summarized","hasNote":true}"#)
        let done = try decodeRecording(#"{"id":"p3","status":"summarized"}"#)

        XCTAssertFalse(summarizedWithoutNote.isProcessing)
        XCTAssertFalse(summarizedWithoutNote.isSummarized)
        XCTAssertTrue(summarizedWithNote.isSummarized)
        XCTAssertFalse(done.isSummarized, "hasNote 缺失时不当成已整理")
    }

    func testRecordingArchivedAndDeletedFlags() throws {
        let archived = try decodeRecording(#"{"id":"a1","archivedAt":"2026-12-17T10:00:00+08:00"}"#)
        let deleted = try decodeRecording(#"{"id":"a2","deletedAt":"2026-12-17T10:00:00+08:00"}"#)
        let empty = try decodeRecording(#"{"id":"a3","archivedAt":"","deletedAt":""}"#)

        XCTAssertTrue(archived.isArchived)
        XCTAssertFalse(archived.isDeleted)
        XCTAssertTrue(deleted.isDeleted)
        XCTAssertFalse(deleted.isArchived)
        XCTAssertFalse(empty.isArchived)
        XCTAssertFalse(empty.isDeleted)
    }

    func testRecordingStatusStagePrefersProjectionOverRawStatus() throws {
        let projected = try decodeRecording(#"{"id":"s1","status":"transcribing","statusView":{"stage":"received"}}"#)
        let emptyProjection = try decodeRecording(#"{"id":"s2","status":"Summarized","statusView":{"stage":""}}"#)
        let rawOnly = try decodeRecording(#"{"id":"s3","status":"Summarized"}"#)

        XCTAssertEqual(projected.statusStage, "received")
        XCTAssertEqual(emptyProjection.statusStage, "summarized")
        XCTAssertEqual(rawOnly.statusStage, "summarized")
    }

    func testStatusAndPrivacyNames() {
        XCTAssertEqual(RBRecordingText.statusName("uploaded"), "已上传")
        XCTAssertEqual(RBRecordingText.statusName("transcribing"), "转写中…")
        XCTAssertEqual(RBRecordingText.statusName("transcribed"), "已转写，整理中…")
        XCTAssertEqual(RBRecordingText.statusName("summarizing"), "整理中…")
        XCTAssertEqual(RBRecordingText.statusName("summarized"), "已整理")
        XCTAssertEqual(RBRecordingText.statusName("failed"), "处理失败")
        XCTAssertEqual(RBRecordingText.statusName("summarized"), "已整理")
        XCTAssertEqual(RBRecordingText.statusName("SUMMARIZED"), "已整理")
        XCTAssertEqual(RBRecordingText.statusName(nil), "未知状态")
        XCTAssertEqual(RBRecordingText.statusName(""), "未知状态")
        XCTAssertEqual(RBRecordingText.statusName("weird"), "weird")

        XCTAssertEqual(RBRecordingText.privacyName("normal"), "普通")
        XCTAssertEqual(RBRecordingText.privacyName("private"), "私密")
        XCTAssertEqual(RBRecordingText.privacyName("secret"), "机密")
        XCTAssertEqual(RBRecordingText.privacyName(nil), "私密")
        XCTAssertEqual(RBRecordingText.privacyName("custom"), "custom")
    }

    func testRecordingDetailListCategoriesAndJobResponsesDecode() throws {
        let detail = try JSONDecoder().decode(
            RBRecordingDetailResponse.self,
            from: Data(#"{"ok":true,"recording":{"id":"rec-9","title":"详情"}}"#.utf8)
        )
        XCTAssertEqual(detail.ok, true)
        XCTAssertEqual(detail.recording?.title, "详情")

        let emptyList = try JSONDecoder().decode(RBRecordingListResponse.self, from: Data(#"{"ok":true}"#.utf8))
        XCTAssertTrue(emptyList.items ?? [] == [])
        let emptyDetail = try JSONDecoder().decode(RBRecordingDetailResponse.self, from: Data(#"{"ok":true}"#.utf8))
        XCTAssertNil(emptyDetail.recording)

        let categories = try JSONDecoder().decode(
            RBCategoriesResponse.self,
            from: Data(#"{"ok":true,"items":[{"name":"工作点子","count":2},{"name":"家庭教育"}],"classified":2,"unclassified":1}"#.utf8)
        )
        XCTAssertEqual(categories.items?.map(\.name), ["工作点子", "家庭教育"])
        XCTAssertEqual(categories.items?.first?.count, 2)
        XCTAssertNil(categories.items?.last?.count)
        XCTAssertEqual(categories.items?.first?.id, "工作点子")
        XCTAssertEqual(categories.classified, 2)
        XCTAssertEqual(categories.unclassified, 1)

        let job = try JSONDecoder().decode(
            RBJobStatusResponse.self,
            from: Data(#"{"ok":true,"jobId":"job-1","state":"succeeded"}"#.utf8)
        )
        XCTAssertEqual(job.jobId, "job-1")
        XCTAssertEqual(job.state, "succeeded")
        XCTAssertNil(job.error)

        let repair = try JSONDecoder().decode(
            RBRepairOutcome.self,
            from: Data(#"{"ok":false,"error":"not_repairable","failureReason":"moov_missing"}"#.utf8)
        )
        XCTAssertEqual(repair.ok, false)
        XCTAssertEqual(repair.error, "not_repairable")
        XCTAssertEqual(repair.failureReason, "moov_missing")
    }

    // MARK: - RBAPIError

    func testAPIErrorStatusAndServerCode() {
        let unauthorized = RBAPIError.unauthorized("unauthorized")
        XCTAssertEqual(unauthorized.statusCode, 401)
        XCTAssertTrue(unauthorized.needsRelogin)
        XCTAssertNil(unauthorized.serverCode)
        XCTAssertFalse(unauthorized.isNotFound)

        let forbidden = RBAPIError.forbidden("write token required")
        XCTAssertEqual(forbidden.statusCode, 403)
        XCTAssertTrue(forbidden.needsRelogin)

        let proxy503 = RBAPIError.proxyUnavailable(status: 503, message: "bad gateway")
        XCTAssertEqual(proxy503.statusCode, 503)
        XCTAssertFalse(proxy503.needsRelogin)
        XCTAssertNil(proxy503.serverCode)

        let http404 = RBAPIError.http(status: 404, message: "recording not found", code: "recording_not_found")
        XCTAssertEqual(http404.statusCode, 404)
        XCTAssertEqual(http404.serverCode, "recording_not_found")
        XCTAssertTrue(http404.hasCode("recording_not_found"))
        XCTAssertFalse(http404.hasCode("publish_disabled"))
        XCTAssertTrue(http404.isNotFound)
        XCTAssertFalse(http404.needsRelogin)

        XCTAssertTrue(RBAPIError.notSignedIn.needsRelogin)
        XCTAssertNil(RBAPIError.notSignedIn.statusCode)
        XCTAssertFalse(RBAPIError.network("offline").needsRelogin)
        XCTAssertNil(RBAPIError.network("offline").statusCode)
        XCTAssertFalse(RBAPIError.invalidResponse.needsRelogin)
        XCTAssertNil(RBAPIError.invalidResponse.statusCode)
        XCTAssertFalse(RBAPIError.invalidBaseURL.needsRelogin)
    }

    func testAPIErrorLocalizedDescriptionsAreNonEmpty() {
        let errors: [RBAPIError] = [
            .notSignedIn,
            .invalidBaseURL,
            .invalidResponse,
            .network("timed out"),
            .unauthorized("unauthorized"),
            .forbidden("write token required"),
            .proxyUnavailable(status: 502, message: "bad gateway"),
            .http(status: 400, message: "title required", code: "title_required"),
            .http(status: 409, message: "飞书未启用", code: "publish_disabled")
        ]
        for error in errors {
            let text = error.errorDescription ?? ""
            XCTAssertFalse(text.isEmpty, "错误文案不能为空：\(error)")
        }
        XCTAssertTrue((errors[6].errorDescription ?? "").contains("502"))
        XCTAssertTrue((errors[7].errorDescription ?? "").contains("title_required"))
        XCTAssertTrue((errors[8].errorDescription ?? "").contains("publish_disabled"))
    }

    func testAPIErrorMappingFromHTTPBodies() {
        let unauthorized = RBAPIClient.apiError(from: Data(#"{"ok":false,"error":"unauthorized"}"#.utf8), status: 401)
        XCTAssertEqual(unauthorized, .unauthorized("unauthorized"))

        let forbidden = RBAPIClient.apiError(from: Data(#"{"ok":false,"error":"write token required"}"#.utf8), status: 403)
        XCTAssertEqual(forbidden, .forbidden("write token required"))

        let unavailable = RBAPIClient.apiError(from: Data(#"{"ok":false,"error":"plugin unavailable"}"#.utf8), status: 502)
        XCTAssertEqual(unavailable, .proxyUnavailable(status: 502, message: "plugin unavailable"))

        let published = RBAPIClient.apiError(
            from: Data(#"{"ok":false,"error":"publish disabled","code":"publish_disabled"}"#.utf8),
            status: 409
        )
        XCTAssertEqual(published, .http(status: 409, message: "publish disabled", code: "publish_disabled"))
        XCTAssertTrue(published.hasCode("publish_disabled"))

        // error 优先，message 兜底；code 只在显式 code 字段时出现。
        let messageOnly = RBAPIClient.apiError(from: Data(#"{"message":"bad request"}"#.utf8), status: 400)
        XCTAssertEqual(messageOnly, .http(status: 400, message: "bad request", code: nil))

        // 非 JSON 文本作为消息（截断 300 字），HTML 错误页不当消息。
        let plain = RBAPIClient.apiError(from: Data("  plain failure  ".utf8), status: 500)
        XCTAssertEqual(plain, .http(status: 500, message: "plain failure", code: nil))
        let html = RBAPIClient.apiError(from: Data("<html><body>502 Bad Gateway</body></html>".utf8), status: 502)
        XCTAssertEqual(html, .proxyUnavailable(status: 502, message: nil))

        let longText = String(repeating: "x", count: 400)
        let truncated = RBAPIClient.apiError(from: Data(longText.utf8), status: 400)
        if case let .http(_, message, _) = truncated {
            XCTAssertEqual(message?.count, 300)
        } else {
            XCTFail("应映射为 .http")
        }
    }

    // MARK: - RBDate

    func testDateParsesISO8601WithAndWithoutFractionalSeconds() throws {
        let plain = try XCTUnwrap(RBDate.parse("2026-12-17T10:20:30+08:00"))
        let expected = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-17T02:20:30Z"))
        XCTAssertEqual(plain.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.001)

        let fractional = try XCTUnwrap(RBDate.parse("2026-12-17T10:20:30.123+08:00"))
        XCTAssertEqual(fractional.timeIntervalSince1970, expected.timeIntervalSince1970 + 0.123, accuracy: 0.01)

        let utc = try XCTUnwrap(RBDate.parse("2026-12-17T02:20:30Z"))
        XCTAssertEqual(utc.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.001)

        // 前后空白可容忍。
        let padded = try XCTUnwrap(RBDate.parse("  2026-12-17T10:20:30+08:00 \n"))
        XCTAssertEqual(padded.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.001)
    }

    func testDateParsesLocalDateTimeAndDayOnlyInCurrentTimeZone() throws {
        let local = try XCTUnwrap(RBDate.parse("2026-12-17T10:20:30"))
        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: local
        )
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 12)
        XCTAssertEqual(components.day, 17)
        XCTAssertEqual(components.hour, 10)
        XCTAssertEqual(components.minute, 20)
        XCTAssertEqual(components.second, 30)

        let day = try XCTUnwrap(RBDate.parse("2026-12-17"))
        let dayComponents = Calendar.current.dateComponents([.year, .month, .day, .hour], from: day)
        XCTAssertEqual(dayComponents.year, 2026)
        XCTAssertEqual(dayComponents.month, 12)
        XCTAssertEqual(dayComponents.day, 17)
        XCTAssertEqual(dayComponents.hour, 0)
    }

    func testDateRejectsNilEmptyAndInvalid() {
        XCTAssertNil(RBDate.parse(nil))
        XCTAssertNil(RBDate.parse(""))
        XCTAssertNil(RBDate.parse("   "))
        XCTAssertNil(RBDate.parse("not-a-date"))
        XCTAssertNil(RBDate.parse("2026-13-45T99:99:99+08:00"))
    }

    func testDateFormattingHelpers() throws {
        let local = try XCTUnwrap(RBDate.parse("2026-12-17T10:20:00"))
        XCTAssertEqual(RBDate.shortDayTime(local), "12-17 10:20")
        XCTAssertEqual(RBDate.shortDayTime(nil), "—")
        XCTAssertEqual(RBDate.clockFormatter.string(from: local), "10:20")
        XCTAssertEqual(RBDate.monthDayFormatter.string(from: local), "12月17日")
        XCTAssertEqual(RBDate.dayTitle("2026-12-17"), "12月17日")
        XCTAssertEqual(RBDate.dayTitle("bad-key"), "bad-key")

        let key = RBDate.dayKey()
        XCTAssertEqual(key.count, 10)
        XCTAssertTrue(key.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil)

        let iso = RBDate.iso(local)
        let reparsed = try XCTUnwrap(RBDate.parse(iso))
        XCTAssertEqual(reparsed.timeIntervalSince1970, local.timeIntervalSince1970, accuracy: 1.0)
    }

    // MARK: - RBRecordingLibraryAPI.update 参数语义（不触网部分）

    func testUpdateRejectsBlankTitleBeforeSending() async {
        do {
            _ = try await RBRecordingLibraryAPI.update(id: "p1-test", title: "  \n ")
            XCTFail("空白标题应抛 400 title required")
        } catch let error as RBAPIError {
            XCTAssertEqual(error, .http(status: 400, message: "title required", code: "title_required"))
            XCTAssertEqual(error.statusCode, 400)
            XCTAssertTrue(error.hasCode("title_required"))
        } catch {
            XCTFail("应抛 RBAPIError，实际：\(error)")
        }
    }

    func testUpdateRejectsEmptyPayloadBeforeSending() async {
        do {
            _ = try await RBRecordingLibraryAPI.update(id: "p1-test")
            XCTFail("空 payload 应抛 400 category required")
        } catch let error as RBAPIError {
            XCTAssertEqual(error, .http(status: 400, message: "category required", code: "category_required"))
            XCTAssertEqual(error.statusCode, 400)
            XCTAssertTrue(error.hasCode("category_required"))
        } catch {
            XCTFail("应抛 RBAPIError，实际：\(error)")
        }
    }

    /*
     未覆盖说明（诚实记录）：
     - `RBRecordingLibraryAPI.update` 的请求体组装（title 归一化、category+tags 同发、
       只带 tags 时补 category:""、privacy/archived/deleted/reclassify）在 P1-0 当前实现里
       直接调用 `RBAPIClient.send`，而 `RBAPIClient.session` 是静态 let、没有可注入的
       URLProtocol/transport seam，单测无法在不改交付源码的前提下拦截请求体验证。
       上面两条只覆盖发网络前的本地校验；完整请求体语义由
       `work/flow/phase1/proxy_matrix_full.sh`（`--upload` / `--upload-id` 的 PATCH）
       与真机逐屏验收覆盖。若后续 P1-0 提供可注入 transport，再补请求体断言。
     - 25 屏其它数据模型（屏 03/05/13/15 等包内新增类型）未在 P1-7 单测中直接引用，
       避免与并行实现耦合；本文件只使用 P1-0 冻结类型，优先保证可编译。
     */
}
