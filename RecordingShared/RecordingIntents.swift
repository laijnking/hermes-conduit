import ActivityKit
import AppIntents
import Foundation
import os
import SwiftUI

/// 所有入口共用的"起停意图"落地层。三条入口各走各的，但最终都落到同一处起停实现：
/// - Siri / 快捷指令 / 控制中心：`StartRecordingIntent` / `StopRecordingIntent`
/// - 冷启动：`ContentView.onAppear` 用 `consume()` 补消费
/// - 热启动：`request(_:)` 直接发 `.rbRecordingIntent` 通知，前台立刻消费
/// - 外部直接点开 `recordbean://record|stop` 链接：`action(from:)` + `onOpenURL`
///
/// 这些都是**同一进程**内的投递，不依赖 App Group（App 与 Widget 扩展没有 App Group）。
/// 这个文件同时编进 App 与 Widget 扩展，不能引用只在 App 里存在的类型。
enum RecordingIntentBridge {
    enum Action: String {
        case start
        case stop
    }

    static let defaultsKey = "rb.pendingIntentAction"

    /// App 进程内的唯一起录投递点：写 defaults（冷启动用）+ 发通知（热启动用）。
    /// `notifying: false` 只给单元测试单测默认值那一半行为。
    static func request(_ action: Action, notifying: Bool = true) {
        UserDefaults.standard.set(action.rawValue, forKey: defaultsKey)
        guard notifying else { return }
        NotificationCenter.default.post(name: .rbRecordingIntent, object: nil)
    }

    /// 取出并清空待执行动作；只返回一次，避免重复触发。
    static func consume() -> Action? {
        guard
            let raw = UserDefaults.standard.string(forKey: defaultsKey),
            let action = Action(rawValue: raw)
        else {
            return nil
        }
        UserDefaults.standard.removeObject(forKey: defaultsKey)
        return action
    }

    /// 清掉还没被消费的待执行动作。意图自己已经起录成功时必须调它，
    /// 否则这条 defaults 会在下次打开 App 时被 `ContentView.onAppear` 再消费一次。
    static func discardPendingAction() {
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }

    static func url(for action: Action) -> URL {
        URL(string: action == .start ? "recordbean-conduit://record" : "recordbean-conduit://stop")!
    }

    /// `recordbean-conduit://record`（兼容旧 `recordbean://`）→ .start，
    /// `recordbean-conduit://stop` → .stop。
    static func action(from url: URL) -> Action? {
        let scheme = url.scheme?.lowercased()
        guard scheme == "recordbean" || scheme == "recordbean-conduit" else { return nil }
        let target = (url.host ?? url.path).lowercased()
        switch target {
        case "record", "start", "":
            return .start
        case "stop":
            return .stop
        default:
            return nil
        }
    }
}

extension Notification.Name {
    /// 已经在前台的 App 收到这个通知后就该去消费待执行动作。
    static let rbRecordingIntent = Notification.Name("rb.recordingIntent")
}

// MARK: - 后台起停的执行端（App 注入）

/// App 侧注入的**真**起停能力（方案 43 §6 S1）。
///
/// 为什么要这一层：意图在 `openAppWhenRun = false` 时于**后台启动的 App 进程**里执行，
/// 而 `RecordingStore` / `AudioRecorder` 是 `RecorderBeanApp` 里 `@StateObject` 创建的实例，
/// 不在共享层可达；`Shared/` 又同时编进 Widget 扩展，不能直接引用 App-only 类型。
/// 所以由 App 在启动时把"怎么起、怎么停"注册进来，意图只负责调用它 + 管 Live Activity。
///
/// 没注册时（例如意图由扩展进程执行、或 App 尚未启动完成）意图退化为旧的
/// "写 pending action + 发通知"通路，绝不假装录音已经开始。
struct RecordingIntentHandlers {
    /// 真的开始录音。
    /// - `true`：这次新起了一段录音；
    /// - `false`：本来就在录，空操作（不算失败，屏幕上的计时不该被重置）；
    /// - `throws`：被拒绝或起录失败（录音卡占着麦克风、音频会话起不来），
    ///   错误信息要能显示给人看——绝不能悄悄吞掉让人以为在录。
    var beginRecording: @MainActor () async throws -> Bool
    /// 真的停止录音（不在录时是空操作），并把这一段落库 + 排队上传。
    var endRecording: @MainActor () async -> Void
    /// 当前是否在录音（用于"重复按开始"去重，不重复建第二段）。
    var isRecording: @MainActor () -> Bool
}

/// 起录被拒绝 / 失败时抛出的错误：意图会把它交给系统显示，
/// 同时自己先收掉 Live Activity（失败不能留一张"录音中"的僵尸卡片）。
enum RecordingIntentFailure: LocalizedError {
    case notStarted(String)

    var errorDescription: String? {
        switch self {
        case .notStarted(let reason): reason
        }
    }
}

/// App 启动时写入一次；默认 nil（未接入时走旧通路）。
@MainActor
enum RecordingIntentRuntime {
    static var handlers: RecordingIntentHandlers?

    static func install(_ handlers: RecordingIntentHandlers?) {
        self.handlers = handlers
    }
}

// MARK: - App Intents

