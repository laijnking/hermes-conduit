import SwiftUI

/// 手表端屏内的可复用零件（方案 46 §1）。全部只吃 `RBWatchTheme`，不写死尺寸颜色。
///
/// **可读性改版（2026-12-14）**：设计稿按 368px 画布 ÷2 落地，正文只有 6.5pt、按钮 28pt，
/// 老花眼用户看不清。这一版所有零件取消 13pt 以下的字，并把「动作 / 状态」尽量换成
/// SF Symbol + 数字：看得见的是图标，读得懂的是那几个关键词。
///
/// **与设计稿的唯一有意偏差：顶部不再重复画时间。**
/// 真机 watchOS 状态栏右上角本身就有时间，再画一遍就是双时间。左侧状态点 + 状态词保留，
/// 顶栏高度照样占满 26pt，右侧留空。

// MARK: - 顶栏

/// 顶部状态行：26pt 高，左侧状态点（7pt，录音时呼吸）+ 13pt 状态词（`Text.caption`）。
///
/// 文字在带内**底部对齐**：让出系统时钟那一条，13pt 的字不会和右上角时间叠在一起。
/// 「未连 iPhone」提示从屏底挪进顶栏：底部区块会挤掉按钮（审计估算待命/已存/被打断三屏超 224pt）。
private struct WatchOfflineHintKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// true = 顶栏显示「未连 iPhone」图标（有原件等着传、但还没跟手机连上）。
    var watchOfflineHint: Bool {
        get { self[WatchOfflineHintKey.self] }
        set { self[WatchOfflineHintKey.self] = newValue }
    }
}

struct WatchTopBar: View {
    enum Dot {
        case none
        case recording
        case syncing
        /// 旧名字，保留以免调用方先改名导致整包编不过；行为与 `.syncing` 相同。
        case sync
    }

    let state: String
    var dot: Dot = .none
    /// 未连 iPhone：在状态词前加一个斜杠手机图标（不再是屏底一行，省 19pt）。
    var offline: Bool = false

    @State private var pulse = false

    private var isRecording: Bool { dot == .recording }

    /// 有待传/送到 iPhone 的词时不再画斜杠手机：词本身已经说了「还没到手机」，
    /// 再插一颗 22pt 宽的图标会把「送回 iPhone」挤成「送回 i…」（2026-12-14 压测实测）。
    /// 待命/录音中/今天/被打断这几种词短，图标照旧出现。
    private var showsOfflineIcon: Bool {
        offline && tint == nil
    }

    private var tint: Color? {
        switch dot {
        case .none: return nil
        case .recording: return RBWatchTheme.Palette.rec
        case .syncing, .sync: return RBWatchTheme.Palette.primary
        }
    }

    var body: some View {
        // 圆点与词之间取 s1：14pt 的顶栏内列里要塞下「点 7 + 词」，s2 会让
        // 「送回 iPhone」正好差 1pt 被省略成「送回 i…」（压测实测）。
        HStack(spacing: RBWatchTheme.Space.s1) {
            if let tint {
                Circle()
                    .fill(tint)
                    .frame(width: RBWatchTheme.Layout.dot, height: RBWatchTheme.Layout.dot)
                    .opacity(isRecording && pulse ? 0.35 : 1)
                    .animation(
                        isRecording ? .easeInOut(duration: 1.6).repeatForever(autoreverses: true) : nil,
                        value: pulse
                    )
                    .onAppear { pulse = true }
            }
            if showsOfflineIcon {
                Image(systemName: "iphone.slash")
                    .font(.system(size: RBWatchTheme.Layout.rowIcon, weight: .semibold))
                    .foregroundStyle(RBWatchTheme.Palette.muted)
                    .accessibilityHidden(true)
            }
            Text(state)
                .font(RBWatchTheme.Text.caption)
                .foregroundStyle(RBWatchTheme.Palette.muted)
                .lineLimit(1)
                // 不加 minimumScaleFactor：加了之后 SwiftUI 会用「缩放后的宽度」
                // 当理想值，整条顶栏的字会被压到 11pt（实测），老花眼不可接受。
                // 装不下的兜底是省略号 + 换更短的词，不是缩字。
        }
        .padding(.leading, RBWatchTheme.Space.s1)
        // 行尾让开齿轮：不留这段，「待传 100 段」「送回 iPhone」会和齿轮叠成一块（压测实测）。
        .padding(.trailing, RBWatchTheme.Layout.topBarTrailingReserve)
        .frame(height: RBWatchTheme.Layout.topBar, alignment: .bottom)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(offline ? "\(state)，未连 iPhone" : state)
    }
}

