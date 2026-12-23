import AppIntents
import Foundation

/// 手表意图与前台 App 之间的交接：意图只写一个「下次打开 App 该做什么」，真正录音由前台 App 做。
/// watchOS 10 拿不到后台麦克风（`AudioRecordingIntent` 要 watchOS 11+），所以 `openAppWhenRun = true`
/// 是这条链路的一部分，不是可以关掉的开关——点意图 = 打开 App，随后由「打开即录」（方案 43 §6-S2）接上。
enum WatchPendingAction: String {
    static let defaultsKey = "rb.watch.pendingIntentAction"
    /// 意图刚要求「停止」的时间戳。打开即录必须先看它：否则点了「停止录音」→ App 打开 →
    /// 自动起录，用户得到的结果正好相反（见 `WatchAutoStartPolicy.shouldAutoStart`）。
    static let stopRequestedAtKey = "rb.watch.lastStopIntentAt"
    case start
    case stop

    static func schedule(_ action: WatchPendingAction) {
        let defaults = UserDefaults.standard
        defaults.set(action.rawValue, forKey: defaultsKey)
        if action == .stop {
            defaults.set(Date().timeIntervalSince1970, forKey: stopRequestedAtKey)
        }
    }

    /// 根视图启动/回前台时用来判断是否需要先进录音豆页（不消费动作）。
    static var hasPending: Bool {
        UserDefaults.standard.string(forKey: defaultsKey) != nil
    }

    static func consume() -> WatchPendingAction? {
        let defaults = UserDefaults.standard
        guard let raw = defaults.string(forKey: defaultsKey) else { return nil }
        defaults.removeObject(forKey: defaultsKey)
        return WatchPendingAction(rawValue: raw)
    }

    /// 最近一次「停止录音」意图的时间。不消费：它只用于短时间窗内压制打开即录。
    static func lastStopRequestedAt() -> Date? {
        guard let raw = UserDefaults.standard.object(forKey: stopRequestedAtKey) as? Double else { return nil }
        return Date(timeIntervalSince1970: raw)
    }
}

struct StartWatchRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Watch 开始录音"
    static let description = IntentDescription("打开录音豆 Watch App，由前台 App 请求权限并开始录音。")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        WatchPendingAction.schedule(.start)
        return .result()
    }
}

struct StopWatchRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Watch 停止录音"
    static let description = IntentDescription("打开录音豆 Watch App，由前台 App 停止并保存录音。")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        WatchPendingAction.schedule(.stop)
        return .result()
    }
}

/// 一个 App 只允许一个 `AppShortcutsProvider`；`ConduitWatchShortcuts` 已占用该协议，
/// 且本次不允许改那个文件。这里保留录音意图与短语清单，供后续合并进主 provider，
/// 不再声明第二个 provider（否则 AppIntents 元数据抽取失败）。
enum RecorderBeanWatchShortcuts {
    static var appShortcuts: [AppShortcut] {
        return [
        AppShortcut(
            intent: StartWatchRecordingIntent(),
            phrases: [
                "用\(.applicationName)开始录音",
                "\(.applicationName)开始录音"
            ],
            shortTitle: "Watch 开始录音",
            systemImageName: "mic.fill"
        ),
        AppShortcut(
            intent: StopWatchRecordingIntent(),
            phrases: [
                "用\(.applicationName)停止录音",
                "\(.applicationName)停止录音"
            ],
            shortTitle: "Watch 停止录音",
            systemImageName: "stop.fill"
        )
        ]
    }
}
