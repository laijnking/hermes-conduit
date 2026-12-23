import XCTest
@testable import Conduit

@MainActor
private final class ResumeFakeRecorder: WatchRecorderControlling {
    var permission = true
    var isRecording = false
    var startCount = 0
    var stopCount = 0
    /// 前 N 次 `start` 直接抛错，用来验证退避重试与升级提醒。
    var failingStartsRemaining = 0
    var payload = Data(repeating: 0x42, count: 4096)

    func requestPermission() async -> Bool { permission }

    func start(fileURL: URL) throws {
        startCount += 1
        if failingStartsRemaining > 0 {
            failingStartsRemaining -= 1
            throw WatchProtocolError(code: "recorder_start_failed")
        }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try payload.write(to: fileURL, options: .atomic)
        isRecording = true
    }

    func stop() throws {
        stopCount += 1
        isRecording = false
    }
}

@MainActor
private final class ResumeFakeTransfer: WatchFileTransferring {
    var outstandingLocalIds: Set<String> = []
    var enqueueCount = 0

    func activate() {}

    func enqueue(fileURL: URL, metadata: WatchAudioMetadata) throws {
        enqueueCount += 1
        outstandingLocalIds.insert(metadata.localId)
    }
}

@MainActor
private final class ResumeLog {
    var haptics: [WatchAutoResumeHaptic] = []
    var delays: [TimeInterval] = []
    var reminders = 0
}