// MARK: - 小标签

/// 图标 + 数字的胶囊（待命屏的「已传 N」「待传 N」）。
///
/// 文字只剩数字，「已传 / 待传」交给图标与颜色：`arrow.up.circle` 绿＝已送到 iPhone，
/// `clock` 金＝还在表上等。完整说法放进 accessibility label，读屏仍然听得到。
struct WatchCountTag: View {
    let systemName: String
    let count: Int
    var tint: Color = RBWatchTheme.Palette.muted
    /// 读屏用的完整说法（「已传 3 段」）。
    var accessibilityText: String

    var body: some View {
        HStack(spacing: RBWatchTheme.Space.s1) {
            Image(systemName: systemName)
                .font(.system(size: RBWatchTheme.Layout.rowIcon, weight: .semibold))
            Text("\(count)")
                .font(RBWatchTheme.Text.caption)
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, RBWatchTheme.Space.s3)
        .padding(.vertical, RBWatchTheme.Layout.chipPaddingV)
        .background(Capsule().fill(tint.opacity(0.14)))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }
}

/// 屏内眉标（「今天」）：13pt 灰字、字距 .14em。
struct WatchEyebrow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(RBWatchTheme.Text.caption)
            .foregroundStyle(RBWatchTheme.Palette.muted)
            .tracking(RBWatchTheme.Tracking.eyebrow)
            .lineLimit(1)
    }
}

/// 分组小标题（设置页在用）：13pt 灰字、字距 .1em。
struct WatchSectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(RBWatchTheme.Text.caption)
            .foregroundStyle(RBWatchTheme.Palette.muted)
            .tracking(RBWatchTheme.Tracking.sectionTitle)
            .padding(.top, RBWatchTheme.Space.s3)
            .padding(.bottom, RBWatchTheme.Space.s1)
    }
}

// MARK: - 数字

/// 大数字 + 单位（「42 分」「60 %」「4:12」）。
///
/// 数字与单位同一行、基线对齐；数字永不换行、不缩放（塞不下就砍字，不许缩字号）。
/// 整块固定占 `Layout.metricBand` 高度，各屏「顶栏以下第一块」的垂直节奏因此一致。
struct WatchMetric: View {
    enum Style {
        case display
        case timer
    }

    let number: String
    var unit: String?
    var style: Style = .display
    /// 录音中/电量告急的计时用红色，其余用正文色。
    var tint: Color = RBWatchTheme.Palette.text

    private var leadingTrim: CGFloat {
        style == .timer ? RBWatchTheme.Layout.timerLeadingTrim : RBWatchTheme.Layout.displayLeadingTrim
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: RBWatchTheme.Space.s2) {
            Text(number)
                .font(style == .timer ? RBWatchTheme.Text.timer : RBWatchTheme.Text.display)
                .tracking(style == .timer ? RBWatchTheme.Tracking.timer : RBWatchTheme.Tracking.display)
                .foregroundStyle(tint)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            if let unit {
                Text(unit)
                    .font(RBWatchTheme.Text.title)
                    .foregroundStyle(RBWatchTheme.Palette.muted)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.top, -leadingTrim)
        .frame(maxWidth: .infinity, minHeight: RBWatchTheme.Layout.metricBand, alignment: .leading)
    }
}

/// 一行说明：15pt 正文、**单行**；`highlight` 命中的那一段用 accent 色 + 600。
///
/// 单行是有意的：一屏最多三行字，行长一长眼睛就跳行。文字太长要改文案，不是允许换行。
struct WatchSubText: View {
    let text: String
    var highlight: String? = nil

    private var styled: AttributedString {
        var attributed = AttributedString(text)
        attributed.foregroundColor = RBWatchTheme.Palette.muted
        if let highlight, !highlight.isEmpty,
           let hit = text.range(of: highlight),
           let lower = AttributedString.Index(hit.lowerBound, within: attributed),
           let upper = AttributedString.Index(hit.upperBound, within: attributed) {
            attributed[lower..<upper].foregroundColor = RBWatchTheme.Palette.accent
            attributed[lower..<upper].font = RBWatchTheme.Text.bodyStrong
        }
        return attributed
    }

