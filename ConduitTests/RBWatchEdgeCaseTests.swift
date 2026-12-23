import XCTest
@testable import Conduit

/// 手表端「极端数据矩阵」：用边界值把**界面会怎么表现**锁死，而不是只靠截图。
///
/// 与 `WatchTodaySummaryTests` 的分工：那份验常规口径（42 分钟 / 4 段 / 阈值主路径），
/// 这份专挑「一眼看不出错、但用户真会遇到」的极端输入——12 小时长会话、跨小时进位、
/// 100 段压测、读不到电量、退避第 4 次、15 秒抑制窗口的正边界。
///
/// 全部只调 `ios/Shared/` 里的纯判定；不启动录音、不写真实 manifest。
/// `WatchScreenResolver` / `WatchScreenInputs` 在 `RecorderBeanWatch/Views/`，
/// 只有 watchOS target 编，iOS 测试 target 看不见——所以本文件不引用它们（见交付说明）。

@MainActor
private final class WatchEdgeRecorderStub: WatchRecorderControlling {
    var isRecording = false
    func requestPermission() async -> Bool { true }
    func start(fileURL: URL) throws {}
    func stop() throws {}
}

@MainActor
private final class WatchEdgeTransferStub: WatchFileTransferring {
    var outstandingLocalIds: Set<String> = []
    func activate() {}
    func enqueue(fileURL: URL, metadata: WatchAudioMetadata) throws {}
}

