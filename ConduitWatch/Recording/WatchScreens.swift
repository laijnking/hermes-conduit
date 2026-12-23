import SwiftUI

// MARK: - 屏状态与判定

/// 手表首屏可能出现的六种状态（设计稿 8 屏里「表盘」「设置」不算首屏态）。
enum WatchScreenState: Equatable {
    case idle       // 待命
    case recording  // 录音中
    case syncing    // 传输中
    case done       // 已存 iPhone
    case stopped    // 被打断
    case lowBattery // 电量告急
}

/// 首屏状态的判定输入：**全部来自真实数据**，这里不造数、不猜。
extension WatchScreenState {
    /// 只用于无障碍标识与真机截图对照（`watch-state-<rawValue>`），不参与任何判定。
    var rawValue: String {
        switch self {
        case .idle: return "idle"
        case .recording: return "recording"
        case .syncing: return "syncing"
        case .done: return "done"
        case .stopped: return "stopped"
        case .lowBattery: return "low-battery"
        }
    }
}

struct WatchScreenInputs: Equatable {
    var isRecording: Bool
    var today: WatchTodaySummary.Today
    var battery: Double?
    var newestInterrupted: WatchRecording?
    var pendingCount: Int
    var sessionSent: Int
    var sessionTotal: Int
    /// 告急屏上点了「仍然继续」：本次录音不再弹回告急屏。
    var keepRecordingOnLowBattery: Bool = false
    /// 传输屏上点了「稍后再说」：本次会话未传完也不再挡着首屏。
    var postponedSession: Bool = false
    /// 最近一条已确认过（用户看过 / App 退到后台）：`done` 是一次性确认屏，确认过就回「待命」。
    var newestSettled: Bool = false
}

enum WatchScreenResolver {
    /// 判定顺序（改顺序等于改产品行为，别随手动）：
    /// 1. 在录音 → 电量 ≤20% 先报急，否则正常录音屏；
    /// 2. 最近一段是被打断的 → 被打断屏（它比「已存」更需要用户处理）；
    /// 3. 本次会话还有段没送到 iPhone（且没点「稍后再说」）→ 传输屏；
    /// 4. 今天录过、且最近一条还没确认过 → 已存屏（一次性确认）；
    /// 5. 都不满足 → 待命屏。
    static func resolve(_ inputs: WatchScreenInputs) -> WatchScreenState {
        if inputs.isRecording {
            let low = WatchBatteryGuard.isLow(level: inputs.battery) && !inputs.keepRecordingOnLowBattery
            return low ? .lowBattery : .recording
        }
        if inputs.newestInterrupted != nil {
            return .stopped
        }
        if inputs.pendingCount > 0,
           inputs.sessionTotal > 0,
           inputs.sessionSent < inputs.sessionTotal,
           !inputs.postponedSession {
            return .syncing
        }
        if inputs.today.segmentCount > 0, !inputs.newestSettled {
            return .done
        }
        return .idle
    }
}

extension WatchTodaySummary.Today {
    /// 大数字（「42」/「1」）：≥60 分钟时换成小时口径。
    var metricNumber: String {
        let minutes = totalMs / 60_000
        return minutes < 60 ? "\(minutes)" : "\(minutes / 60)"
    }

    /// 单位（「分」/「小时」）——可读性版只留一个字，写在 44pt 数字右边。
    var metricUnit: String {
        let minutes = totalMs / 60_000
        return minutes < 60 ? "分" : "小时"
    }

    /// 一行交代段数与起点：「5 段 · 10:50 起」。今天还没录过就只留段数。
    var segmentLine: String {
        guard let first = firstStartedAt else { return "\(segmentCount) 段" }
        return "\(segmentCount) 段 · \(WatchTimeText.hhmm(first)) 起"
    }
}

