import SwiftUI

/// 手表端设计常量：`design/watch-ui/tokens.css` + `app.css` 的 Swift 镜像（方案 46）。
///
/// 规矩：**View 里不许出现裸 hex、字号、圆角、间距数字**，一律从这里取。
/// 改设计先改 css，再同步这里——两边必须一一对应，注释里保留原变量名 / 原规则。
enum RBWatchTheme {

    // MARK: - 量纲换算（唯一入口，各屏不再自己换算）

    enum Scale {
        /// 设计稿 `--watch-w: 368px / --watch-h: 448px` 是**设备像素**画布；
        /// 44mm 手表模拟器 / 真机的 SwiftUI 画布是 184×224 pt（2 倍屏）。
        /// 所以 css 的 1px → SwiftUI 0.5pt：**所有 token 一律用 `px()` 定义**。
        ///
        /// 副作用（已知、已与 lead 对齐，不改）：按钮 28pt 低于 watchOS 44pt 点击热区建议，
        /// 6.5pt 正文偏小——这是「与设计稿逐像素一致」的必然结果。
        static func px(_ designPx: CGFloat) -> CGFloat { designPx / 2 }
    }

    // MARK: - 颜色（角色化，不写死色名）

    enum Palette {
        static let bg = Color(hex: 0x0E0E10)            // --color-bg
        static let surface = Color(hex: 0x18181B)        // --color-surface
        static let surface2 = Color(hex: 0x202024)       // --color-surface-2
        static let text = Color(hex: 0xF2EFE9)           // --color-text
        static let muted = Color(hex: 0xA19C93)          // --color-muted
        static let line = Color(hex: 0x2C2C30)           // --color-line
        static let lineSubtle = Color.white.opacity(0.07) // --color-line-subtle
        static let primary = Color(hex: 0xC9A86A)        // --color-primary
        static let primaryInk = Color(hex: 0x17140E)     // --color-primary-ink
        static let primarySoft = Color(hex: 0xC9A86A, opacity: 0.14) // --color-primary-soft
        static let accent = Color(hex: 0xE8E2D6)         // --color-accent
        static let rec = Color(hex: 0xE0574F)            // --color-rec：只在录音态出现
        static let recFill = Color(hex: 0xC4423B)        // --color-rec-fill：压深一档，白字过 4.5:1
        static let recSoft = Color(hex: 0xE0574F, opacity: 0.16) // --color-rec-soft
        static let success = Color(hex: 0x6FBF8B)        // --color-success
        static let warning = Color(hex: 0xD8A65A)        // --color-warning
    }

    // MARK: - 字号（可读性版，2026-12-14 用户要求：界面小、有老花眼，字号与图标优先）

    /// 设计稿按 368px 画布 ÷2 落地后正文只有 6.5pt、按钮 28pt，用户明确说太小。
    /// 这一版把「字号」与「触控高度」按 watchOS 可读性重定（其余几何仍按设计稿比例），
    /// 并把可用档位压到四档 + 三个数字档（对应 tokens.css 的四档，数值上调）。
    enum Text {
        /// 13pt：眉标、「今天」「录音中」这类一两个词的标签。
        static let caption = Font.system(size: 13, weight: .medium)
        /// 15pt：正文（原先 6.5pt 的那一档）。
        static let body = Font.system(size: 15, weight: .regular)
        static let bodyStrong = Font.system(size: 15, weight: .semibold)
        /// 17pt：屏内小标题（「已存 5 段」「电量 10%」）。
        static let title = Font.system(size: 17, weight: .semibold)
        /// 17pt：按钮文字（`.btn`）。
        static let button = Font.system(size: 17, weight: .medium)
        /// 44pt 等宽：待命屏的今日分钟、传输屏的百分比。
        static let display = Font.system(size: 44, weight: .regular, design: .monospaced)
        /// 40pt 等宽：录音计时（要放下 `12:34`）。
        static let timer = Font.system(size: 40, weight: .regular, design: .monospaced)
        /// 22pt 等宽：行内数字（时长、电量、段数）。
        static let numeric = Font.system(size: 22, weight: .semibold, design: .monospaced)

        // 旧名保留为别名，避免旧代码一次性炸；新代码请直接用上面七个名字。
        static let xs = caption
        static let sm = body
        static let smStrong = bodyStrong
        static let md = title
        static let lg = button
        static let lgMedium = button
    }

    // MARK: - 字距（只有大数字需要负字距，其余交给系统）

