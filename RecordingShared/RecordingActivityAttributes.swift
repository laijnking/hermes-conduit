import ActivityKit
import Foundation
import os

/// 录音期间常驻的 Live Activity 描述（方案 43 §6 S1）。
///
/// 这个文件同时编进 **App** 与 **控制中心 widget 扩展**：
/// - App 进程用 `RecordingLiveActivity` 请求 / 结束活动；
/// - 扩展进程用同一份 `ActivityAttributes` 渲染锁屏卡片与灵动岛。
///
/// 为什么必须有它：`AudioRecordingIntent` 只告诉系统"我这个 App 会录音"，
/// 系统允许 App 在不跳前台的情况下占用麦克风；而录制期间保持一条 Live Activity
/// 是"用户看得见正在录"的可见性契约（方案 43 §6 S1、§9 验收）。
/// App 一旦被系统挂起/杀掉，活动也必须跟着收尾，否则留僵尸卡片。
///
/// 时长为什么不推送更新：`ContentState` 只在开始/文案变化时更新一次，
/// 卡片上的秒数交给 `Text(startedAt, style: .timer)` 由系统自己走秒，
/// 既不耗电也不需要 `NSSupportsLiveActivitiesFrequentUpdates`。
struct RecordingActivityAttributes: ActivityAttributes {
    /// 每条录音一份状态：目前只有提示文案会变（例如"正在上传"）。
    struct ContentState: Codable, Hashable {
        var hint: String
    }

    /// 录音本地 id（小写 UUID 字符串）。停止时按它对账，避免把下一次录音的活动关掉。
    var recordingId: String
    /// 录音开始时刻：卡片上的"录音中 · 00:12"由系统按它自行计时。
    var startedAt: Date
}

/// 唯一一处创建 / 结束录音 Live Activity 的地方。
///
/// 三条约束，每条都对应一个真实的失败模式：
/// 1. **同一时刻只允许一条活动**：先结束残留活动再请求新的，避免同一条录音叠两张卡片。
/// 2. **扩展进程里绝不请求活动**：`Activity.request` 只有宿主 App 能调；
///    意图文件两个 target 都编，所以这里用 bundle 后缀（`.appex`）做运行期闸门，
///    扩展侧调用一律变成 no-op，绝不因为"控制中心那份意图在扩展里跑"而抛异常。
/// 3. **任何失败都不往上抛**：活动起不来不应该让已经开始的录音白丢；
///    只记一条日志，由 App 侧继续录音，失败的可见性在验收时暴露（方案 43 §11）。
@available(iOS 16.1, *)
enum RecordingLiveActivity {
    private static let log = Logger(subsystem: "com.liuaj.recordbean", category: "liveactivity")

    /// 卡片上固定的一句话提示（占位）：「停止后自动上传」是这颗按钮最需要被知道的后果。
    static let defaultHint = "停止后自动上传到 Mac 转写"

    /// 当前进程是不是 App 扩展（.appex）。扩展里不能 request / end 活动。
    private static var isExtensionProcess: Bool {
        Bundle.main.bundleURL.pathExtension == "appex"
    }

    /// 开始录音后立刻挂一条活动。返回是否真的挂上了（false 表示系统关掉了实时活动，不影响录音）。
    @discardableResult
    @MainActor
    static func start(
        startedAt: Date = Date(),
        hint: String = defaultHint
    ) async -> Bool {
        guard !isExtensionProcess else { return false }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            log.error("实时活动被系统关闭，录音继续但不显示卡片")
            return false
        }
        // 先收掉上一条（正常流程不会有，崩溃恢复/并发点击时会有）。
        // 必须 await 收干净再 request：并发 Task 会把刚建的新活动一起关掉。
        let stale = Activity<RecordingActivityAttributes>.activities
        if !stale.isEmpty {
            log.info("结束 \(stale.count, privacy: .public) 条残留活动后再起新的")
            await endAll()
        }
        // recordingId 只用来给卡片一个稳定标识（日志/对账），不参与业务起停：
        // 手机同一时刻只有一段录音，所以停止时整条收掉即可。
        let attributes = RecordingActivityAttributes(
            recordingId: UUID().uuidString.lowercased(),
            startedAt: startedAt
        )
        let content = ActivityContent(
            state: RecordingActivityAttributes.ContentState(hint: hint),
            staleDate: nil
        )
        do {
            _ = try Activity<RecordingActivityAttributes>.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            log.info("实时活动已开始 id=\(attributes.recordingId, privacy: .public)")
            return true
        } catch {
            log.error("实时活动请求失败：\(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// 停止 / 失败 / 异常收尾：结束活动。`recordingId` 传 nil 时结束全部。
    @MainActor
    static func end(recordingId: String? = nil) async {
        guard !isExtensionProcess else { return }
        let matching = Activity<RecordingActivityAttributes>.activities.filter { activity in
            guard let recordingId else { return true }
            return activity.attributes.recordingId == recordingId
        }
        for activity in matching {
            await activity.end(nil, dismissalPolicy: .immediate)
            log.info("实时活动已结束 id=\(activity.attributes.recordingId, privacy: .public)")
        }
    }

    /// 只收掉"比 `cutoff` 还早"的活动：冷启动对账用。
    /// 必须按时间比较而不是直接 `endAll()`——意图拉起的进程会在同一轮里先跑冷启动对账、
    /// 再执行 `perform()` 建新活动，无条件清全会把刚建的卡片一起关掉。
    @MainActor
    static func endStale(before cutoff: Date) async {
        guard !isExtensionProcess else { return }
        for activity in Activity<RecordingActivityAttributes>.activities
        where activity.attributes.startedAt < cutoff {
            await activity.end(nil, dismissalPolicy: .immediate)
            log.info("收掉上次进程残留的活动 id=\(activity.attributes.recordingId, privacy: .public)")
        }
    }

    /// 兜底收尾：不管当前上下文是谁，把所有录音活动清掉（意图失败、停录都用这个）。
    @MainActor
    static func endAll() async {
        await end(recordingId: nil)
    }
}