enum WatchTimeText {
    static func hhmm(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

// MARK: - 六屏共用的骨架

/// `.watch { padding: 0 16 16 }` + 每屏自带的 26pt 顶栏（可读性版）。
///
/// 内容一律「顶栏 →（居中）内容 → 底部按钮」三段：内容塞不下就砍字、删行、换图标，
/// **不许靠缩字号塞进去**（用户是老花眼）。
private struct WatchScreenScaffold<Content: View>: View {
    let topBarState: String
    let topBarDot: WatchTopBar.Dot
    @ViewBuilder var content: Content

    @Environment(\.watchOfflineHint) private var offlineHint

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WatchTopBar(state: topBarState, dot: topBarDot, offline: offlineHint)
            content
        }
        // `.watch { padding: 0 16px 16px }`：横向 16px 由根容器 `RBWatchRootView` 统一给
        //（它已 `.padding(.horizontal, Space.s4)`），这里再给就是双层缩进。
        .padding(.bottom, RBWatchTheme.Space.s2)
        // 设计稿的顶栏从画布 y=0 起；watchOS 会为右上角系统时间预留安全区，
        // 不在顶栏里吃掉它，六屏就会整体下移、按钮被挤到屏外。
        .ignoresSafeArea(edges: .top)
        .watchScreen()
    }
}

// MARK: - 待命

/// 待命屏：`今天` / 今日分钟 / 一段段数与起点 / 两颗图标计数 / 46pt「开始」。
struct WatchIdleScreen: View {
    let today: WatchTodaySummary.Today
    /// 本轮可读性改版把电量行从待命屏撤掉了（告急屏与 10% 自动停止仍在用这份读数）；
    /// 参数保留，调用方不用改，也不在界面里编数字。
    let battery: Double?
    let sentCount: Int
    let pendingCount: Int
    let onStart: () -> Void

    var body: some View {
        WatchScreenScaffold(
            topBarState: pendingCount > 0 ? "待传 \(pendingCount) 段" : "待命",
            topBarDot: pendingCount > 0 ? .syncing : .none
        ) {
            Spacer(minLength: 0)

            // 间距从 s2(6) 收到 s1(3)：可读性改版把字放大后，这一屏的
            // 「眉标 + 大数字 + 说明 + 两颗胶囊 + 46pt 开始」+ 顶栏 26 + 底距 6
            // 比 224pt 高约 9.5pt，实测「开始」按钮底边被屏沿切掉。
            // 只有 4 段内容，3pt 间隔靠字号/颜色分层仍然读得开（压测 2026-12-14）。
            VStack(alignment: .leading, spacing: RBWatchTheme.Space.s1) {
                VStack(alignment: .leading, spacing: RBWatchTheme.Space.s1) {
                    WatchEyebrow(text: "今天")

                    WatchMetric(number: today.metricNumber, unit: today.metricUnit)
                }
                // 读屏：眉标/数字/单位是三个 Text，会被念成「今天」「42」「分」三次停顿。
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("今天共 \(today.minuteText)")

                WatchSubText(
                    text: today.segmentLine,
                    highlight: today.firstStartedAt.map { WatchTimeText.hhmm($0) }
                )
                .accessibilityLabel(
                    "\(today.segmentCount) 段"
                    + (today.firstStartedAt.map { "，第一段 \(WatchTimeText.hhmm($0)) 开始" } ?? "")
                )

                // 图标 + 数字：绿箭头＝已送到 iPhone，金时钟＝还在表上等。
                HStack(spacing: RBWatchTheme.Space.s3) {
                    WatchCountTag(
                        systemName: "arrow.up.circle",
                        count: sentCount,
                        tint: RBWatchTheme.Palette.success,
                        accessibilityText: "已传 \(sentCount) 段"
                    )
                    if pendingCount > 0 {
                        WatchCountTag(
                            systemName: "clock",
                            count: pendingCount,
                            tint: RBWatchTheme.Palette.warning,
                            accessibilityText: "待传 \(pendingCount) 段"
                        )
                    }
                }
            }

            // 下限取 0 而不是 s2：高度吃紧时这块先让位，按钮才能落回底部安全区；
            // 有余量时它照旧和顶部 Spacer 平分空白。
            Spacer(minLength: 0)

            WatchActions {
                Button(action: onStart) {
                    WatchIconLabel(systemName: "mic.fill", text: "开始")
                }
                .buttonStyle(WatchPrimaryButtonStyle())
                .accessibilityIdentifier("watch-start-record")
            }
        }
    }
}