    enum Tracking {
        /// 44pt 大数字：`letter-spacing: -.03em`
        static let display: CGFloat = 44 * -0.03
        /// 40pt 计时
        static let timer: CGFloat = 40 * -0.03
        /// 13pt 眉标：`.14em`
        static let eyebrow: CGFloat = 13 * 0.14
        /// 17pt 分组标题：`.1em`
        static let sectionTitle: CGFloat = 17 * 0.1
    }

    // MARK: - 间距与圆角（比例沿用设计稿，绝对值为可读性版本）

    enum Space {
        static let s1: CGFloat = 3
        static let s2: CGFloat = 6
        static let s3: CGFloat = 8
        static let s4: CGFloat = 12
        static let s5: CGFloat = 16
        static let s6: CGFloat = 22
    }

    enum Radius {
        static let sm: CGFloat = 6
        static let md: CGFloat = 8
        static let lg: CGFloat = 12
    }

    /// 骨架尺寸：按 184×224pt 画布重排（顶栏 26pt ≈ 手表现有系统状态条上方空间）。
    enum Layout {
        static let topBar: CGFloat = 26
        static let dot: CGFloat = 7
        /// 主按钮：watchOS 最小可点高度 44，取 46 留一点余量。
        static let button: CGFloat = 46
        static let ghostButton: CGFloat = 38
        static let linkButton: CGFloat = 36
        static let bar: CGFloat = 6
        static let chipPaddingV: CGFloat = 3
        static let rowsGap: CGFloat = 3
        static let chevron: CGFloat = 12
        /// 1 个设备像素。
        static let hairline: CGFloat = 0.5
        static let subLineSpacing: CGFloat = 2
        /// 顶栏齿轮热区（设计稿无此元素，为实现行为不退化补充）。
        static let settingsButton: CGFloat = 30
        /// 续录状态行 / 设置页行高。
        static let statusRow: CGFloat = 38
        /// 行内图标（老花眼：不许再小）。
        static let rowIcon: CGFloat = 16
        static let spinnerScale: CGFloat = 0.85
        static let fineprintLineSpacing: CGFloat = 2
        /// 大数字行的行盒补偿：SwiftUI 文本行盒比 CSS line-height:1 高约 1/10 字号。
        static let displayLeadingTrim: CGFloat = 4
        static let timerLeadingTrim: CGFloat = 4
        /// 大数字带的目标高度（顶栏以下第一块），用于各屏垂直节奏。
        static let metricBand: CGFloat = 52

        /// 设置页顶栏的续录开关（自绘胶囊）：系统 `.switch` 42pt 压到右上角时钟。
        static let switchCapsuleW: CGFloat = 30
        static let switchCapsuleH: CGFloat = 18
        static let switchKnob: CGFloat = 14
        static let switchKnobInset: CGFloat = 2
        /// 3 秒撤销胶囊高度（设计稿无此元素，与 linkButton 同档）。
        static let undoCapsule: CGFloat = 36
        /// 列表末尾渐隐高度：告诉用户「还能往下滚」，避免半行被硬切看着像 bug。
        static let scrollFade: CGFloat = 14

        /// 系统状态栏右上角时钟占的宽度：齿轮等右侧控件必须让开它，
        /// 否则叠在时间上（2026-12-14 真机/模拟器实测）。
        static let clockReserve: CGFloat = 58

        /// 顶栏状态词行尾必须让开的宽度（= 齿轮热区，72pt）。
        ///
        /// 齿轮热区 30pt 落在「时钟预留 58」以内，左缘在屏坐标 184−58−30 = 96pt，
        /// 墨迹实测 101.5…116.5pt；顶栏内容列实测 14…170pt（像素 28…339）。
        /// 行尾让 72pt → 词可以画到 98pt，距齿轮墨迹还有 3.5pt，
        /// 同时「送回 iPhone」这类最长的词才装得下（74pt 时差 1pt 被省略成「送回 iPho…」）。
        /// 不留这段，「待传 100 段」「送回 iPhone」会一路画到 169pt 与齿轮叠成一块
        /// （压测 2026-12-14，`RB_WATCH_STRESS=1`）。
        static let topBarTrailingReserve: CGFloat = 72
    }
}

extension Color {
    /// 设计稿是 CSS hex，这里只允许 `RBWatchTheme` 调用，避免 View 里散落色值。
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

// MARK: - 复用的小组件（跟颜色字号一起收口，View 里只拼装的）

/// 屏底色：黑底 + 金色细边卡片，全屏统一。
struct WatchScreenBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RBWatchTheme.Palette.bg)
    }
}

