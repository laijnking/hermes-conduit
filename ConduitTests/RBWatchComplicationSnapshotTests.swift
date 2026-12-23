import XCTest
@testable import Conduit

/// 表盘复杂功能（方案 43 §6 M1）的纯逻辑：段数 / 最近一段 / 待传 / 跨天归零 / 快照编解码。
/// 只测能在这台机器上跑的部分；真机表盘渲染与 App Group 是否可用都属未验证（见交付说明）。
final class RBWatchComplicationSnapshotTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    private func date(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func record(
        _ localId: String,
        at recordedAt: Date,
        state: WatchRecordingState = .pendingSync
    ) -> WatchRecording {
        WatchRecording(
            localId: localId,
            conversationId: "conv-\(localId)",
            recordedAt: recordedAt,
            fileName: "\(localId).m4a",
            fileSize: 2048,
            durationMs: 5_000,
            sha256: String(repeating: "a", count: 64),
            state: state,
            retryAttempt: 0,
            nextRetryAt: nil,
            lastError: nil,
            failureIsPermanent: false
        )
    }

    private func active(_ localId: String, at recordedAt: Date) -> WatchActiveRecording {
        WatchActiveRecording(
            localId: localId,
            conversationId: "conv-\(localId)",
            recordedAt: recordedAt,
            fileName: "\(localId).m4a"
        )
    }

    func testCountsOnlyTodaysRecordings() {
        let now = date(12, 14, 15, 0)
        let manifest = WatchManifest(recordings: [
            record("today-1", at: date(12, 14, 9, 12)),
            record("today-2", at: date(12, 14, 12, 40)),
            record("yesterday", at: date(12, 13, 23, 59))
        ])

        let snapshot = WatchComplicationSummary.snapshot(from: manifest, now: now, calendar: calendar)

        XCTAssertEqual(snapshot.recordedTodayCount, 2)
        XCTAssertFalse(snapshot.isRecording)
        XCTAssertEqual(snapshot.lastRecordedAt, date(12, 14, 12, 40))
        XCTAssertEqual(snapshot.schemaVersion, WatchComplicationSnapshot.currentSchemaVersion)
        XCTAssertEqual(snapshot.generatedAt, now)
    }

    func testActiveRecordingCountsAsOneSegmentTodayButDoesNotBecomeTheRecentTime() {
        let now = date(12, 14, 15, 0)
        let manifest = WatchManifest(
            activeRecording: active("recording-now", at: date(12, 14, 14, 59)),
            recordings: [record("today-1", at: date(12, 14, 9, 12))]
        )

        let snapshot = WatchComplicationSummary.snapshot(from: manifest, now: now, calendar: calendar)

        XCTAssertTrue(snapshot.isRecording)
        XCTAssertEqual(snapshot.recordedTodayCount, 2, "正在录的这一段也算今天的一段")
        XCTAssertEqual(snapshot.lastRecordedAt, date(12, 14, 9, 12), "「最近」只看已结束的段")
    }

    func testNoRecordingsYet() {
        let snapshot = WatchComplicationSummary.snapshot(
            from: WatchManifest(),
            now: date(12, 14, 15, 0),
            calendar: calendar
        )

        XCTAssertEqual(snapshot.recordedTodayCount, 0)
        XCTAssertNil(snapshot.lastRecordedAt)
        XCTAssertFalse(snapshot.isRecording)
        XCTAssertEqual(snapshot.pendingSyncCount, 0)
        XCTAssertEqual(snapshot.ringProgress, 0, accuracy: 0.0001)
    }

    func testPendingSyncCountExcludesWhatsAlreadyOnThePhone() {
        let now = date(12, 14, 15, 0)
        let manifest = WatchManifest(recordings: [
            record("stored", at: date(12, 14, 8, 0), state: .storedOnPhone),
            record("pending", at: date(12, 14, 9, 0), state: .pendingSync),
            record("queued", at: date(12, 14, 10, 0), state: .queued),
            record("failed", at: date(12, 14, 11, 0), state: .syncFailed)
        ])

        let snapshot = WatchComplicationSummary.snapshot(from: manifest, now: now, calendar: calendar)

        XCTAssertEqual(snapshot.pendingSyncCount, 3)
        XCTAssertEqual(snapshot.recordedTodayCount, 4)
    }

    func testYesterdaySnapshotDoesNotReportYesterdaysCountAsToday() {
        let snapshot = WatchComplicationSummary.snapshot(
            from: WatchManifest(recordings: [record("yesterday", at: date(12, 13, 21, 0))]),
            now: date(12, 13, 22, 0),
            calendar: calendar
        )

        XCTAssertEqual(snapshot.recordedTodayCount(on: date(12, 13, 22, 0), calendar: calendar), 1)
        XCTAssertEqual(snapshot.recordedTodayCount(on: date(12, 14, 8, 0), calendar: calendar), 0, "跨天后昨天的段数必须归零")
    }

    func testRingProgressCapsAtEightSegments() {
        func snapshot(count: Int) -> WatchComplicationSnapshot {
            WatchComplicationSnapshot(
                schemaVersion: WatchComplicationSnapshot.currentSchemaVersion,
                generatedAt: Date(),
                isRecording: false,
                recordedTodayCount: count,
                lastRecordedAt: nil,
                pendingSyncCount: 0
            )
        }

        XCTAssertEqual(snapshot(count: 0).ringProgress, 0, accuracy: 0.0001)
        XCTAssertEqual(snapshot(count: 4).ringProgress, 0.5, accuracy: 0.0001)
        XCTAssertEqual(snapshot(count: 8).ringProgress, 1, accuracy: 0.0001)
        XCTAssertEqual(snapshot(count: 20).ringProgress, 1, accuracy: 0.0001)
    }

    func testSnapshotJSONRoundTripKeepsTheFieldsTheComplicationDraws() throws {
        let snapshot = WatchComplicationSnapshot(
            schemaVersion: WatchComplicationSnapshot.currentSchemaVersion,
            generatedAt: date(12, 14, 15, 0),
            isRecording: true,
            recordedTodayCount: 3,
            lastRecordedAt: date(12, 14, 12, 40),
            pendingSyncCount: 2
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let decoded = try decoder.decode(WatchComplicationSnapshot.self, from: encoder.encode(snapshot))

        XCTAssertEqual(decoded, snapshot)
    }

    func testDeepLinkTargetsTheWatchAppScheme() {
        XCTAssertEqual(WatchComplicationDeepLink.urlString, "recordbean://watch-record")
        XCTAssertEqual(WatchComplicationDeepLink.url?.scheme, "recordbean")
        XCTAssertEqual(WatchComplicationDeepLink.url?.host, "watch-record")
    }

    func testBridgeIsSilentNoOpWithoutAppGroupContainer() {
        // 单测进程没有 App Group entitlement：容器为 nil 时读写必须都不抛、不崩。
        // 这也是免费签名 / 未授权时的退化路径——complication 走静态文案。
        guard WatchComplicationBridge.containerURL == nil else {
            // 万一测试宿主带上了 App Group，至少确认写入的结果能读回来。
            XCTAssertTrue(WatchComplicationBridge.publish(snapshot: WatchComplicationSnapshot(
                schemaVersion: WatchComplicationSnapshot.currentSchemaVersion,
                generatedAt: date(12, 14, 15, 0),
                isRecording: false,
                recordedTodayCount: 1,
                lastRecordedAt: nil,
                pendingSyncCount: 0
            )))
            XCTAssertEqual(WatchComplicationBridge.load()?.recordedTodayCount, 1)
            return
        }
        XCTAssertFalse(WatchComplicationBridge.publish(snapshot: WatchComplicationSnapshot(
            schemaVersion: WatchComplicationSnapshot.currentSchemaVersion,
            generatedAt: date(12, 14, 15, 0),
            isRecording: false,
            recordedTodayCount: 1,
            lastRecordedAt: nil,
            pendingSyncCount: 0
        )))
        XCTAssertNil(WatchComplicationBridge.load())
    }
}