// MARK: - 录音中

/// 录音屏：顶栏「录音中」+ 红点 / 计时 / 一行今日与待传 / 46pt 红色圆钮 stop。
struct WatchRecordingScreen: View {
    let today: WatchTodaySummary.Today
    /// 本轮撤掉电量行（告急屏仍在用）；参数保留，调用方不用改。
    let battery: Double?
    let pendingCount: Int
    let canPin: Bool
    let onPin: () -> Void
    let onStop: () -> Void

    /// 「今天 30 分」；有压在表上的段才补「· 待传 2」。
    private var todayLine: String {
        let base = "今天 \(today.metricNumber)\(today.metricUnit)"
        return pendingCount > 0 ? "\(base) · 待传 \(pendingCount)" : base
    }

    var body: some View {
        WatchScreenScaffold(topBarState: "录音中", topBarDot: .recording) {
            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: RBWatchTheme.Space.s2) {
                WatchMetric(
                    number: WatchDurationText.clock(today.activeElapsedMs),
                    style: .timer,
                    tint: RBWatchTheme.Palette.rec
                )
                // 读屏：`3:45:12` 会被念成比例。整块合成一句「已录 3 小时 45 分」。
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("已录 \(WatchDurationText.spoken(today.activeElapsedMs))")

                WatchSubText(text: todayLine)
            }

            Spacer(minLength: RBWatchTheme.Space.s2)

            WatchActions {
                // 一颗 46pt 红圆钮：图标是动作，不再写「停止并保存」四个字。
                // `canPin` 为真时左侧再给一颗同等大小的圆形图标钮，语义与原来一致。
                ZStack {
                    if canPin {
                        HStack(spacing: RBWatchTheme.Space.s3) {
                            Button {
                                onPin()
                            } label: {
                                Image(systemName: "pin.fill")
                            }
                            .buttonStyle(WatchCircleButtonStyle(
                                fill: RBWatchTheme.Palette.surface,
                                ink: RBWatchTheme.Palette.primary
                            ))
                            .accessibilityLabel("标重点")
                            .accessibilityIdentifier("watch-pin-highlight")
                            Spacer(minLength: 0)
                        }
                    }
                    Button(action: onStop) {
                        Image(systemName: "stop.fill")
                    }
                    .buttonStyle(WatchCircleButtonStyle())
                    .accessibilityLabel("停止并保存")
                    .accessibilityIdentifier("watch-stop-record")
                }
                .frame(maxWidth: .infinity, minHeight: RBWatchTheme.Layout.button)
            }
        }
    }
}

// MARK: - 传输中

/// 传输屏：顶栏「送回 iPhone」/ 百分比大数字 / 6pt 进度条 / 剩几段 / ghost「稍后」。
struct WatchSyncingScreen: View {
    let sent: Int
    let total: Int
    let onLater: () -> Void

    private var remaining: Int { max(0, total - sent) }
    private var progress: Double { total > 0 ? Double(sent) / Double(total) : 0 }
    /// 真实进度换算的整数百分比（0…100），不另存一份数。
    private var percent: Int { Int((min(max(progress, 0), 1) * 100).rounded()) }

    var body: some View {
        WatchScreenScaffold(topBarState: "送回 iPhone", topBarDot: .syncing) {
            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: RBWatchTheme.Space.s2) {
                WatchMetric(number: "\(percent)", unit: "%")

                WatchProgressBar(progress: progress)
                    // 纯视觉进度条：进度语义已由下面那句「剩 N 段」和顶栏承担，
                    // 显式声明不可访问，免得将来被读成一个无信息的空焦点（a11y 审计 2026-12-14）。
                    .accessibilityHidden(true)

                WatchSubText(text: "剩 \(remaining) 段")
            }

            Spacer(minLength: RBWatchTheme.Space.s2)

            WatchActions {
                Button(action: onLater) {
                    WatchIconLabel(systemName: "hourglass", text: "稍后")
                }
                .buttonStyle(WatchGhostButtonStyle())
                .accessibilityIdentifier("watch-sync-later")
            }
        }
    }
}