/// 卡片表面：`--color-surface` + 1px `--color-line` 边。
struct RBWatchCard: ViewModifier {
    var radius: CGFloat = RBWatchTheme.Radius.md

    func body(content: Content) -> some View {
        content
            .padding(RBWatchTheme.Space.s3)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(RBWatchTheme.Palette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(RBWatchTheme.Palette.line, lineWidth: RBWatchTheme.Layout.hairline)
            )
    }
}

/// `app.css .btn` 的四种变体：primary / quiet / rec / ghost。
enum WatchButtonKind {
    case primary    // .btn--primary：金色实心
    case quiet      // .btn--quiet：表面色实心（次操作）
    case rec        // .btn--rec：红色实心 + 白字
    case ghost      // .btn--ghost：描边、金色字、46px 高
}

/// 按钮骨架：`.btn`（100% 宽、圆角 12px、18px/600、水平居中、min-height 56px）+
/// `.btn:active { transform: scale(.97) }`。
struct WatchButtonChrome: ViewModifier {
    let kind: WatchButtonKind
    let isPressed: Bool

    private var height: CGFloat {
        kind == .ghost ? RBWatchTheme.Layout.ghostButton : RBWatchTheme.Layout.button
    }

    private var fill: Color {
        switch kind {
        case .primary: return RBWatchTheme.Palette.primary
        case .quiet: return RBWatchTheme.Palette.surface
        case .rec: return RBWatchTheme.Palette.recFill
        case .ghost: return .clear
        }
    }

    private var content: Color {
        switch kind {
        case .primary: return RBWatchTheme.Palette.primaryInk
        case .quiet: return RBWatchTheme.Palette.text
        case .rec: return .white
        case .ghost: return RBWatchTheme.Palette.primary
        }
    }

    private var border: Color {
        kind == .ghost ? RBWatchTheme.Palette.line : .clear
    }

    func body(content label: Content) -> some View {
        label
            .font(kind == .ghost ? RBWatchTheme.Text.lgMedium : RBWatchTheme.Text.lg)
            .foregroundStyle(self.content)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(
                RoundedRectangle(cornerRadius: RBWatchTheme.Radius.md, style: .continuous)
                    .fill(fill.opacity(isPressed && kind != .ghost ? 0.85 : 1))
            )
            .overlay(
                RoundedRectangle(cornerRadius: RBWatchTheme.Radius.md, style: .continuous)
                    .stroke(border, lineWidth: border == .clear ? 0 : RBWatchTheme.Layout.hairline)
            )
            .contentShape(RoundedRectangle(cornerRadius: RBWatchTheme.Radius.md, style: .continuous))
            .scaleEffect(isPressed && kind != .ghost ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: isPressed)
    }
}

/// 金色主按钮（接着录 / 继续录）：`--color-primary` + `--color-primary-ink` 字。
struct WatchPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(WatchButtonChrome(kind: .primary, isPressed: configuration.isPressed))
    }
}

/// 录音红按钮（停止并保存 / 开始）：`--color-rec-fill` + 白字。
struct WatchRecordButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(WatchButtonChrome(kind: .rec, isPressed: configuration.isPressed))
    }
}

/// 次操作按钮（稍后再说 / 听最后一条 / 仍然继续）：`--color-surface` 实心、56px 高。
struct WatchSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(WatchButtonChrome(kind: .quiet, isPressed: configuration.isPressed))
    }
}

/// 描边按钮（★ 标重点）：透明底、金色字、`--color-line` 边、46px 高。
struct WatchGhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(WatchButtonChrome(kind: .ghost, isPressed: configuration.isPressed))
    }
}

/// 顶部小标签（「录音中」「已存 iPhone」等）：金色软底 + 12px。
struct WatchPill: View {
    let text: String
    var tint: Color = RBWatchTheme.Palette.primary

    var body: some View {
        Text(text)
            .font(RBWatchTheme.Text.xs)
            .foregroundStyle(tint)
            .padding(.horizontal, RBWatchTheme.Space.s3)
            .padding(.vertical, RBWatchTheme.Layout.chipPaddingV)
            .background(
                Capsule().fill(tint.opacity(0.14))
            )
    }
}

extension View {
    func watchScreen() -> some View { modifier(WatchScreenBackground()) }
    func watchCard(radius: CGFloat = RBWatchTheme.Radius.md) -> some View { modifier(RBWatchCard(radius: radius)) }
}