    var body: some View {
        Text(styled)
            .font(RBWatchTheme.Text.body)
            .lineLimit(1)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - 行

/// 最近录音的一行：**左边时长（22pt 等宽数字）+ 右边状态图标**，不再写「已存 / 待传」四个字。
///
/// 颜色与图标一一对应：`checkmark.circle.fill` 绿＝已送到 iPhone，`arrow.up.circle` 金＝还在表上等。
/// 时间点仍然传进来（调用方语义不变），只是不再占可见行——完整信息进 accessibility label。
struct WatchRecordingRow: View {
    let duration: String
    let statusIcon: String
    let tint: Color
    /// 读屏用的完整说法（「10:50 录的 2:10，已存」）。
    ///
    /// 不给默认值：这是 `.accessibilityElement(children: .ignore)` 的行，漏传就会变成
    /// **完全静默的元素**（a11y 审计 2026-12-14 把它列为陷阱）。宁可编译不过，也不要静默。
    let accessibilityText: String

    var body: some View {
        HStack(spacing: RBWatchTheme.Space.s2) {
            Text(duration)
                .font(RBWatchTheme.Text.numeric)
                .monospacedDigit()
                .foregroundStyle(RBWatchTheme.Palette.text)
                .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: statusIcon)
                .font(.system(size: RBWatchTheme.Layout.rowIcon, weight: .semibold))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, RBWatchTheme.Space.s3)
        .padding(.vertical, RBWatchTheme.Space.s1)
        .background(
            RoundedRectangle(cornerRadius: RBWatchTheme.Radius.sm, style: .continuous)
                .fill(RBWatchTheme.Palette.surface)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }
}

// MARK: - 进度条

/// 传输进度条（`.bar`）：6pt 高，表面色底 + 金色填充。
struct WatchProgressBar: View {
    /// 0...1
    let progress: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(RBWatchTheme.Palette.surface2)
                Capsule()
                    .fill(RBWatchTheme.Palette.primary)
                    .frame(width: max(0, min(1, progress)) * geometry.size.width)
            }
        }
        .frame(height: RBWatchTheme.Layout.bar)
    }
}

// MARK: - 图标按钮

/// 按钮里的「图标 + 词」（`mic.fill` 开始 / `play.fill` 听最后一条）。
///
/// 图标固定 `Layout.rowIcon`（16pt）起，肉眼可见；不要再用 emoji 或「★」当图标。
struct WatchIconLabel: View {
    let systemName: String
    let text: String

    var body: some View {
        HStack(spacing: RBWatchTheme.Space.s2) {
            Image(systemName: systemName)
                .font(.system(size: RBWatchTheme.Layout.rowIcon, weight: .semibold))
            Text(text)
        }
    }
}

/// 圆形图标按钮（录音屏的 stop、被打断屏的「标重点」）：直径 = `Layout.button`（46pt），
/// 命中区域就是整个圆，不靠缩字塞进按钮里。
struct WatchCircleButtonStyle: ButtonStyle {
    var fill: Color = RBWatchTheme.Palette.recFill
    var ink: Color = RBWatchTheme.Palette.primaryInk

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: RBWatchTheme.Layout.rowIcon * 1.5, weight: .bold))
            .foregroundStyle(ink)
            .frame(width: RBWatchTheme.Layout.button, height: RBWatchTheme.Layout.button)
            .background(Circle().fill(fill.opacity(configuration.isPressed ? 0.85 : 1)))
            .contentShape(Circle())
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - 电量图标

/// 电量读数的 SF Symbol（`.battery.0/25/50/75/100`）。读数未知时给最低档，不编百分比。
enum WatchBatterySymbol {
    static func name(for level: Double?) -> String {
        guard let level else { return "battery.0" }
        switch level {
        case ..<0.125: return "battery.0"
        case ..<0.375: return "battery.25"
        case ..<0.625: return "battery.50"
        case ..<0.875: return "battery.75"
        default: return "battery.100"
        }
    }
}

// MARK: - 底部动作区

/// 底部动作区：永远贴底，`padding-top` 8pt、按钮间距 6pt。
struct WatchActions<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: RBWatchTheme.Space.s2) {
            content
        }
        .padding(.top, RBWatchTheme.Space.s3)
    }
}
