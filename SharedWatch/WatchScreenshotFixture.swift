#if DEBUG
import Foundation

/// 抓图夹具（**仅 Debug 编译**）：把手表端六屏各自需要的 manifest 写进沙盒，
/// 让界面用**真实代码路径**（`WatchTodaySummary` / `WatchScreenResolver`）算出设计稿里的数字。
///
/// 为什么需要：watchOS 没有触摸注入，`devicectl` 也不能截手表屏幕；要在模拟器里逐屏对照设计稿，
/// 就得能构造出「今天 42 分钟 4 段」「本次会话 3/5 段」这类状态。夹具只写数据、不改判定，
/// 因此看到的仍是产品逻辑的输出，不是写死的假数字。
///
/// 触发方式（`devicectl device process launch -e ...` 或模拟器 env）：
/// - `RB_WATCH_FIXTURE=idle|syncing|done|stopped|lowbattery|settings`
/// - `RB_WATCH_BATTERY=0.18`（覆盖电量读数，低电屏必需）
/// - `RB_WATCH_ROUTE=settings`（直接打开设置页）
enum WatchScreenshotFixture {
    enum Scenario: String {
        case idle
        case recording
        case syncing
        case done
        case stopped
        case lowBattery = "lowbattery"
        case settings
    }

    /// 录音中夹具的「本次已录秒数」缺省值：起点写进 manifest，启动晚几秒就偏，
    /// 抓图时用 `RB_WATCH_ACTIVE_SECONDS` 覆盖（见 `WatchRootView.today`）。
    static let activeSecondsDefault: Double = 187

    static var requested: Scenario? {
        guard let raw = ProcessInfo.processInfo.environment["RB_WATCH_FIXTURE"]?.lowercased() else { return nil }
        return Scenario(rawValue: raw)
    }

    static var batteryOverride: Double? {
        guard let raw = ProcessInfo.processInfo.environment["RB_WATCH_BATTERY"],
              let value = Double(raw), value >= 0, value <= 1 else { return nil }
        return value
    }

    static var wantsSettingsRoute: Bool {
        let route = ProcessInfo.processInfo.environment["RB_WATCH_ROUTE"]?.lowercased()
        return route == "settings" || route == "settings-delete"
    }

    /// 直接落到「全部记录」子页（设置页的推入页）。
    static var wantsRecordsRoute: Bool {
        ProcessInfo.processInfo.environment["RB_WATCH_ROUTE"]?.lowercased() == "records"
    }

    /// 设置页一进来就把「删除已同步原件」的二次确认弹框顶起来，用于给弹框留证据。
    static var wantsSettingsDeleteDialog: Bool {
        ProcessInfo.processInfo.environment["RB_WATCH_ROUTE"]?.lowercased() == "settings-delete"
    }