/// 方案 43 §6-M2：打断后自动续录。判定、退避序列、电量门都是纯函数，这里锁边界；
/// 从 `.began` 收尾到 `.ended` 续录、再到三次失败发提醒的整条链路用注入的触觉/时钟/等待验证。
@MainActor
final class RBWatchAutoResumeTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 10_000)
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("watch-autoresume-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    // MARK: - 正常续录

    func testInterruptionEndedStartsNewSegmentWithNewLocalId() async {
        let h = makeHarness()
        await h.store.start()
        XCTAssertTrue(h.store.isRecorderRunning)
        let firstId = h.store.activeRecording?.localId

        h.runner.interruptionBegan()

        XCTAssertFalse(h.store.isRecorderRunning, ".began 必须先把当前段收尾")
        XCTAssertEqual(h.store.recordings.count, 1, "被打断的段要正常保存下来")
        XCTAssertEqual(h.store.recordings.first?.state, .interrupted, "被打断不是人工停止")

        h.runner.interruptionEnded(shouldResume: true)
        await h.runner.pendingRetryTask?.value

        XCTAssertTrue(h.store.isRecorderRunning, "系统说可以恢复时必须自己接上")
        XCTAssertNotEqual(h.store.activeRecording?.localId, firstId, "续录是新的一段，新 localId")
        XCTAssertEqual(h.store.autoResumeStatus, .resumed)
        XCTAssertEqual(h.log.haptics, [.click], "续上给一次 click")
        XCTAssertEqual(h.log.delays, [WatchAutoResumePolicy.retryBackoff[0]], "第一次尝试前等 3 秒")
        XCTAssertEqual(h.log.reminders, 0)
        XCTAssertEqual(h.recorder.startCount, 2)
        XCTAssertEqual(h.store.recordings.count, 1, "被打断的那段直接排在续录段之前，不再被复制")
    }

    // MARK: - 人工停止压制

    func testManualStopSuppressesAutoResume() async {
        let h = makeHarness()
        await h.store.start()
        h.runner.interruptionBegan()
        h.store.stop()

        XCTAssertNotNil(h.store.lastUserStopAt, "人工停止要留时间戳")

        h.runner.interruptionEnded(shouldResume: true)

        XCTAssertNil(h.runner.pendingRetryTask, "人工停止后不排队续录")
        XCTAssertFalse(h.store.isRecorderRunning)
        XCTAssertEqual(h.recorder.startCount, 1, "不许多起一段")
        XCTAssertEqual(h.log.reminders, 0, "人工停止不该再弹提醒")
        XCTAssertEqual(h.log.haptics, [])
        XCTAssertEqual(h.store.autoResumeStatus, .idle)
    }

    func testStopIntentSuppressesAutoResumeInsideFifteenSeconds() async {
        let recent = makeHarness(lastStopIntentAt: epoch.addingTimeInterval(-2))
        recent.runner.interruptionEnded(shouldResume: true)
        XCTAssertNil(recent.runner.pendingRetryTask)
        XCTAssertEqual(recent.recorder.startCount, 0, "刚点过「停止录音」意图，15 秒内不许续")
        XCTAssertEqual(recent.log.reminders, 0)

        let expired = makeHarness(
            lastStopIntentAt: epoch.addingTimeInterval(-WatchAutoStartPolicy.stopIntentSuppression - 1)
        )
        expired.runner.interruptionEnded(shouldResume: true)
        await expired.runner.pendingRetryTask?.value
        XCTAssertEqual(expired.recorder.startCount, 1, "压制窗口外恢复正常续录")
    }

    func testStopDuringBackoffAbortsRemainingAttempts() async {
        let recorder = ResumeFakeRecorder()
        let log = ResumeLog()
        let store = makeStore(recorder: recorder, transfer: ResumeFakeTransfer())
        var stopOnce = true
        let runner = WatchAutoResumeRunner(
            store: store,
            haptic: { log.haptics.append($0) },
            remindUser: { log.reminders += 1 },
            batteryLevel: { nil },
            lastStopIntentAt: { nil },
            sleep: { delay in
                log.delays.append(delay)
                if stopOnce {
                    stopOnce = false
                    store.stop() // 第一段退避期间用户自己按了停止
                }
            },
            now: { self.epoch }
        )

        runner.interruptionEnded(shouldResume: true)
        await runner.pendingRetryTask?.value

        XCTAssertEqual(log.delays, [3], "用户停止后不该再等 10 秒 / 30 秒")
        XCTAssertEqual(log.haptics, [], "既没续上也没重试触觉")
        XCTAssertEqual(log.reminders, 0, "用户主动停止，不该提醒")
        XCTAssertEqual(store.autoResumeStatus, .idle)
        XCTAssertEqual(recorder.startCount, 0)
    }

    // MARK: - 不该续的情况

    func testDoesNotResumeWhenSystemSaysNo() {
        let h = makeHarness()
        h.runner.interruptionEnded(shouldResume: false)

        XCTAssertNil(h.runner.pendingRetryTask)
        XCTAssertEqual(h.recorder.startCount, 0)
        XCTAssertEqual(h.log.reminders, 1, "系统不让续就提醒")
        XCTAssertEqual(h.store.autoResumeStatus, .reminder)
    }

    func testLowBatteryBlocksAutoResumeAndReminds() async {
        let h = makeHarness(batteryLevel: 0.1)
        h.runner.interruptionEnded(shouldResume: true)

        XCTAssertEqual(h.recorder.startCount, 0, "低电不自动续录")
        XCTAssertEqual(h.log.delays, [], "低电不进入退避重试")
        XCTAssertEqual(h.log.reminders, 1, "低电也要提醒，不能静默不录")
        XCTAssertEqual(h.store.autoResumeStatus, .reminder)

        let boundary = makeHarness(batteryLevel: WatchAutoResumePolicy.minimumBatteryLevel)
        boundary.runner.interruptionEnded(shouldResume: true)
        await boundary.runner.pendingRetryTask?.value
        XCTAssertEqual(boundary.recorder.startCount, 1, "恰好 15% 允许续录")
    }

    func testBatteryGateBoundaries() {
        XCTAssertFalse(WatchAutoResumePolicy.batteryAllowsResume(0.149))
        XCTAssertTrue(WatchAutoResumePolicy.batteryAllowsResume(0.15))
        XCTAssertTrue(WatchAutoResumePolicy.batteryAllowsResume(0.9))
        XCTAssertTrue(WatchAutoResumePolicy.batteryAllowsResume(nil), "读不到电量不能变成永远不续")
        XCTAssertTrue(WatchAutoResumePolicy.batteryAllowsResume(-1), "watchOS 电量未知时返回 -1")
    }

    func testDecisionTable() {
        func decide(
            canResume: Bool = true,
            running: Bool = false,
            finalizing: Bool = false,
            active: Bool = false,
            lastError: String? = nil,
            intent: Date? = nil,
            userStop: Date? = nil,
            battery: Double? = nil
        ) -> WatchAutoResumeDecision {
            WatchAutoResumePolicy.shouldAutoResume(
                interruptionCanResume: canResume,
                isRecorderRunning: running,
                isFinalizing: finalizing,
                hasActiveRecording: active,
                lastError: lastError,
                lastStopIntentAt: intent,
                lastUserStopAt: userStop,
                batteryLevel: battery,
                now: epoch
            )
        }

        XCTAssertEqual(decide(), .resume)
        XCTAssertEqual(decide(canResume: false), .notRequested)
        XCTAssertEqual(decide(running: true), .alreadyRecording, "已经有人在录，不抢")
        XCTAssertEqual(decide(finalizing: true), .alreadyRecording)
        XCTAssertEqual(decide(active: true), .alreadyRecording, "还有未完成的段时不叠加起录")
        XCTAssertEqual(decide(lastError: WatchAutoStartPolicy.permissionDeniedErrorCode), .permissionDenied)
        XCTAssertEqual(decide(intent: epoch.addingTimeInterval(-1)), .stoppedByUser)
        XCTAssertEqual(decide(userStop: epoch.addingTimeInterval(-1)), .stoppedByUser)
        XCTAssertEqual(decide(battery: 0.05), .lowBattery)
        XCTAssertEqual(decide(lastError: "recorder_start_failed"), .resume, "其它历史错误不阻断续录")
    }

    // MARK: - 退避重试与升级提醒

    func testRetryBackoffSequenceThenReminds() async {
        let recorder = ResumeFakeRecorder()
        recorder.failingStartsRemaining = 3
        let h = makeHarness(recorder: recorder)

        h.runner.interruptionEnded(shouldResume: true)
        await h.runner.pendingRetryTask?.value

        XCTAssertEqual(h.log.delays, [3, 10, 30], "退避序列必须是 3s → 10s → 30s")
        XCTAssertEqual(h.log.haptics, [.retry, .retry, .retry], "每次失败给一次 retry 触觉")
        XCTAssertEqual(h.recorder.startCount, 3, "三次都真的试过")
        XCTAssertEqual(h.log.reminders, 1, "三次都失败才提醒，且只提醒一次")
        XCTAssertEqual(h.store.autoResumeStatus, .reminder)
        XCTAssertFalse(h.store.isRecorderRunning)
        XCTAssertNil(WatchAutoResumePolicy.retryDelay(forAttempt: 4), "第 4 次没有退避，转为提醒")
        XCTAssertNil(WatchAutoResumePolicy.retryDelay(forAttempt: 0))
        XCTAssertEqual(WatchAutoResumePolicy.retryDelay(forAttempt: 1), 3)
        XCTAssertEqual(WatchAutoResumePolicy.retryDelay(forAttempt: 2), 10)
        XCTAssertEqual(WatchAutoResumePolicy.retryDelay(forAttempt: 3), 30)
    }

    func testSecondAttemptSucceedsAndStopsRetrying() async {
        let recorder = ResumeFakeRecorder()
        recorder.failingStartsRemaining = 1
        let h = makeHarness(recorder: recorder)

        h.runner.interruptionEnded(shouldResume: true)
        await h.runner.pendingRetryTask?.value

        XCTAssertEqual(h.log.delays, [3, 10], "第一次失败后等 10 秒重试")
        XCTAssertEqual(h.log.haptics, [.retry, .click])
        XCTAssertEqual(h.log.reminders, 0)
        XCTAssertTrue(h.store.isRecorderRunning)
        XCTAssertEqual(h.store.autoResumeStatus, .resumed)
        XCTAssertEqual(h.recorder.startCount, 2)
    }

    func testReminderFallbackWhenInterruptionNeverEnds() async {
        let h = makeHarness()
        await h.store.start()

        h.runner.interruptionBegan()
        await h.runner.pendingWatchdogTask?.value

        XCTAssertEqual(h.log.delays, [WatchAutoResumePolicy.reminderFallbackDelay])
        XCTAssertEqual(h.log.reminders, 1, "一直没等到 .ended 也要提醒一次")
        XCTAssertEqual(h.store.autoResumeStatus, .reminder)
        XCTAssertFalse(h.store.isRecorderRunning)
    }

    func testResumedSegmentCancelsReminderFallback() async {
        let h = makeHarness()
        await h.store.start()

        h.runner.interruptionBegan()
        h.runner.interruptionEnded(shouldResume: true)
        await h.runner.pendingRetryTask?.value
        await h.runner.pendingWatchdogTask?.value

        XCTAssertEqual(h.log.reminders, 0, "续上了就不该再提醒")
        XCTAssertEqual(h.store.autoResumeStatus, .resumed)
    }

    // MARK: - 界面文案

    func testStatusDisplayTexts() {
        XCTAssertNil(WatchAutoResumeStatus.idle.displayText, "idle 不显示那一行")
        XCTAssertEqual(WatchAutoResumeStatus.resuming.displayText, "正在续录…")
        XCTAssertEqual(WatchAutoResumeStatus.resumed.displayText, "已自动续录")
        XCTAssertEqual(WatchAutoResumeStatus.reminder.displayText, "被打断，点一下继续")
    }

    func testResumedBannerLifetime() {
        XCTAssertTrue(WatchAutoResumePolicy.resumedBannerIsVisible(changedAt: epoch, now: epoch))
        XCTAssertTrue(
            WatchAutoResumePolicy.resumedBannerIsVisible(changedAt: epoch, now: epoch.addingTimeInterval(4.9))
        )
        XCTAssertFalse(
            WatchAutoResumePolicy.resumedBannerIsVisible(changedAt: epoch, now: epoch.addingTimeInterval(5))
        )
        XCTAssertFalse(WatchAutoResumePolicy.resumedBannerIsVisible(changedAt: nil, now: epoch))
    }

    // MARK: - helpers

    private typealias Harness = (
        store: WatchRecordingStore,
        runner: WatchAutoResumeRunner,
        recorder: ResumeFakeRecorder,
        log: ResumeLog
    )

    private func makeStore(recorder: ResumeFakeRecorder, transfer: ResumeFakeTransfer) -> WatchRecordingStore {
        WatchRecordingStore(
            manifestStore: WatchManifestStore(
                fileURL: root.appendingPathComponent("watch-index-\(UUID().uuidString).json"),
                recordingsDirectory: root.appendingPathComponent("recordings", isDirectory: true)
            ),
            recorder: recorder,
            transfer: transfer,
            appVersion: "watch-test",
            durationInspector: { _ in 1.0 },
            now: { self.epoch }
        )
    }

    private func makeHarness(
        recorder: ResumeFakeRecorder? = nil,
        batteryLevel: Double? = nil,
        lastStopIntentAt: Date? = nil
    ) -> Harness {
        // 默认参数在 nonisolated 上下文求值，不能在那里 new 一个 @MainActor 的假对象。
        let recorder = recorder ?? ResumeFakeRecorder()
        let store = makeStore(recorder: recorder, transfer: ResumeFakeTransfer())
        let log = ResumeLog()
        let runner = WatchAutoResumeRunner(
            store: store,
            haptic: { log.haptics.append($0) },
            remindUser: { log.reminders += 1 },
            batteryLevel: { batteryLevel },
            lastStopIntentAt: { lastStopIntentAt },
            sleep: { log.delays.append($0) }, // 单测不真睡
            now: { self.epoch }
        )
        return (store, runner, recorder, log)
    }
}
