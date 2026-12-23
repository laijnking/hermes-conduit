import Combine
import Foundation
import UserNotifications
import WatchKit

@MainActor
final class WatchAppModel: ObservableObject {
    let store: WatchRecordingStore
    private let recorder = WatchAudioRecorder()
    private let transfer = WatchConnectivityService()
    /// 打断后自动续录（方案 43 §6-M2）。判定与退避都在这条链路里，界面只读 `store.autoResumeStatus`。
    private let autoResume: WatchAutoResumeRunner
    /// 合并进 ConduitWatch 后由根视图（深链 / Siri 意图）请求切到录音豆页面。
    @Published var openRecordingBeanRequest = false

    init() {
#if DEBUG
        // 抓图夹具：在 store 读 manifest 之前落盘，随后走的是产品的真实计算路径。
        WatchScreenshotFixture.installIfRequested()
#endif
        let store = WatchRecordingStore(
            recorder: recorder,
            transfer: transfer,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1",
            durationInspector: WatchAudioRecorder.duration(of:),
            haptic: { success in
                WKInterfaceDevice.current().play(success ? .success : .failure)
            }
        )
        self.store = store
        transfer.store = store
        let autoResume = WatchAutoResumeRunner(
            store: store,
            haptic: { kind in
                switch kind {
                case .click: WKInterfaceDevice.current().play(.click)
                case .retry: WKInterfaceDevice.current().play(.retry)
                }
            },
            remindUser: { WatchAutoResumeReminder.post() },
            batteryLevel: { Double(WKInterfaceDevice.current().batteryLevel) },
            lastStopIntentAt: { WatchPendingAction.lastStopRequestedAt() }
        )
        self.autoResume = autoResume
        recorder.onInterruption = { [weak autoResume] in autoResume?.interruptionBegan() }
        recorder.onInterruptionEnded = { [weak autoResume] shouldResume in
            autoResume?.interruptionEnded(shouldResume: shouldResume)
        }
        recorder.onEnded = { [weak store] in store?.handleRecordingEnded() }
        store.activate()
        // 没有通知权限也照样跑：提醒退化成触觉 + 首屏那行「被打断，点一下继续」，不崩。
#if DEBUG
        // 抓图夹具运行时不弹系统授权框，否则截到的是弹框而不是界面。
        if WatchScreenshotFixture.requested == nil {
            WatchAutoResumeReminder.requestAuthorization()
        } else {
            // 抓图模式：留个痕迹，方便查「到底有没有走到跳过授权这一步」。
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try? "skipped".write(to: dir.appendingPathComponent("perm-skipped.txt"), atomically: true, encoding: .utf8)
        }
#else
        WatchAutoResumeReminder.requestAuthorization()
#endif
    }

    func requestOpenRecordingBean() {
        openRecordingBeanRequest = true
    }

    func consumeOpenRecordingBeanRequest() {
        openRecordingBeanRequest = false
    }

    func consumePendingAction() {
        switch WatchPendingAction.consume() {
        case .start:
            Task { await store.start() }
        case .stop:
            // 写 `rb.watch.lastStopIntentAt` 的那一步在意图里；这里补记界面侧的停止时间，
            // 让打断续录的压制窗口对"点意图停止"和"点界面停止"口径一致。
            store.stop()
        case nil:
            break
        }
    }
}

/// 手表本地通知（方案 43 §6-M2 的「追着提醒」）。没授权就静默降级，绝不因为通知失败影响录音状态机。
enum WatchAutoResumeReminder {
    static let identifier = "rb.watch.autoResumeReminder"
    /// `UNUserNotificationCenter.delegate` 是 weak 的，必须自己持有，否则前台时通知不显示。
    private static let delegate = ForegroundDelegate()

    static func requestAuthorization() {
        let center = UNUserNotificationCenter.current()
        // 打断结束时人往往正看着表，前台也要弹出来。
        center.delegate = delegate
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post() {
#if DEBUG
        // 抓图夹具运行时不投递通知：watchOS 会在首次投递时弹「想给你发送通知」，
        // 那个系统弹框会盖住整屏，导致截图全废（2026-12-14 实测）。
        if WatchScreenshotFixture.requested != nil { return }
#endif
        let content = UNMutableNotificationContent()
        content.title = WatchAutoResumePolicy.reminderTitle
        content.body = WatchAutoResumePolicy.reminderBody
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    private final class ForegroundDelegate: NSObject, UNUserNotificationCenterDelegate {
        func userNotificationCenter(
            _ center: UNUserNotificationCenter,
            willPresent notification: UNNotification,
            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
        ) {
            completionHandler([.banner, .sound])
        }
    }
}