// MARK: - 已存 iPhone

/// 已存屏：`已存 5 段` + 三行（时长 + 状态图标）+ ghost「返回」。
///
/// 行内不再写「已存 / 待传」：绿勾＝已送到 iPhone，金箭头＝还在表上等。
struct WatchDoneScreen: View {
    struct Row: Identifiable, Equatable {
        let id: String
        let time: String
        let duration: String
        let isSent: Bool
        /// 设计稿第三态（`.s--mac`「到 Mac」）：调用方知道更细的状态就传；
        /// 不传则按 `isSent` 推成「已存」/「待传」。默认值保证既有调用不用改。
        var status: String? = nil
        var statusColor: Color? = nil
    }

    let today: WatchTodaySummary.Today
    let rows: [Row]
    let onContinue: () -> Void

    private func title(_ row: Row) -> String {
        row.status ?? (row.isSent ? "已存" : "待传")
    }

    private func tint(_ row: Row) -> Color {
        row.statusColor ?? (row.isSent ? RBWatchTheme.Palette.success : RBWatchTheme.Palette.warning)
    }

    var body: some View {
        WatchScreenScaffold(topBarState: "今天", topBarDot: .none) {
            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: RBWatchTheme.Space.s2) {
                Text("已存 \(today.segmentCount) 段")
                    .font(RBWatchTheme.Text.title)
                    .foregroundStyle(RBWatchTheme.Palette.text)
                    .lineLimit(1)

                VStack(spacing: RBWatchTheme.Layout.rowsGap) {
                    ForEach(rows) { row in
                        WatchRecordingRow(
                            duration: row.duration,
                            statusIcon: row.isSent ? "checkmark.circle.fill" : "arrow.up.circle",
                            tint: tint(row),
                            // 时间点与「已存 / 待传」不再占可见行，完整说法留给读屏。
                            accessibilityText: "\(row.time) 录的 \(row.duration)，\(title(row))"
                        )
                    }
                }
            }

            Spacer(minLength: RBWatchTheme.Space.s2)

            WatchActions {
                Button(action: onContinue) {
                    WatchIconLabel(systemName: "arrow.uturn.left", text: "返回")
                }
                .buttonStyle(WatchGhostButtonStyle())
                .accessibilityLabel("返回并接着录")
                .accessibilityIdentifier("watch-done-back")
            }
        }
    }
}

// MARK: - 被打断

/// 被打断屏：`已自动保存` / 保存时间 / 电量图标 + 百分比 / 「听最后一条」主按钮 + 「继续录」。
struct WatchStoppedScreen: View {
    let interrupted: WatchRecording
    let battery: Double?
    let canPreview: Bool
    let onPreview: () -> Void
    let onResume: () -> Void

    private var savedAt: String { WatchTimeText.hhmm(interrupted.recordedAt) }
    /// 电量读不到时写「未读取」而不是「电量未读」：左边那颗电池图标已经说明是电量，
    /// 少两个字这一行（22pt 时间 + 图标 + 文字）才装得下 160pt 行宽——
    /// 压测（2026-12-14）实测「电量未读」会被压成「电量…」。
    private var batteryPercent: String {
        WatchBatteryGuard.percentText(level: battery) ?? "未读取"
    }

