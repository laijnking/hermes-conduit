import XCTest
@testable import Conduit

/// 今日口径与电量阈值的纯逻辑测试（方案 46 §3/§4）。
/// 只测算得对不对，不碰 UI：真机数字对不对由截图对照负责。
@MainActor
final class RBWatchTodaySummaryTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    private func date(_ hour: Int, _ minute: Int, day: Int = 14) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func recording(
        id: String,
        at: Date,
        durationMs: Int,
        state: WatchRecordingState,
        conversationId: String = "c1"
    ) -> WatchRecording {
        WatchRecording(
            localId: id,
            conversationId: conversationId,
            recordedAt: at,
            fileName: "\(id).m4a",
            fileSize: 1024,
            durationMs: durationMs,
            sha256: "hash-\(id)",
            state: state,
            retryAttempt: 0,
            nextRetryAt: nil,
            lastError: nil,
            failureIsPermanent: false
        )
    }

    func testTodayCountsMinutesSegmentsSentAndPending() {
        let manifest = WatchManifest(recordings: [
            recording(id: "a", at: date(9, 12), durationMs: 12 * 60_000, state: .storedOnPhone),
            recording(id: "b", at: date(10, 5), durationMs: 8 * 60_000, state: .storedOnPhone),
            recording(id: "c", at: date(11, 30), durationMs: 7 * 60_000, state: .queued),
            recording(id: "d", at: date(13, 0), durationMs: 15 * 60_000, state: .syncFailed),
        ])

        let today = WatchTodaySummary.today(manifest, now: date(15, 0), calendar: calendar)

        XCTAssertEqual(today.segmentCount, 4)
        XCTAssertEqual(today.totalMs, 42 * 60_000)
        XCTAssertEqual(today.sentCount, 2)
        XCTAssertEqual(today.pendingCount, 2)
        XCTAssertEqual(today.firstStartedAt, date(9, 12))
        XCTAssertFalse(today.isEmpty)
        XCTAssertEqual(today.minuteText, "42 分钟")
        XCTAssertEqual(today.clockText, "0:42")
    }

    func testYesterdayDoesNotLeakIntoToday() {
        let manifest = WatchManifest(recordings: [
            recording(id: "old", at: date(22, 0, day: 13), durationMs: 30 * 60_000, state: .storedOnPhone),
            recording(id: "new", at: date(9, 0), durationMs: 5 * 60_000, state: .storedOnPhone),
        ])

        let today = WatchTodaySummary.today(manifest, now: date(9, 30), calendar: calendar)

        XCTAssertEqual(today.segmentCount, 1)
        XCTAssertEqual(today.totalMs, 5 * 60_000)
        XCTAssertEqual(today.firstStartedAt, date(9, 0))
    }

    func testEmptyDayHasNoFirstStartedAt() {
        let today = WatchTodaySummary.today(WatchManifest(), now: date(15, 0), calendar: calendar)

        XCTAssertTrue(today.isEmpty)
        XCTAssertNil(today.firstStartedAt)
        XCTAssertEqual(today.minuteText, "0 分钟")
        XCTAssertEqual(WatchTodaySummary.pending(WatchManifest()), 0)
    }

    func testActiveRecordingCountsAsTodaySegmentButNotPending() {
        let active = WatchActiveRecording(
            localId: "live",
            conversationId: "c2",
            recordedAt: date(14, 56),
            fileName: "live.m4a"
        )
        let manifest = WatchManifest(activeRecording: active, recordings: [
            recording(id: "a", at: date(9, 0), durationMs: 10 * 60_000, state: .storedOnPhone),
        ])

        let today = WatchTodaySummary.today(manifest, now: date(15, 0), calendar: calendar)

        XCTAssertEqual(today.segmentCount, 2)
        XCTAssertEqual(today.activeElapsedMs, 4 * 60_000)
        XCTAssertEqual(today.totalMs, 14 * 60_000)
        // 正在录的这段不算「待传」：界面上它是「本次」。
        XCTAssertEqual(today.pendingCount, 0)
        XCTAssertEqual(today.firstStartedAt, date(9, 0))
    }

    func testLastInterruptedIsLatestInterruptedOnly() {
        let manifest = WatchManifest(recordings: [
            recording(id: "i1", at: date(10, 0), durationMs: 3 * 60_000, state: .interrupted),
            recording(id: "i2", at: date(12, 30), durationMs: 12 * 60_000 + 4_000, state: .interrupted),
            recording(id: "ok", at: date(13, 0), durationMs: 1 * 60_000, state: .storedOnPhone),
        ])

        let today = WatchTodaySummary.today(manifest, now: date(15, 0), calendar: calendar)

        XCTAssertEqual(today.lastInterrupted?.localId, "i2")
        XCTAssertEqual(WatchDurationText.duration(today.lastInterrupted!.durationMs), "12:04")
    }

    func testSessionProgressCountsOnlyThatConversation() {
        let manifest = WatchManifest(recordings: [
            recording(id: "a", at: date(9, 0), durationMs: 60_000, state: .storedOnPhone, conversationId: "c2"),
            recording(id: "b", at: date(9, 2), durationMs: 60_000, state: .storedOnPhone, conversationId: "c2"),
            recording(id: "c", at: date(9, 4), durationMs: 60_000, state: .storedOnPhone, conversationId: "c2"),
            recording(id: "d", at: date(9, 6), durationMs: 60_000, state: .queued, conversationId: "c2"),
            recording(id: "e", at: date(9, 8), durationMs: 60_000, state: .pendingSync, conversationId: "c2"),
            recording(id: "other", at: date(10, 0), durationMs: 60_000, state: .storedOnPhone, conversationId: "c1"),
        ])

        let session = WatchTodaySummary.session(manifest, conversationId: "c2")

        XCTAssertEqual(session.sent, 3)
        XCTAssertEqual(session.total, 5)
        XCTAssertEqual(WatchTodaySummary.pending(manifest), 2)
    }

    func testDurationFormatting() {
        XCTAssertEqual(WatchDurationText.clock(0), "0:00")
        XCTAssertEqual(WatchDurationText.clock(252_000), "4:12")
        XCTAssertEqual(WatchDurationText.duration(724_000), "12:04")
        XCTAssertEqual(WatchDurationText.duration(3_723_000), "1:02:03")
    }

    func testClockRollsOverToHours() {
        // 压测发现：13512s 曾显示「225:12」（分钟不封顶）。满 1 小时必须转 h:mm:ss。
        XCTAssertEqual(WatchDurationText.clock(252_000), "4:12")
        XCTAssertEqual(WatchDurationText.clock(3_599_000), "59:59")
        XCTAssertEqual(WatchDurationText.clock(3_600_000), "1:00:00")
        XCTAssertEqual(WatchDurationText.clock(13_512_000), "3:45:12")
    }

    func testSpokenDurationForVoiceOver() {
        // 冒号会被读成比例（「四比十二」），所以读屏走 spoken()。
        XCTAssertEqual(WatchDurationText.spoken(252_000), "4 分 12 秒")
        XCTAssertEqual(WatchDurationText.spoken(240_000), "4 分")
        XCTAssertEqual(WatchDurationText.spoken(45_000), "45 秒")
        XCTAssertEqual(WatchDurationText.spoken(3_720_000), "1 小时 2 分")
        XCTAssertEqual(WatchDurationText.spoken(3_600_000), "1 小时")
    }

    func testBatteryGuardThresholds() {
        XCTAssertTrue(WatchBatteryGuard.shouldAutoStop(level: 0.09, isRecording: true))
        XCTAssertTrue(WatchBatteryGuard.shouldAutoStop(level: 0.10, isRecording: true))
        XCTAssertFalse(WatchBatteryGuard.shouldAutoStop(level: 0.11, isRecording: true))
        // 没在录音就不该「自动停止」。
        XCTAssertFalse(WatchBatteryGuard.shouldAutoStop(level: 0.05, isRecording: false))
        // 读不到电量时什么都不做。
        XCTAssertFalse(WatchBatteryGuard.shouldAutoStop(level: nil, isRecording: true))

        XCTAssertTrue(WatchBatteryGuard.isLow(level: 0.20))
        XCTAssertFalse(WatchBatteryGuard.isLow(level: 0.21))
        XCTAssertFalse(WatchBatteryGuard.isLow(level: nil))
    }

    func testBatteryLevelNormalizationAndText() {
        XCTAssertEqual(WatchBatteryGuard.level(from: 0.78), 0.78)
        XCTAssertNil(WatchBatteryGuard.level(from: -1))
        XCTAssertNil(WatchBatteryGuard.level(from: 1.2))
        XCTAssertEqual(WatchBatteryGuard.percentText(level: 0.78), "78%")
        XCTAssertNil(WatchBatteryGuard.percentText(level: nil))
    }

    func testRemainingTimeIsUnderspecifiedWithoutBaseline() {
        // 没有实测基线时不许编数字：界面据此显示「未测算」。
        XCTAssertNil(WatchBatteryGuard.remainingText(level: 0.78))
        XCTAssertNil(WatchBatteryGuard.remainingText(level: 0.78, minutesPerPercent: nil))
        // 定标之后同一个函数就能出文案（3 小时档与 1 小时档）。
        XCTAssertEqual(WatchBatteryGuard.remainingText(level: 0.78, minutesPerPercent: 2.5), "还能录约 3.2 小时")
        XCTAssertEqual(WatchBatteryGuard.remainingText(level: 0.20, minutesPerPercent: 2.5), "还能录约 50 分钟")
    }

    func testAutoResumeFloorStaysSingleSourced() {
        // 续录阈值只有一处真源：不要在本文件里再定义第二个 0.15。
        XCTAssertEqual(WatchAutoResumePolicy.minimumBatteryLevel, 0.15)
        XCTAssertFalse(WatchAutoResumePolicy.batteryAllowsResume(0.10))
        XCTAssertTrue(WatchAutoResumePolicy.batteryAllowsResume(0.20))
    }
}
