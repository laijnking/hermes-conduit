import SwiftUI
import WidgetKit

/// 表盘「录音状态」复杂功能（方案 43 §6 M1）。
///
/// 只做两件事：**看得见**（今天几段 / 最近一段什么时候 / 在不在录）和**点得动**
/// （`.widgetURL(conduitwatch://watch-record)` → 打开 ConduitWatch 的录音豆页 → S2「打开即录」接管）。
/// 这里不写任何起录代码，也不在扩展里开麦克风。
///
/// 数据来自 App Group 里的快照（`WatchComplicationBridge`）。拿不到快照就退化成静态文案，
/// 绝不编造段数——表盘上说「今天 3 段」必须真的是 3 段。
struct RecorderBeanWatchComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: WatchComplicationBridge.widgetKind,
            provider: WatchComplicationProvider()
        ) { entry in
            WatchComplicationContent(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
                .widgetURL(RBWatchComplicationDeepLink.url)
        }
        .configurationDisplayName("录音豆")
        .description("今天录了几段、最近一段是什么时候；点一下打开就开录。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

/// ConduitWatch/Info.plist 注册的 Watch URL scheme 是 `conduitwatch`；
/// 与 App 内 `RBWatchDeepLink` 保持一致（SharedWatch 的旧常量留给旧单测，不改）。
private enum RBWatchComplicationDeepLink {
    static let url = URL(string: "conduitwatch://watch-record")!
}

@main
struct RecorderBeanWatchWidgetBundle: WidgetBundle {
    var body: some Widget {
        RecorderBeanWatchComplication()
    }
}

// MARK: - 时间线

struct WatchComplicationEntry: TimelineEntry {
    let date: Date
    let snapshot: WatchComplicationSnapshot?

    static func placeholder() -> WatchComplicationEntry {
        WatchComplicationEntry(
            date: Date(),
            snapshot: WatchComplicationSnapshot(
                schemaVersion: WatchComplicationSnapshot.currentSchemaVersion,
                generatedAt: Date(),
                isRecording: false,
                recordedTodayCount: 3,
                lastRecordedAt: Date().addingTimeInterval(-3600),
                pendingSyncCount: 1
            )
        )
    }
}

struct WatchComplicationProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchComplicationEntry {
        .placeholder()
    }

    func getSnapshot(
        in context: Context,
        completion: @escaping (WatchComplicationEntry) -> Void
    ) {
        let snapshot = WatchComplicationBridge.load()
        if snapshot == nil, context.isPreview {
            completion(.placeholder())
        } else {
            completion(WatchComplicationEntry(date: Date(), snapshot: snapshot))
        }
    }

    func getTimeline(
        in context: Context,
        completion: @escaping (Timeline<WatchComplicationEntry>) -> Void
    ) {
        let now = Date()
        let snapshot = WatchComplicationBridge.load()
        let entry = WatchComplicationEntry(date: now, snapshot: snapshot)
        // 录音中给 1 分钟，让「正在录」不至于显示成十分钟前的样子；
        // 空闲 15 分钟一次，配合 App 侧每次起停的 `reloadTimelines` 已经够。
        // SE 一代没有常亮屏，系统会自己决定实际刷新时点（方案 43 §11 已列为未验证）。
        let interval: TimeInterval = snapshot?.isRecording == true ? 60 : 15 * 60
        completion(Timeline(entries: [entry], policy: .after(now.addingTimeInterval(interval))))
    }
}

// MARK: - 界面

private struct WatchComplicationContent: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchComplicationEntry

    var body: some View {
        switch family {
        case .accessoryRectangular:
            RectangularComplication(entry: entry)
        default:
            CircularComplication(entry: entry)
        }
    }
}

/// 圆形：今天几段的圆环 + 数字。录音中圆环变红并在右上角点一颗红点。
private struct CircularComplication: View {
    let entry: WatchComplicationEntry

    private var todayCount: Int {
        entry.snapshot?.recordedTodayCount(on: entry.date) ?? 0
    }

    private var isRecording: Bool {
        entry.snapshot?.isRecording ?? false
    }

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            if entry.snapshot == nil {
                // 退化态：从来没写过快照（App 没打开过 / App Group 不可用）。
                Text("未录")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            } else {
                Circle()
                    .stroke(Color.secondary.opacity(0.3), lineWidth: 3)
                if todayCount > 0 {
                    Circle()
                        .trim(from: 0, to: min(1, Double(todayCount) / Double(WatchComplicationSnapshot.maximumRingSegments)))
                        .stroke(
                            isRecording ? Color.red : Color.primary,
                            style: StrokeStyle(lineWidth: 3, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                }
                VStack(spacing: -2) {
                    Text("\(todayCount)")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text("段")
                        .font(.system(size: 8))
                        .foregroundStyle(.secondary)
                }
                if isRecording {
                    VStack {
                        HStack {
                            Spacer()
                            Circle()
                                .fill(Color.red)
                                .frame(width: 6, height: 6)
                        }
                        Spacer()
                    }
                    .padding(2)
                }
            }
        }
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        guard entry.snapshot != nil else { return "录音豆，还没有今日录音记录" }
        let base = "今天 \(todayCount) 段"
        return isRecording ? "正在录音，\(base)" : base
    }
}

/// 长方形：一行主要事实 + 一行下一步提示。
private struct RectangularComplication: View {
    let entry: WatchComplicationEntry

    private var todayCount: Int {
        entry.snapshot?.recordedTodayCount(on: entry.date) ?? 0
    }

    private var isRecording: Bool {
        entry.snapshot?.isRecording ?? false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let snapshot = entry.snapshot {
                Text("今天 \(todayCount) 段 · 最近 \(recentText(snapshot.lastRecordedAt))")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(subtitle(pendingSyncCount: snapshot.pendingSyncCount))
                    .font(.system(size: 10))
                    .foregroundStyle(isRecording ? Color.red : Color.secondary)
                    .lineLimit(1)
            } else {
                Text("录音豆 · 点开即录")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text("还没有今日数据")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func subtitle(pendingSyncCount: Int) -> String {
        if isRecording { return "录音中 · 点开继续录" }
        if pendingSyncCount > 0 { return "待传 \(pendingSyncCount) 段" }
        return "点开即录"
    }

    private func recentText(_ date: Date?) -> String {
        guard let date else { return "—" }
        return date.formatted(.dateTime.hour().minute())
    }
}