    var body: some View {
        WatchScreenScaffold(topBarState: "被打断", topBarDot: .none) {
            // 这一屏要塞「标题 + 时间电量一行 + 两枚按钮 + 底部提示」共 5 段，
            // 顶部的 Spacer 与 s2 间距一起会让「未连手机」被挤出屏幕下沿（19:35 实测截到）。
            VStack(alignment: .leading, spacing: RBWatchTheme.Space.s1) {
                Text("已自动保存")
                    .font(RBWatchTheme.Text.title)
                    .foregroundStyle(RBWatchTheme.Palette.text)
                    .lineLimit(1)

                // 时间与电量并排一行：这一屏要塞下两枚按钮，单独一行电量会把
                // 「听最后一条」压出屏幕底部（2026-12-14 19:35 实测截到按钮被切）。
                HStack(alignment: .firstTextBaseline, spacing: RBWatchTheme.Space.s1) {
                    Text(savedAt)
                        .font(RBWatchTheme.Text.numeric)
                        .monospacedDigit()
                        .foregroundStyle(RBWatchTheme.Palette.muted)

                    HStack(spacing: RBWatchTheme.Space.s1) {
                        Image(systemName: WatchBatterySymbol.name(for: battery))
                            .font(.system(size: RBWatchTheme.Layout.rowIcon, weight: .semibold))
                        Text(batteryPercent)
                            .font(RBWatchTheme.Text.body)
                            .monospacedDigit()
                            .lineLimit(1)
                            // 兜底：将来文案又变长，先缩到 13.5pt 保完整，不留给省略号。
                            .minimumScaleFactor(0.9)
                    }
                    // 行尾不挂 Spacer：挂了就有个贪心的可伸缩子视图来和文字抢宽度，
                    // 「未读取」会先被压成省略号（压测实测）。左对齐由外层 VStack 给。
                    .foregroundStyle(RBWatchTheme.Palette.muted)
                    .layoutPriority(1)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("手表电量 \(batteryPercent)")
                }
            }

            Spacer(minLength: 0)

            WatchActions {
                Button(action: onResume) {
                    WatchIconLabel(systemName: "mic.fill", text: "继续录")
                }
                .buttonStyle(WatchGhostButtonStyle())
                .accessibilityIdentifier("watch-stopped-resume")

                Button(action: onPreview) {
                    WatchIconLabel(systemName: "play.fill", text: "听最后一条")
                }
                .buttonStyle(WatchPrimaryButtonStyle())
                .disabled(!canPreview)
                .accessibilityIdentifier("watch-stopped-preview")
            }
        }
    }
}

// MARK: - 电量告急

/// 告急屏：`电量 10%`（warning 色）/ 一行「掉到 10% 自动保存」/ 「结束保存」+「继续录」。
struct WatchLowBatteryScreen: View {
    /// 本轮撤掉了计时（告急屏只讲一件事：快没电了）；参数保留，调用方不用改。
    let today: WatchTodaySummary.Today
    let battery: Double?
    let onKeepRecording: () -> Void
    let onStop: () -> Void

    private var batteryPercent: String {
        WatchBatteryGuard.percentText(level: battery) ?? "未知"
    }

    /// 10% 这个数来自 `WatchBatteryGuard.autoStopLevel`，界面文案与自动停止同源。
    private var autoStopPercent: String {
        WatchBatteryGuard.percentText(level: WatchBatteryGuard.autoStopLevel) ?? "10%"
    }

    var body: some View {
        WatchScreenScaffold(topBarState: "录音中", topBarDot: .recording) {
            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: RBWatchTheme.Space.s2) {
                HStack(spacing: RBWatchTheme.Space.s2) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: RBWatchTheme.Layout.rowIcon, weight: .semibold))
                        .accessibilityHidden(true)
                    Text("电量 \(batteryPercent)")
                        .font(RBWatchTheme.Text.title)
                        .lineLimit(1)
                }
                .foregroundStyle(RBWatchTheme.Palette.warning)
                // 读屏：图标与文字各念一次会变成「警告」「电量 10%」，合成一句。
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("电量告急，还剩 \(batteryPercent)")

                WatchSubText(text: "掉到 \(autoStopPercent) 自动保存")
            }

            Spacer(minLength: RBWatchTheme.Space.s2)

            WatchActions {
                Button(action: onKeepRecording) {
                    WatchIconLabel(systemName: "mic.fill", text: "继续录")
                }
                .buttonStyle(WatchGhostButtonStyle())
                .accessibilityIdentifier("watch-low-battery-keep")

                Button(action: onStop) {
                    WatchIconLabel(systemName: "stop.fill", text: "结束保存")
                }
                .buttonStyle(WatchRecordButtonStyle())
                .accessibilityIdentifier("watch-low-battery-stop")
            }
        }
    }
}