/// 三个入口（Siri / 快捷指令 / 控制中心）共用同一对意图。
///
/// 三条硬约束，都是真机踩出来的：
/// 1. **意图必须同时属于 App 与 Widget 扩展两个 target**（本项目放在 `Shared/`，两边都编）。
///    只编进扩展时 `openAppWhenRun` 会被系统拒掉：真机点控制中心按钮表现为"按了没反应"，
///    Console 里是 `LNActionExecutorErrorDomain error 2018`。Apple 论坛 758637 给出的解法
///    就是"control 文件必须与 App target 一起勾选"。
/// 2. **不要用 `OpenURLIntent`，也不要用 `EnvironmentValues().openURL`**。
///    前者按 Apple 文档只支持 universal link；后者在意图里凭空 new 一个
///    `EnvironmentValues()` 拿不到真实环境，是空实现。两种写法在控制中心里都是静默失败。
/// 3. **`openAppWhenRun = false` 之后必须自己把录音真正起起来**（见下）。
///
/// 关于第 3 条（方案 43 §6 S1）：这两个意图采纳 `AudioRecordingIntent`（iOS 18+），
/// 表明"这个 App 会录音"，系统因此允许意图在后台启动 App 进程时就占用麦克风并显示录音指示。
/// 但后台启动不保证 SwiftUI 视图 `onAppear` 执行，所以 `perform()` 不能再只写 defaults：
/// 有注入的执行端就直接起录，并同步挂一条 Live Activity（录制期间的可见性契约）；
/// 没有执行端才退化回旧通路（旧通路只在 App 已在前台时立刻生效）。
@MainActor
private func handOffToApp(_ action: RecordingIntentBridge.Action) {
    RecordingIntentBridge.request(action)
}

/// 「开始录音」：Siri 说一句话 / 快捷指令点一下 / 控制中心按一下，**不跳前台**直接开始录音。
struct StartRecordingIntent: AudioRecordingIntent {
    static var title: LocalizedStringResource = "开始录音"
    static var description = IntentDescription("不打开 App 直接开始录音，停止后自动上传到 Mac 转写整理。")
    /// iOS 18 起由 `AudioRecordingIntent` 承接后台麦克风，录音不再需要 App 到前台。
    static var openAppWhenRun: Bool = false

    private static let log = Logger(subsystem: "com.liuaj.recordbean", category: "intent")

    @MainActor
    func perform() async throws -> some IntentResult {
        // 1) App 已注入执行端：真正起录，并保证"录音中"卡片跟着起来。
        if let handlers = RecordingIntentRuntime.handlers {
            let startedAt = Date()
            let started: Bool
            do {
                started = try await handlers.beginRecording()
            } catch {
                // 起录失败（权限被拒 / 音频会话失败 / 录音卡占着麦克风）：
                // 先把可能建过的活动收掉，再把错误抛给系统显示，不返回成功。
                Self.log.error("起录失败 error=\(error.localizedDescription, privacy: .public)")
                await RecordingLiveActivity.endAll()
                RecordingIntentBridge.discardPendingAction()
                throw error
            }
            if started {
                // 起录成功 → 旧的 pending action 必须清掉，否则下次开 App 会再触发一次。
                RecordingIntentBridge.discardPendingAction()
                if !(await RecordingLiveActivity.start(startedAt: startedAt)) {
                    // 录音已经在进行，卡片起不来只影响可见性，不该反过来把录音判失败；
                    // 但要留一条日志，方便解释"在录但锁屏没卡片"。
                    Self.log.error("录音已开始，但实时活动未能建立（可能被用户关了实时活动）")
                }
            } else if !handlers.isRecording() {
                // 执行端说"没起来"、又确实没在录：这不该被当成成功，
                // 否则用户按了按钮、屏幕没橙点、也没有任何提示。
                throw RecordingIntentFailure.notStarted("开始录音失败：录音器没有启动")
            }
            // 剩下的情况是"本来就在录"：不重复建段、不重置计时。
            // 也不在这里补建卡片——真实开始时刻在 App 侧，凭空用当前时间补一张
            // 会让"录音中 00:00"从错的地方开始计时。
            return .result()
        }
        // 2) 未注入执行端（扩展进程或 App 未完成启动）：退化旧通路，宁可不录也不假装录。
        //    这里必须留日志：否则真机上表现为"按了没反应"，且看不出是退化导致的。
        Self.log.notice("runtime_missing_fallback action=start")
        handOffToApp(.start)
        return .result()
    }
}

/// 「停止录音」：停止当前录音并走原有上传流程，同时收掉 Live Activity。
struct StopRecordingIntent: AudioRecordingIntent {
    static var title: LocalizedStringResource = "停止录音"
    static var description = IntentDescription("停止录音豆当前正在进行的录音并开始上传。")
    static var openAppWhenRun: Bool = false

    private static let log = Logger(subsystem: "com.liuaj.recordbean", category: "intent")

    @MainActor
    func perform() async throws -> some IntentResult {
        if let handlers = RecordingIntentRuntime.handlers {
            await handlers.endRecording()
            // 手机同一时刻只有一段录音，停完就把活动全部收掉（含崩溃残留）。
            await RecordingLiveActivity.endAll()
            RecordingIntentBridge.discardPendingAction()
            return .result()
        }
        Self.log.notice("runtime_missing_fallback action=stop")
        handOffToApp(.stop)
        await RecordingLiveActivity.endAll()
        return .result()
    }
}