@MainActor
final class RBWatchEdgeCaseTests: XCTestCase {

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
        conversationId: String = "c1",
        lastError: String? = nil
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
            lastError: lastError,
            failureIsPermanent: false
        )
    }

    /// 今日只有一段、时长写死 —— 用来单独压 `minuteText` 的进位边界。
    private func todayWithSingleSegment(_ durationMs: Int, now: Date) -> WatchTodaySummary.Today {
        let manifest = WatchManifest(recordings: [
            recording(id: "only", at: date(9, 0), durationMs: durationMs, state: .storedOnPhone),
        ])
        return WatchTodaySummary.today(manifest, now: now, calendar: calendar)
    }

    // MARK: - 1. 长会话：12 小时 34 分 / 88 段

    /// 为什么值得锁：压测里最长的真实会话是 3 小时以上，88 段是多段切分后的量级。
    /// 小时进位一旦算错，待命屏主数字会显示「754 分钟」而不是「12 小时 34 分」，
    /// 表盘圆环还会显示「12:34」以外的值——两个界面共用这套口径，只能在这里锁。
    func testTwelveHoursThirtyFourMinutesAcrossEightyEightSegments() {
        var records: [WatchRecording] = []
        // 87 段 × 1 分钟 = 87 分钟；其中每 11 段有一段同步失败，用来验 sent/pending 切分。
        for index in 0..<87 {
            records.append(recording(
                id: "s\(index)",
                at: date(7, 5),
                durationMs: 60_000,
                state: index % 11 == 0 ? .syncFailed : .storedOnPhone
            ))
        }
        // 再加一段 11 小时 07 分：87 + 667 = 754 分钟 = 12 小时 34 分。
        records.append(recording(id: "long", at: date(7, 6), durationMs: 40_020_000, state: .storedOnPhone))

        let today = WatchTodaySummary.today(WatchManifest(recordings: records), now: date(20, 0), calendar: calendar)

        XCTAssertEqual(today.segmentCount, 88)
        XCTAssertEqual(today.totalMs, 45_240_000, "12h34m = 45240 秒")
        XCTAssertEqual(today.minuteText, "12 小时 34 分")
        XCTAssertEqual(today.clockText, "12:34")
        XCTAssertEqual(today.firstStartedAt, date(7, 5), "首段 07:05 不能被后一段覆盖")
        XCTAssertEqual(today.sentCount, 80)
        XCTAssertEqual(today.pendingCount, 8)
        XCTAssertFalse(today.isEmpty)
    }

    // MARK: - 2. 今日 0 段

    /// 为什么值得锁：昨天录过、今天还没录，是最常见的冷启动状态。
    /// 一旦把昨天的段算进今天，待命屏会显示「今天 5 段」而用户根本没开口。
    func testZeroSegmentsTodayAfterYesterdayOnly() {
        let manifest = WatchManifest(recordings: [
            recording(id: "old", at: date(22, 0, day: 13), durationMs: 30 * 60_000, state: .storedOnPhone),
        ])

        let today = WatchTodaySummary.today(manifest, now: date(6, 0), calendar: calendar)

        XCTAssertTrue(today.isEmpty)
        XCTAssertEqual(today.segmentCount, 0)
        XCTAssertEqual(today.sentCount, 0)
        XCTAssertEqual(today.pendingCount, 0)
        XCTAssertEqual(today.minuteText, "0 分钟", "空状态必须出「0 分钟」，不能是空串")
        XCTAssertEqual(today.clockText, "0:00")
        XCTAssertNil(today.firstStartedAt)
        XCTAssertNil(today.lastInterrupted)
    }

    // MARK: - 3. minuteText 的三档进位

    /// 为什么值得锁：59:59 → 60:00 是用户能感知的唯一一次「分钟 → 小时」跳变。
    /// 秒不进位是刻意的（`totalMs / 60_000` 截断），60 分 30 秒仍显示「1 小时」；
    /// 若有人把截断改四舍五入，59 分 30 秒会提前跳成「1 小时」，这条会立刻红。
    func testMinuteTextTiersAroundOneHour() {
        let now = date(15, 0)

        XCTAssertEqual(todayWithSingleSegment(3_599_000, now: now).minuteText, "59 分钟", "59 分 59 秒仍是分钟档")
        XCTAssertEqual(todayWithSingleSegment(3_600_000, now: now).minuteText, "1 小时", "整 60 分整转小时档、无分钟尾巴")
        XCTAssertEqual(todayWithSingleSegment(3_630_000, now: now).minuteText, "1 小时", "60 分 30 秒：秒被截断，不进位")
        // 「小时 + 分」档必须单独验：只测 60 分永远走不到 rest != 0 的分支。
        XCTAssertEqual(todayWithSingleSegment(3_660_000, now: now).minuteText, "1 小时 1 分")
        XCTAssertEqual(todayWithSingleSegment(86_400_000, now: now).minuteText, "24 小时", "一整天录满也不能显示「1 天」或溢出")
    }

    // MARK: - 4. clock() 小时进位（已知回归点）

    /// 压测发现：13512s 曾显示「225:12」。满 1 小时必须转 h:mm:ss，这是回归点，勿删。
    func testClockBoundaryAt3599And3600And36000Seconds() {
        XCTAssertEqual(WatchDurationText.clock(3_599_000), "59:59")
        XCTAssertEqual(WatchDurationText.clock(3_600_000), "1:00:00", "整 1 小时必须带小时位")
        XCTAssertEqual(WatchDurationText.clock(36_000_000), "10:00:00", "两位小时不能塌成「0:00:00」或「600:00」")
        // 负数（时钟回拨 / 注入的异常值）不能出现「-1:-1」。
        XCTAssertEqual(WatchDurationText.clock(-5_000), "0:00")
    }

    // MARK: - 5. duration() 三段极值

    /// 为什么值得锁：`duration` 只给「被打断那一段」用，分钟到三位也不能截断。
    /// 1:59:59 → 2:00:00 是小时位从 1 变 2 的边界；7 秒是「最短可播段」，
    /// 走 m:ss 而不是 h:mm:ss（本文件的期望值按现有格式契约写，见交付说明）。
    func testDurationExtremes() {
        XCTAssertEqual(WatchDurationText.duration(7_199_000), "1:59:59")
        XCTAssertEqual(WatchDurationText.duration(7_200_000), "2:00:00")
        XCTAssertEqual(WatchDurationText.duration(7_000), "0:07", "不足 1 分钟走 m:ss，不补小时位")
        XCTAssertEqual(WatchDurationText.duration(59_000), "0:59")
        XCTAssertEqual(WatchDurationText.duration(3_723_000), "1:02:03", "分钟位不四舍五入")
    }

    // MARK: - 6. spoken() 0 秒

    /// 为什么值得锁：VoiceOver 读到空串时用户完全不知道这段多长。
    /// 0 秒必须出「0 秒」；不足 1 秒（durationMs < 1000）按 0 秒处理，不是空。
    func testSpokenZeroSecondsIsNotEmpty() {
        XCTAssertEqual(WatchDurationText.spoken(0), "0 秒")
        XCTAssertEqual(WatchDurationText.spoken(500), "0 秒", "亚秒级段不能读成空串或 0.5 秒")
        XCTAssertFalse(WatchDurationText.spoken(0).isEmpty)
        XCTAssertEqual(WatchDurationText.spoken(-1_000), "0 秒", "负时长读成 0 秒，不读「-1 秒」")
    }

    // MARK: - 7. 电量未知

    /// 为什么值得锁：watchOS 读不到电量时给 -1（Float）。这一路最容易被写成「0%」或「-100%」，
    /// 让用户以为表要关机。所有出口必须统一成 nil → 界面「未读取 / 未测算」。
    func testUnknownBatteryNeverInventsNumbers() {
        // -1 是 WKInterfaceDevice 的「未知」；1.2 之类越界值同样按未知处理。
        XCTAssertNil(WatchBatteryGuard.level(from: -1))
        XCTAssertNil(WatchBatteryGuard.level(from: 1.2))

        let unknown = WatchBatteryGuard.level(from: -1)
        XCTAssertNil(WatchBatteryGuard.percentText(level: unknown))
        XCTAssertNil(WatchBatteryGuard.remainingText(level: unknown))
        XCTAssertEqual(WatchBatteryGuard.composeBatteryLine(level: unknown), "电量未读取")
        XCTAssertEqual(WatchBatteryGuard.composeBatteryLine(level: nil), "电量未读取")
        // 未知电量既不能进「告急」屏，也不能触发「自动停止」。
        XCTAssertFalse(WatchBatteryGuard.isLow(level: unknown))
        XCTAssertFalse(WatchBatteryGuard.shouldAutoStop(level: unknown, isRecording: true))

        // 有电量但没实测基线（minutesPerPercent 为 nil）：不许编「还能录约 3 小时」。
        XCTAssertNil(WatchBatteryGuard.remainingText(level: 0.78))
        XCTAssertNil(WatchBatteryGuard.remainingText(level: 0.00))
        XCTAssertEqual(WatchBatteryGuard.composeBatteryLine(level: 0.78), "表 78% · 还能录多久：未测算")
        // 电量 0% 是合法读数（不是未知），必须显示 0%，且进门「告急」。
        XCTAssertEqual(WatchBatteryGuard.percentText(level: 0), "0%")
        XCTAssertTrue(WatchBatteryGuard.isLow(level: 0))
    }

    // MARK: - 8. 自动停止 / 告急阈值

    /// 为什么值得锁：10% 是「自动保存并停止」的承诺线，写错一档就是丢一段录音；
    /// 0.11 不能触发，否则用户看到 11% 就被停。20% 是告急屏入口，同样卡死。
    func testAutoStopAndWarningBoundaryTable() {
        XCTAssertEqual(WatchBatteryGuard.autoStopLevel, 0.10)
        XCTAssertEqual(WatchBatteryGuard.warningLevel, 0.20)

        XCTAssertTrue(WatchBatteryGuard.shouldAutoStop(level: 0.10, isRecording: true), "10% 必须触发")
        XCTAssertFalse(WatchBatteryGuard.shouldAutoStop(level: 0.11, isRecording: true), "11% 不许触发")
        XCTAssertFalse(WatchBatteryGuard.shouldAutoStop(level: 0.20, isRecording: true))
        XCTAssertFalse(WatchBatteryGuard.shouldAutoStop(level: 1.0, isRecording: true))
        XCTAssertTrue(WatchBatteryGuard.shouldAutoStop(level: 0.0, isRecording: true), "0% 也要停")
        XCTAssertFalse(WatchBatteryGuard.shouldAutoStop(level: 0.10, isRecording: false), "没在录不许「自动停止」")

        XCTAssertTrue(WatchBatteryGuard.isLow(level: 0.20), "20% 正好进告急屏")
        XCTAssertFalse(WatchBatteryGuard.isLow(level: 0.21))
        XCTAssertFalse(WatchBatteryGuard.isLow(level: 1.0))
        XCTAssertEqual(WatchBatteryGuard.percentText(level: 1.0), "100%")
        XCTAssertEqual(WatchBatteryGuard.percentText(level: 0.10), "10%", "浮点 0.1 不能显示成 9%")
    }

    // MARK: - 9. 续录：syncFailed + 电量 0.14 / 0.15

    /// 为什么值得锁：15% 是续录门槛，0.14 与 0.15 相差 1%，行为相反（提醒 vs 自动续）。
    /// 另外 `.syncFailed` 段的 lastError 非空，但**只有权限被拒**才拦续录；
    /// 误把任何 lastError 都当拦截条件，同步失败的段就永远续不上。
    func testAutoResumeBatteryFloorAndNonPermissionError() {
        let now = date(15, 0)
        let failed = recording(id: "f", at: date(14, 50), durationMs: 60_000, state: .syncFailed, lastError: "sync_failed")

        func decide(battery: Double?, lastError: String? = failed.lastError) -> WatchAutoResumeDecision {
            WatchAutoResumePolicy.shouldAutoResume(
                interruptionCanResume: true,
                isRecorderRunning: false,
                isFinalizing: false,
                hasActiveRecording: false,
                lastError: lastError,
                lastStopIntentAt: nil,
                lastUserStopAt: nil,
                batteryLevel: battery,
                now: now
            )
        }

        XCTAssertEqual(decide(battery: 0.15), .resume, "15% 正好允许续录")
        XCTAssertEqual(decide(battery: 0.14), .lowBattery, "14% 必须让路")
        XCTAssertEqual(decide(battery: 0.149), .lowBattery)
        XCTAssertEqual(decide(battery: nil), .resume, "读不到电量按够电处理，不能永远不续")
        XCTAssertEqual(decide(battery: -1), .resume, "watchOS 未知电量 -1")
        // 非权限类 lastError（同步失败 / 连接断开）不该拦续录。
        XCTAssertEqual(decide(battery: 0.50, lastError: "watchconnectivity_activation_failed"), .resume)
        // 权限被拒才拦，且不提醒（避免每次抬手都撞系统询问）。
        XCTAssertEqual(decide(battery: 0.50, lastError: WatchAutoStartPolicy.permissionDeniedErrorCode), .permissionDenied)

        // syncFailed 的段在今日口径里算「待传」，不是「已传」。
        let manifest = WatchManifest(recordings: [failed])
        let today = WatchTodaySummary.today(manifest, now: now, calendar: calendar)
        XCTAssertEqual(today.pendingCount, 1)
        XCTAssertEqual(today.sentCount, 0)
    }

    // MARK: - 10. 续录的其它闸门

    /// 为什么值得锁：判定顺序决定「为什么没续」，顺序错了用户会看到错误文案
    /// （比如用户在录却被提示「正在续录」）。这条把五个前置闸门逐一顶住。
    func testAutoResumeGateOrder() {
        let now = date(15, 0)

        func decide(
            canResume: Bool = true,
            enabled: Bool = true,
            running: Bool = false,
            finalizing: Bool = false,
            active: Bool = false
        ) -> WatchAutoResumeDecision {
            WatchAutoResumePolicy.shouldAutoResume(
                interruptionCanResume: canResume,
                autoResumeEnabled: enabled,
                isRecorderRunning: running,
                isFinalizing: finalizing,
                hasActiveRecording: active,
                lastError: nil,
                lastStopIntentAt: nil,
                lastUserStopAt: nil,
                batteryLevel: 0.5,
                now: now
            )
        }

        XCTAssertEqual(decide(canResume: false), .notRequested, "系统没让续，就不续")
        XCTAssertEqual(decide(enabled: false), .notRequested, "设置里关了自动续录，就不续")
        XCTAssertEqual(decide(running: true), .alreadyRecording)
        XCTAssertEqual(decide(finalizing: true), .alreadyRecording)
        XCTAssertEqual(decide(active: true), .alreadyRecording)
        XCTAssertEqual(decide(), .resume)
    }

    // MARK: - 11. 退避上限

    /// 为什么值得锁：退避只有 3 次，第 4 次必须 `nil`（放弃并提醒）。
    /// 若哪天把 `[3,10,30]` 改成「指数增长」，第 4 次会返回 90 秒，用户等 1.5 分钟
    /// 才收到「点一下继续」，还会以为 App 卡死。
    func testRetryDelayCapsAtThirtySeconds() {
        XCTAssertEqual(WatchAutoResumePolicy.retryBackoff, [3, 10, 30])
        XCTAssertEqual(WatchAutoResumePolicy.retryDelay(forAttempt: 1), 3)
        XCTAssertEqual(WatchAutoResumePolicy.retryDelay(forAttempt: 2), 10)
        XCTAssertEqual(WatchAutoResumePolicy.retryDelay(forAttempt: 3), 30)
        XCTAssertNil(WatchAutoResumePolicy.retryDelay(forAttempt: 4), "第 4 次没有延迟 → 直接提醒")
        XCTAssertNil(WatchAutoResumePolicy.retryDelay(forAttempt: 5))
        XCTAssertNil(WatchAutoResumePolicy.retryDelay(forAttempt: 0), "0 次不是合法重试序号")
        XCTAssertEqual(WatchAutoResumePolicy.reminderFallbackDelay, 60, "60 秒没等到 .ended 就提醒")
        XCTAssertEqual(WatchAutoResumePolicy.minimumBatteryLevel, 0.15)
    }

    // MARK: - 12. 15 秒停止抑制窗口

    /// 为什么值得锁：窗口是半开区间（`< 15`）。正好 15 秒时应当允许，14 秒内必须让路。
    /// 写成 `<=` 会让用户在第 15 秒抬手时又被自动起录，出现「刚停又录」。
    func testStopSuppressionWindowBoundaries() {
        let now = date(15, 0)
        XCTAssertEqual(WatchAutoStartPolicy.stopIntentSuppression, 15)

        XCTAssertTrue(WatchAutoStartPolicy.isWithinStopSuppression(now.addingTimeInterval(-14), now: now))
        XCTAssertFalse(WatchAutoStartPolicy.isWithinStopSuppression(now.addingTimeInterval(-15), now: now), "正好 15 秒应放行")
        XCTAssertFalse(WatchAutoStartPolicy.isWithinStopSuppression(now.addingTimeInterval(-16), now: now))
        XCTAssertFalse(WatchAutoStartPolicy.isWithinStopSuppression(nil, now: now), "从没停过时不能崩、也不能判真")

        XCTAssertTrue(WatchAutoStartPolicy.shouldAutoStart(
            isRecorderRunning: false,
            isFinalizing: false,
            hasActiveRecording: false,
            lastError: nil,
            lastStopIntentAt: now.addingTimeInterval(-16),
            now: now
        ))
        XCTAssertFalse(WatchAutoStartPolicy.shouldAutoStart(
            isRecorderRunning: false,
            isFinalizing: false,
            hasActiveRecording: false,
            lastError: nil,
            lastStopIntentAt: now.addingTimeInterval(-14),
            now: now
        ), "14 秒内打开 App 不许自动起录")
    }

    // MARK: - 13. 停止意图在 14s / 16s 内对续录的影响

    /// 为什么值得锁：S2（打开即录）与 M2（打断续录）共用同一套抑制口径。
    /// 只改一处会变成「打开 App 不录，但被打断后会自己续」——正是用户最烦的噪音。
    func testStopIntentSuppressesResumeAt14SecondsNot16() {
        let now = date(15, 0)

        func decide(intentAgo: TimeInterval? = nil, userStopAgo: TimeInterval? = nil) -> WatchAutoResumeDecision {
            WatchAutoResumePolicy.shouldAutoResume(
                interruptionCanResume: true,
                isRecorderRunning: false,
                isFinalizing: false,
                hasActiveRecording: false,
                lastError: nil,
                lastStopIntentAt: intentAgo.map { now.addingTimeInterval(-$0) },
                lastUserStopAt: userStopAgo.map { now.addingTimeInterval(-$0) },
                batteryLevel: 0.60,
                now: now
            )
        }

        XCTAssertEqual(decide(intentAgo: 14), .stoppedByUser)
        XCTAssertEqual(decide(intentAgo: 16), .resume, "16 秒后打断可以自动续")
        XCTAssertEqual(decide(intentAgo: nil), .resume)
        // 界面按钮停的（lastUserStopAt）与意图停的（lastStopIntentAt）同等对待。
        XCTAssertEqual(decide(userStopAgo: 14), .stoppedByUser)
        XCTAssertEqual(decide(userStopAgo: 16), .resume)
    }

    // MARK: - 14. 删除是否需要二次确认（状态门）

    /// 为什么值得锁：原件可能是这条录音的唯一副本。只要没到 `storedOnPhone`，
    /// 删除就必须弹二次确认——漏一个状态就等于给「一段录音」开了静默删除的口子。
    ///
    /// 说明：`deletionNeedsUnsafeConfirmation(_:)` 是实例方法（不是静态），
    /// 因此这里用一个**路径不存在、零文件读写**的空 store 调用；不 start 录音、不碰真实容器。
    func testDeletionNeedsConfirmationForEveryUnstoredState() {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("watch-edge-delete-\(UUID().uuidString)", isDirectory: true)
        let store = makeStore(root: root)
        defer { try? FileManager.default.removeItem(at: root) }

        let unstoredStates: [WatchRecordingState] = [.recording, .finalizing, .pendingSync, .queued, .syncFailed, .interrupted]
        for state in unstoredStates {
            let record = recording(id: "r-\(state.rawValue)", at: date(9, 0), durationMs: 60_000, state: state)
            XCTAssertTrue(
                store.deletionNeedsUnsafeConfirmation(record),
                "\(state.rawValue) 状态下删原件必须二次确认"
            )
        }
    }

    // MARK: - 15. storedOnPhone 但原件不在磁盘

    /// 为什么值得锁：状态说「已到 iPhone」但本地文件丢了（容器被清理 / 系统杀进程删文件）。
    /// 这时摘要读不到（nil ≠ 记录里的 sha256），仍必须二次确认，不能当安全删除。
    func testStoredOnPhoneWithMissingFileStillNeedsConfirmation() {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("watch-edge-missing-\(UUID().uuidString)", isDirectory: true)
        let store = makeStore(root: root)
        defer { try? FileManager.default.removeItem(at: root) }

        let record = recording(id: "gone", at: date(9, 0), durationMs: 60_000, state: .storedOnPhone)
        XCTAssertTrue(store.deletionNeedsUnsafeConfirmation(record))
    }

    // MARK: - 16. storedOnPhone 且摘要一致 → 安全删

    /// 为什么值得锁：只有「已同步 + 摘要仍一致」这一条路径可以静默删除（设置页「删除已同步原件」）。
    /// 摘要一变（用户/系统动过文件）就必须重新确认，否则就是拿「已同步」当借口删掉唯一原件。
    ///
    /// 文件读写仅限本用例在 /tmp 下自建的唯一目录（4KB 夹具），不碰真实 Watch 容器。
    func testStoredOnPhoneWithMatchingDigestIsSafeButTamperedIsNot() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("watch-edge-digest-\(UUID().uuidString)", isDirectory: true)
        let store = makeStore(root: root)
        defer { try? FileManager.default.removeItem(at: root) }

        let directory = root.appendingPathComponent("recordings", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("ok.m4a")
        try Data(repeating: 0x42, count: 4096).write(to: fileURL, options: .atomic)
        let digest = try WatchAudioDigest.sha256(fileURL: fileURL)

        var record = recording(id: "ok", at: date(9, 0), durationMs: 60_000, state: .storedOnPhone)
        record.sha256 = digest
        XCTAssertFalse(store.deletionNeedsUnsafeConfirmation(record), "摘要一致 → 可安全删")

        try Data(repeating: 0x43, count: 4096).write(to: fileURL, options: .atomic)
        XCTAssertTrue(store.deletionNeedsUnsafeConfirmation(record), "文件被改过 → 必须重新确认")
    }

    // MARK: - 17. 100 段压测汇总

    /// 为什么值得锁：100 段是「一整天密集记录」的压测值，也是传输页「60/100 段」的显示上限场景。
    /// 逐段累加若用错类型 / 提前取整，传输页进度会和待命屏分钟数对不上。
    func testHundredSegmentsAggregation() {
        var records: [WatchRecording] = []
        for index in 0..<100 {
            let state: WatchRecordingState
            if index < 60 {
                state = .storedOnPhone
            } else {
                state = [.pendingSync, .queued, .syncFailed, .interrupted][index % 4]
            }
            records.append(recording(id: "p\(index)", at: date(8, 0), durationMs: 60_000, state: state))
        }

        let manifest = WatchManifest(recordings: records)
        let today = WatchTodaySummary.today(manifest, now: date(20, 0), calendar: calendar)

        XCTAssertEqual(today.segmentCount, 100)
        XCTAssertEqual(today.sentCount, 60)
        XCTAssertEqual(today.pendingCount, 40)
        XCTAssertEqual(today.sentCount + today.pendingCount, today.segmentCount)
        XCTAssertEqual(today.totalMs, 6_000_000)
        XCTAssertEqual(today.minuteText, "1 小时 40 分")
        XCTAssertEqual(today.clockText, "1:40")
        XCTAssertEqual(WatchTodaySummary.pending(manifest), 40)
        let session = WatchTodaySummary.session(manifest, conversationId: "c1")
        XCTAssertEqual(session.sent, 60)
        XCTAssertEqual(session.total, 100)
    }

    // MARK: - helpers

    /// 空 store：`fileURL` / `recordingsDirectory` 都指向不存在的临时路径，
    /// 构造时 `load()` 只做一次 `fileExists` 判定，不落盘、不创建目录。
    private func makeStore(root: URL) -> WatchRecordingStore {
        let store = WatchRecordingStore(
            manifestStore: WatchManifestStore(
                fileURL: root.appendingPathComponent("watch-index.json"),
                recordingsDirectory: root.appendingPathComponent("recordings", isDirectory: true)
            ),
            recorder: WatchEdgeRecorderStub(),
            transfer: WatchEdgeTransferStub(),
            appVersion: "edge-test",
            durationInspector: { _ in 1.0 }
        )
        // 表盘快照发布默认写 App Group；测试里换空闭包，连容器路径都不读。
        store.complicationPublisher = { _, _ in }
        return store
    }

    /// 归一化必须在**每个入口**都生效，而不只是 `level(from:)`。
    /// 来源：边界单测发现 `WatchAppModel.swift:38` 直接把 `WKInterfaceDevice` 的原始值
    /// （未知时为 -1）传进来，漏转就会显示「表 -100%」并把 -1 误判为告急。
    func testOutOfRangeLevelIsTreatedAsUnknownEverywhere() {
        XCTAssertNil(WatchBatteryGuard.percentText(level: -1))
        XCTAssertNil(WatchBatteryGuard.percentText(level: 1.2))
        XCTAssertFalse(WatchBatteryGuard.isLow(level: -1))
        XCTAssertFalse(WatchBatteryGuard.shouldAutoStop(level: -1, isRecording: true))
        XCTAssertEqual(WatchBatteryGuard.composeBatteryLine(level: -1), "电量未读取")
        XCTAssertNil(WatchBatteryGuard.remainingText(level: -1, minutesPerPercent: 2.5))
    }
}