    /// 在 store 之前调用：直接落盘 manifest，随后的 `manifestStore.load()` 就会读到它。
    static func installIfRequested(store: WatchManifestStore = .defaultStore(), now: Date = Date()) {
        guard let scenario = requested else { return }
        // 「打开即录」是产品行为：夹具状态下如果不在计时场景，就写一次停止意图压掉自动起录
        // （与用户点过「停止录音」后 15 秒内的表现一致），否则每屏都会截成录音中。
        if ProcessInfo.processInfo.environment["RB_AUTO_RECORD_SECONDS"] == nil {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "rb.watch.lastStopIntentAt")
        }
        let manifest = wantsStress
            ? makeStressManifest(scenario: scenario, now: now)
            : makeManifest(scenario: scenario, now: now)
        try? store.save(manifest)
        // 「录音中」屏：activate 时如果 activeRecording 指向的文件不在，恢复逻辑会把它
        // 判成被打断并清掉 active，计时永远 0:00 —— 所以夹具要真的落一个占位文件。
        if let active = manifest.activeRecording {
            let url = store.recordingsDirectory.appendingPathComponent(active.fileName)
            if !FileManager.default.fileExists(atPath: url.path) {
                try? Data(count: 4_096).write(to: url)
            }
        }
        // 「待命」与「已存 iPhone」的区分靠 newestSettled：待命=已确认过，已存=还没确认。
        let newest = manifest.recordings.max { $0.recordedAt < $1.recordedAt }?.localId
        switch scenario {
        case .idle, .settings:
            UserDefaults.standard.set(newest ?? "", forKey: "rb.watch.newestSettled")
        case .recording, .syncing, .done, .stopped, .lowBattery:
            UserDefaults.standard.removeObject(forKey: "rb.watch.newestSettled")
        }
    }

    private static func makeManifest(scenario: Scenario, now: Date) -> WatchManifest {
        var calendar = Calendar.current
        calendar.timeZone = .current
        let startOfDay = calendar.startOfDay(for: now)

        func at(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(byAdding: .minute, value: hour * 60 + minute, to: startOfDay) ?? now
        }

        func segment(
            _ id: String,
            conversation: String,
            hour: Int,
            minute: Int,
            durationMs: Int,
            state: WatchRecordingState = .storedOnPhone
        ) -> WatchRecording {
            WatchRecording(
                localId: id,
                conversationId: conversation,
                recordedAt: at(hour, minute),
                fileName: "\(id).m4a",
                fileSize: Int64(durationMs / 20),
                durationMs: durationMs,
                sha256: "fixture-\(id)",
                state: state,
                retryAttempt: 0,
                nextRetryAt: nil,
                lastError: nil,
                failureIsPermanent: false
            )
        }

        switch scenario {
        case .idle:
            // 设计稿：今天 42 分钟 / 4 段 / 从 09:12；已传 3 段 + 1 段在表上等 iPhone。
            // 待传的那段放在**更早的会话**里，最近一次会话已送完，所以不会落到传输屏。
            return WatchManifest(recordings: [
                segment("fx-idle-4", conversation: "fx-conv-b", hour: 9, minute: 12, durationMs: 7 * 60_000, state: .pendingSync),
                segment("fx-idle-3", conversation: "fx-conv-a", hour: 9, minute: 30, durationMs: 8 * 60_000),
                segment("fx-idle-2", conversation: "fx-conv-a", hour: 10, minute: 15, durationMs: 12 * 60_000),
                segment("fx-idle-1", conversation: "fx-conv-a", hour: 11, minute: 2, durationMs: 15 * 60_000)
            ])

        case .recording:
            // 录音中屏：本次计时 + 今天 30 分 · 待传 2 段。模拟器里 watchOS 起不了真麦克风，
            // 所以运行态由 WatchRootView 的夹具开关置真，计时/累计/待传仍由 WatchTodaySummary 真算。
            let active = WatchActiveRecording(
                localId: "fx-rec-0",
                conversationId: "fx-conv-rec",
                recordedAt: now.addingTimeInterval(-Self.activeSecondsDefault),
                fileName: "fx-rec-0.m4a",
                phase: .recording
            )
            return WatchManifest(activeRecording: active, recordings: [
                segment("fx-rec-3", conversation: "fx-conv-rec", hour: 8, minute: 40, durationMs: 6 * 60_000),
                segment("fx-rec-2", conversation: "fx-conv-rec", hour: 9, minute: 25, durationMs: 9 * 60_000),
                segment("fx-rec-1", conversation: "fx-conv-rec", hour: 10, minute: 8, durationMs: 15 * 60_000, state: .pendingSync)
            ])

        case .syncing:
            // 设计稿：正在送回 iPhone 3 / 5 段，剩 2 段。
            return WatchManifest(recordings: [
                segment("fx-sync-5", conversation: "fx-conv-sync", hour: 9, minute: 12, durationMs: 3 * 60_000 + 5_000),
                segment("fx-sync-4", conversation: "fx-conv-sync", hour: 10, minute: 2, durationMs: 5 * 60_000 + 40_000),
                segment("fx-sync-3", conversation: "fx-conv-sync", hour: 11, minute: 36, durationMs: 2 * 60_000 + 10_000),
                segment("fx-sync-2", conversation: "fx-conv-sync", hour: 12, minute: 4, durationMs: 14 * 60_000, state: .queued),
                segment("fx-sync-1", conversation: "fx-conv-sync", hour: 12, minute: 30, durationMs: 9 * 60_000, state: .pendingSync)
            ])

        case .done:
            // 设计稿：今天已存 5 段 · 46 分钟，最近三段 11:36 2:10 / 10:02 5:40 / 09:12 3:05。
            return WatchManifest(recordings: [
                segment("fx-done-5", conversation: "fx-conv-done", hour: 9, minute: 12, durationMs: 3 * 60_000 + 5_000),
                segment("fx-done-4", conversation: "fx-conv-done", hour: 10, minute: 2, durationMs: 5 * 60_000 + 40_000),
                segment("fx-done-3", conversation: "fx-conv-done", hour: 11, minute: 36, durationMs: 2 * 60_000 + 10_000),
                segment("fx-done-2", conversation: "fx-conv-done", hour: 8, minute: 20, durationMs: 20 * 60_000),
                segment("fx-done-1", conversation: "fx-conv-done", hour: 7, minute: 40, durationMs: 15 * 60_000 + 5_000)
            ])

        case .stopped:
            // 设计稿：12:04 来电打断，10:49 自动保存并停止，原件在表上。
            return WatchManifest(recordings: [
                segment("fx-stop-2", conversation: "fx-conv-stop", hour: 10, minute: 39, durationMs: 10 * 60_000 + 49_000),
                segment("fx-stop-1", conversation: "fx-conv-stop", hour: 12, minute: 4, durationMs: 4 * 60_000 + 30_000, state: .interrupted)
            ])

        case .lowBattery:
            // 告急屏要「正在录」，配合 `RB_AUTO_RECORD_SECONDS` 真起录；这里只给今日累计。
            return WatchManifest(recordings: [
                segment("fx-low-2", conversation: "fx-conv-low", hour: 9, minute: 12, durationMs: 20 * 60_000),
                segment("fx-low-1", conversation: "fx-conv-low", hour: 10, minute: 2, durationMs: 12 * 60_000)
            ])

        case .settings:
            // 设置页要：原件占用、可删 3 条、待传 2 段。
            return WatchManifest(recordings: [
                segment("fx-set-5", conversation: "fx-conv-set", hour: 9, minute: 12, durationMs: 3 * 60_000),
                segment("fx-set-4", conversation: "fx-conv-set", hour: 9, minute: 30, durationMs: 4 * 60_000),
                segment("fx-set-3", conversation: "fx-conv-set", hour: 10, minute: 2, durationMs: 5 * 60_000),
                segment("fx-set-2", conversation: "fx-conv-set", hour: 10, minute: 40, durationMs: 6 * 60_000, state: .queued),
                segment("fx-set-1", conversation: "fx-conv-set", hour: 11, minute: 10, durationMs: 2 * 60_000, state: .pendingSync)
            ])
        }
    }

    // MARK: - 边界压测（`RB_WATCH_STRESS=1`）

    /// 压测开关。开启后 `makeStressManifest` 顶替场景夹具：数值取手表可能遇到的极限，
    /// 界面仍走 `WatchTodaySummary` / `WatchScreenResolver` 真算，压出来的是产品代码的
    /// 真实反应，不是排版里写死的字。**只在这里造假数字，产品逻辑一行不改。**
    static var wantsStress: Bool {
        guard let raw = ProcessInfo.processInfo.environment["RB_WATCH_STRESS"]?.lowercased() else { return false }
        return raw == "1" || raw == "true" || raw == "yes"
    }

    private enum Stress {
        /// 段数口径是「段 = 已传 + 待传」：要求里的「今日 88 段」与「已传 88 + 待传 12」互斥，
        /// 压测取更宽的 100 段（88 已传 + 12 待传），把「段数」那一行顶到三位数。
        static let segmentCount = 100
        /// 今日累计 12 小时 34 分。
        static let totalMs = 12 * 3_600_000 + 34 * 60_000
        /// 最新三段（索引 0 最旧、`segmentCount - 1` 最新）：01:59:59 / 02:00:00 / 00:00:07。
        static let newestDurations = [7_199_000, 7_200_000, 7_000]
        /// 待传段：索引 15…26 共 12 段，避开最新三段，保证最近一次会话是「已送完」。
        static let pendingRange = 15...26
    }

    private static func makeStressManifest(scenario: Scenario, now: Date) -> WatchManifest {
        var calendar = Calendar.current
        calendar.timeZone = .current
        let startOfDay = calendar.startOfDay(for: now)
        // 首段 07:05 起，最新一段落在 now 前 1 分钟，100 段均分这段窗口。
        let firstAt = calendar.date(byAdding: .minute, value: 7 * 60 + 5, to: startOfDay) ?? now
        let lastAt = now.addingTimeInterval(-60)
        let span = max(lastAt.timeIntervalSince(firstAt), Double(Stress.segmentCount - 1))
        let step = span / Double(Stress.segmentCount - 1)

        // 时长：最新三段固定，其余 96 段 5:18、另有 1 段 5:06 —— 合计正好 45_240_000ms。
        var durations = Array(repeating: 318_000, count: Stress.segmentCount)
        durations[0] = 306_000
        for (offset, value) in Stress.newestDurations.enumerated() {
            durations[Stress.segmentCount - Stress.newestDurations.count + offset] = value
        }

        func conversation(of index: Int) -> String {
            switch index {
            case ..<40: return "fx-stress-old-1"
            case ..<70: return "fx-stress-old-2"
            default: return "fx-stress-now"
            }
        }

        // 待传/失败/被打断的落点逐屏微调，总数始终 12 段待传 + 88 段已传。
        var pending = Set(Stress.pendingRange)
        var failed: Set<Int> = [20]
        var interrupted: Int?

        switch scenario {
        case .stopped:
            // 最新一段被打断：它也计入待传，所以从 pendingRange 里让出一个名额。
            pending = Set(15...25)
            interrupted = Stress.segmentCount - 1
        case .syncing:
            // 最近一次会话（索引 70…99）留 4 段没送到 → 传输中 87%、剩 4 段。
            pending = Set(15...22).union([96, 97, 98, 99])
        case .idle, .recording, .done, .lowBattery, .settings:
            break
        }

        // 「全部记录」子页：让最宽的一行（时长 + 重试 + 删除，失败段还要隐掉时刻）排进首屏。
        if wantsRecordsRoute {
            // 只让第二新的那一段（2:00:00）失败：这样「最长时长 1:59:59 + 时刻」
            // 和「失败行隐掉时刻」两种最宽的行会同时出现在首屏。
            pending = Set(15...24).union([97, 98])
            failed = [98]
        }

        var recordings: [WatchRecording] = []
        recordings.reserveCapacity(Stress.segmentCount)
        for index in 0..<Stress.segmentCount {
            let state: WatchRecordingState
            if interrupted == index {
                state = .interrupted
            } else if pending.contains(index) {
                state = failed.contains(index) ? .syncFailed : .pendingSync
            } else {
                state = .storedOnPhone
            }
            let durationMs = durations[index]
            let id = String(format: "fx-stress-%03d", index)
            recordings.append(WatchRecording(
                localId: id,
                conversationId: conversation(of: index),
                recordedAt: firstAt.addingTimeInterval(step * Double(index)),
                fileName: "\(id).m4a",
                // 表上攒满 12 小时 34 分原件的极端情形：合计 4.3GB 级，设置页走「x.x GB」支路。
                fileSize: Int64(durationMs) * 96,
                durationMs: durationMs,
                sha256: "fixture-\(id)",
                state: state,
                retryAttempt: 0,
                nextRetryAt: nil,
                lastError: failed.contains(index) ? "invalid_audio" : nil,
                failureIsPermanent: false
            ))
        }

        var active: WatchActiveRecording?
        if scenario == .recording || scenario == .lowBattery {
            active = WatchActiveRecording(
                localId: "fx-stress-active",
                conversationId: "fx-stress-now",
                recordedAt: now.addingTimeInterval(-Self.activeSecondsDefault),
                fileName: "fx-stress-active.m4a",
                phase: .recording
            )
        }
        return WatchManifest(activeRecording: active, recordings: recordings)
    }
}
#endif
