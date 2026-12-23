import ActivityKit
import SwiftUI
import WidgetKit

/// 录制期间的 Live Activity（方案 43 §6 S1）。
///
/// 作用有两个，缺一不可：
/// 1. **可见性**：录音在后台进行，人必须一眼看到"正在录 + 已经录了多久"，
///    否则没法判断按下控制中心那颗钮到底有没有生效；
/// 2. **系统契约**：App 采纳 `AudioRecordingIntent` 后，录制期间保持一条活动
///    是"后台占着麦克风"的正当性凭证；停止/失败必须立刻收掉，不能留僵尸卡片。
///
/// 时长不走推送：`Text(startedAt, style: .timer)` 由系统自己走秒，
/// 因此这里不需要 `NSSupportsLiveActivitiesFrequentUpdates`，也不耗电。
struct RecordingLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingActivityAttributes.self) { context in
            RecordingActivityLockScreenView(context: context)
                .activityBackgroundTint(Color.black.opacity(0.62))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    RecordingDot()
                        .padding(.leading, 2)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("录音中")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        RecordingElapsedText(startedAt: context.attributes.startedAt)
                            .font(.system(.body, design: .rounded).weight(.semibold))
                            .monospacedDigit()
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    // 停止是最常用的动作，给一条深链直接到 App 的停录入口。
                    Link(destination: RecordingActivityDeepLink.stop) {
                        Label("停止", systemImage: "stop.circle.fill")
                            .labelStyle(.iconOnly)
                            .font(.title3)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.hint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } compactLeading: {
                RecordingDot()
            } compactTrailing: {
                RecordingElapsedText(startedAt: context.attributes.startedAt)
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
            } minimal: {
                RecordingDot()
            }
            .keylineTint(.red)
        }
    }
}

/// 锁屏 / 通知中心里的卡片：录音中 · 时长 + 一句后果提示。
private struct RecordingActivityLockScreenView: View {
    let context: ActivityViewContext<RecordingActivityAttributes>

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            RecordingDot()
                .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("录音中")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    RecordingElapsedText(startedAt: context.attributes.startedAt)
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
                Text(context.state.hint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        // 点卡片任意位置 → 打开 App 的录音入口；正在录时起录是空操作，不会重开一段。
        .widgetURL(RecordingActivityDeepLink.record)
    }
}

/// 呼吸红点：静止画面上让人确认"真的在录"，而不是一张不会动的图。
private struct RecordingDot: View {
    var body: some View {
        Circle()
            .fill(Color.red)
            .frame(width: 10, height: 10)
            .overlay {
                Circle()
                    .stroke(Color.red.opacity(0.45), lineWidth: 2)
                    .scaleEffect(1.8)
            }
    }
}

/// `Text(_, style: .timer)` 自走秒：不靠 App 每秒更新，锁屏和灵动岛都不掉电。
private struct RecordingElapsedText: View {
    let startedAt: Date

    var body: some View {
        Text(startedAt, style: .timer)
    }
}

/// Live Activity 里能用的两条深链（复用 App 注册的 `recordbean-conduit://` scheme）。
enum RecordingActivityDeepLink {
    static let record = URL(string: "recordbean-conduit://record")!
    static let stop = URL(string: "recordbean-conduit://stop")!
}
