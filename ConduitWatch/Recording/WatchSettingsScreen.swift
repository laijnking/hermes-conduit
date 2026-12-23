import Combine
import Foundation
import SwiftUI

/// 手表端偏好（真实落盘，不是摆设）。键名只在 `WatchPreferences` 里出现一次。
enum WatchPreferences {
    /// 打断后自动续录（M2 的行为开关）。
    static let autoResumeKey = "rb.watch.autoResume"
    /// 已确认过「已存 iPhone」屏的那一段（存 newest localId），用于区分「待命」与「已存」。
    static let newestSettledKey = "rb.watch.newestSettled"
}

/// 设置屏（设计稿 `settings.html` 的可读性重构版，2026-12-14）。
///
/// 为什么长这样（用户老花眼，且「一屏必须看到四行数据 + 删除 + 返回」）：
/// - 设计稿 1:1 落地是 6.5pt 正文、28pt 按钮、7 行，删除按钮要上滑才见——太小、太靠下；
/// - 这一版压成「顶栏 1 行 + 一张 5 行卡片」，**整屏不滚动**：
///   26（顶栏） + 5×36…38（行） + 4×0.5（分隔线） + 3（底留白） ≈ 211–221pt，
///   落在 184×224 画布内，删除入口与返回都在第一屏。
/// - 三处结构性取舍（都是为高度让路，行为一个不少）：
///   ① 返回从底部 44pt 链接挪进顶栏左侧（省一整行约 36pt，id 不变）；
///   ② 删除从 46pt 大按钮改成 36pt 红色行 `删原件`（省 10pt，仍是独立按钮 + 两段式确认）；
///   ③ 三个 section-title 与两条 fineprint 全下掉，解释文字（「只删 iPhone 已校验保存…」）
///      收进二次确认弹框的 message；「打断后…」改为续录开关的 accessibilityHint。
/// - 「自动续录」保留，但换成顶栏里的行内小开关（标签「续录」+ 30pt 紧凑胶囊），不再占独立行；
///   顶栏右侧留给系统时间（watchOS 在右上角画 18:30，系统 `.switch` 会与它重叠）。
struct WatchSettingsScreen: View {
    @ObservedObject var store: WatchRecordingStore
    let onBack: () -> Void
    let onOpenRecords: () -> Void
    @AppStorage(WatchPreferences.autoResumeKey) private var autoResume = true

    @State private var showDeleteSyncedConfirmation = initialDeleteDialogShown

    /// 抓图用：`RB_WATCH_ROUTE=settings-delete` 时一进来就弹二次确认（仅 Debug）。
    private static var initialDeleteDialogShown: Bool {
#if DEBUG
        return WatchScreenshotFixture.wantsSettingsDeleteDialog
#else
        return false
#endif
    }
    /// 删除结果只在弹框里给回执，不占屏上的高度（原先是屏尾一行绿字 fineprint）。
    @State private var deletionMessage: String?

    /// 已同步到 iPhone、原件可删的条数（`.storedOnPhone`）。
    private var syncedCount: Int {
        store.recordings.filter { $0.state == .storedOnPhone }.count
    }

    /// 还没送到 iPhone 的段数（`.storedOnPhone` 之外的都算）。
    private var pendingCount: Int {
        store.recordings.filter { $0.state != .storedOnPhone }.count
    }

    /// 现在点「重试」真能重发的几条（失败且不是永久拒绝）。
    private var retryable: [WatchRecording] {
        store.recordings.filter { $0.state == .syncFailed && !$0.failureIsPermanent }
    }

    /// 原件占用：数字与单位分开（22pt 等宽只放得下 3–4 个字符）。
    private var storageText: (number: String, unit: String) {
        SettingsRowFormat.bytes(store.storageBytes)
    }

    private var isShowingDeletionResult: Binding<Bool> {
        Binding(
            get: { deletionMessage != nil },
            set: { if !$0 { deletionMessage = nil } }
        )
    }

    var body: some View {
        // 不再用 ScrollView：一屏放完是这一版的硬指标，滚动会让删除入口再次掉到第二屏。
        VStack(alignment: .leading, spacing: 0) {
            header
            rows
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea(edges: .top)
        .padding(.horizontal, RBWatchTheme.Space.s4)   // `.watch { padding: 0 var(--screen-pad) }`
        .padding(.bottom, RBWatchTheme.Space.s1)
        .watchScreen()
        .confirmationDialog("删除 \(syncedCount) 条已同步原件？", isPresented: $showDeleteSyncedConfirmation) {
            Button("删除这 \(syncedCount) 条", role: .destructive) {
                let removed = store.deleteSyncedOriginals()
                deletionMessage = removed == 0 ? "没有可删的原件" : "已删除 \(removed) 条"
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删已安全存到 iPhone 的段，删了找不回。")
        }
        .alert("删原件", isPresented: isShowingDeletionResult) {
            Button("好", role: .cancel) {}
        } message: {
            Text(deletionMessage ?? "")
        }
    }

    // MARK: - 顶栏（返回 + 续录小开关）

    /// 顶栏占 `Layout.topBar`：返回在左（原先是屏尾 44pt 链接），续录开关紧跟其后（原先独占一行）。
    ///
    /// **为什么开关不贴右边**：watchOS 的状态栏时间画在顶栏右上角（`WatchTopBar` 里「右侧留空」
    /// 就是为它让位）。实测两轮：系统 `.switch`（42pt 宽）推到右端会和 18:30 重叠并被裁；
    /// 整条顶栏的安全宽度只有约 120pt（时间从 x≈125pt 起），所以顺序是
    /// 「‹ 返回 · 续录 + 30pt 紧凑开关」，右侧整段留给系统时间。
    private var header: some View {
        HStack(spacing: RBWatchTheme.Space.s3) {
            Button(action: onBack) {
                HStack(spacing: RBWatchTheme.Space.s1) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: RBWatchTheme.Layout.chevron, weight: .semibold))
                    Text("返回")
                        .font(RBWatchTheme.Text.caption)
                }
                .foregroundStyle(RBWatchTheme.Palette.primary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("watch-settings-back")

            autoResumeToggle

            Spacer(minLength: 0)
        }
        .frame(height: RBWatchTheme.Layout.topBar)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 「自动续录」不再独占一行：标签「续录」+ 右侧开关同一行，塞进顶栏。
    /// key、默认值、可访问性 value（已开/已关）全部沿用旧版。
    ///
    /// 用自绘的 `HeaderSwitchStyle` 而不是系统 `.switch`：系统开关宽约 42pt，
    /// 加上「返回 续录」后整行会越过 120pt 撞上系统时间（实测 18:30 从 x≈125pt 起）。
    /// 自绘 30×18pt 的胶囊保留 Toggle 的语义、id、VoiceOver（仍是 Toggle，只是换了外观）。
    private var autoResumeToggle: some View {
        Toggle(isOn: $autoResume) {
            Text("续录")
                .font(RBWatchTheme.Text.caption)
                .foregroundStyle(autoResume ? RBWatchTheme.Palette.primary : RBWatchTheme.Palette.muted)
        }
        .toggleStyle(HeaderSwitchStyle())
        .fixedSize()
        .accessibilityIdentifier("watch-settings-auto-resume")
        // 审计（2026-12-14）：自绘样式靠 `onTapGesture` 翻转，读屏双击是否走手势**未验证**；
        // 这是手表端唯一的行为开关，宁可用 `.accessibilityRepresentation` 换成一个原生
        // Toggle —— VoiceOver 的激活直接写 binding，不经过手势，标签也完整念得出来。
        .accessibilityRepresentation {
            Toggle("打断后自动续录", isOn: $autoResume)
                .accessibilityHint(SettingsCopy.interruptionNote)
        }
    }

    // MARK: - 四行数据 + 删除行（一张卡片，行间 hairline）

    /// 5 行：原件 / 可删 / 待传 / 记录 / 删原件。每行＝图标 + ≤4 字标签 + 右侧 22pt 等宽数值。
    private var rows: some View {
        VStack(spacing: 0) {
            SettingsRow(
                icon: "internaldrive",
                label: "原件",
                number: storageText.number,
                unit: storageText.unit
            )
            hairline
            SettingsRow(icon: "checkmark.circle", label: "可删", number: "\(syncedCount)", unit: "条")
            hairline
            pendingRow
            hairline
            recordsRow
            hairline
            deleteRow
        }
        .background(
            RoundedRectangle(cornerRadius: RBWatchTheme.Radius.md, style: .continuous)
                .fill(RBWatchTheme.Palette.surface)
        )
    }

    private var hairline: some View {
        Rectangle()
            .fill(RBWatchTheme.Palette.lineSubtle)
            .frame(height: RBWatchTheme.Layout.hairline)
            .padding(.leading, RBWatchTheme.Space.s3 + RBWatchTheme.Layout.rowIcon + RBWatchTheme.Space.s2)
    }

    /// 「待传」：整行可点 = 现在重试；没有待传时置灰且不可点。
    private var pendingRow: some View {
        Button {
            retryPending()
        } label: {
            SettingsRow(
                icon: "arrow.up.circle",
                label: "待传",
                number: "\(pendingCount)",
                unit: "段",
                tint: pendingCount == 0 ? RBWatchTheme.Palette.muted : RBWatchTheme.Palette.primary,
                isDimmed: pendingCount == 0
            )
        }
        .buttonStyle(.plain)
        .disabled(pendingCount == 0)
        .accessibilityIdentifier("watch-settings-retry-pending")
        // 行本身已经念出「待传 12 段」（行级 combine），这里再写数字就会复读一遍；
        // value 只担「可不可以点」这一层语义（a11y 审计 2026-12-14）。
        .accessibilityValue(pendingCount == 0 ? "无可重试" : "点一下现在重试")
    }

    /// 「记录」：进「全部记录」子页。
    private var recordsRow: some View {
        Button {
            onOpenRecords()
        } label: {
            SettingsRow(
                icon: "mic.circle",
                label: "记录",
                number: "\(store.recordings.count)",
                unit: "条",
                showsChevron: true
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("watch-settings-records")
    }

    /// 「删原件」：红色行，仍是独立按钮；两段式确认与 `deleteSyncedOriginals()` 语义不变。
    private var deleteRow: some View {
        Button {
            showDeleteSyncedConfirmation = true
        } label: {
            SettingsRow(
                icon: "trash",
                label: "删原件",
                number: "\(syncedCount)",
                unit: "条",
                tint: RBWatchTheme.Palette.rec,
                isDimmed: syncedCount == 0
            )
        }
        .buttonStyle(.plain)
        .disabled(syncedCount == 0)
        .accessibilityIdentifier("watch-settings-delete-synced")
        .accessibilityValue(syncedCount == 0 ? "无可删原件" : "点一下删除")
    }

    // MARK: - 重试

    /// 「待传」点一下：能重发的（失败且非永久）逐条 `manualRetry`；
    /// 只剩排队/待传的段时踢一次队列（`queueEligible` 自己会判连接与录音状态，重复调用无副作用）。
    private func retryPending() {
        let failed = retryable
        if failed.isEmpty {
            store.queueEligible()
        } else {
            for record in failed {
                store.manualRetry(localId: record.localId)
            }
        }
    }
}

/// 设置页要逐字对照的文案（改字等于改需求，集中在这里）。
private enum SettingsCopy {
    /// 设计稿 `settings.html` 的原句。屏上不再常驻，挂在续录开关的 accessibilityHint。
    static let interruptionNote = "来电、闹钟、Siri 会打断录音；已录的部分会自动保存，不会自动接回来。"
}

/// 设置里的一行：图标 + 短标签 + 右侧 22pt 等宽数值（老花眼：数值是主角，标签只做定位）。
///
/// 布局分两段：左段「图标 + 标签」吃满剩余宽度（`.frame(maxWidth: .infinity)`），
/// 右段「数值 + 单位 + ›」整体 `.fixedSize()`。**不能再让 Spacer 参与分配**——
/// 实测裸 `Spacer(minLength:)` 会把标签挤成「…」（数值是 fixedSize，Spacer 抢走了标签的宽度）。
///
/// 行高取 `Layout.ghostButton`（36–38pt，行高下限 36 的唯一紧凑 token），
/// 整行 `.contentShape(Rectangle())`，点哪里都算点上。
private struct SettingsRow: View {
    let icon: String
    let label: String
    let number: String
    var unit: String?
    var tint: Color = RBWatchTheme.Palette.text
    var showsChevron = false
    var isDimmed = false

    private var valueTint: Color { isDimmed ? RBWatchTheme.Palette.muted : tint }
    private var labelTint: Color { isDimmed ? RBWatchTheme.Palette.muted : RBWatchTheme.Palette.text }

    var body: some View {
        HStack(spacing: RBWatchTheme.Space.s2) {
            HStack(spacing: RBWatchTheme.Space.s2) {
                Image(systemName: icon)
                    .font(.system(size: RBWatchTheme.Layout.rowIcon, weight: .semibold))
                    .foregroundStyle(valueTint)
                    .frame(minWidth: RBWatchTheme.Layout.rowIcon, alignment: .leading)

                Text(label)
                    .font(RBWatchTheme.Text.body)
                    .foregroundStyle(labelTint)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: RBWatchTheme.Space.s1) {
                Text(number)
                    .font(RBWatchTheme.Text.numeric)
                    .foregroundStyle(valueTint)
                    .lineLimit(1)

                if let unit {
                    Text(unit)
                        .font(RBWatchTheme.Text.caption)
                        .foregroundStyle(RBWatchTheme.Palette.muted)
                        .lineLimit(1)
                }

                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: RBWatchTheme.Layout.chevron, weight: .semibold))
                        .foregroundStyle(RBWatchTheme.Palette.muted)
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, RBWatchTheme.Space.s3)
        .frame(minHeight: RBWatchTheme.Layout.ghostButton)
        // 读屏：图标名 + 词 + 数字 + 单位原是 4 个焦点（「原件」「12.4」「MB」各顿一次）。
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(unit.map { "\(label) \(number) \($0)" } ?? "\(label) \(number)")
        .contentShape(Rectangle())
    }
}

/// 行内数值的格式化：22pt 等宽只放得下 3–4 个字符，所以数字只给有效位、单位另起 13pt 标签。
private enum SettingsRowFormat {
    /// 「12.4 MB」→ ("12.4", "MB")；≥10MB 不带小数；不足 1MB 走 KB。
    static func bytes(_ value: Int64) -> (number: String, unit: String) {
        let raw = max(0, value)
        let mb = Double(raw) / 1_048_576
        if mb >= 1024 { return (oneDecimal(mb / 1024), "GB") }
        if mb >= 10 { return ("\(Int(mb.rounded()))", "MB") }
        if mb >= 0.1 { return (oneDecimal(mb), "MB") }
        let kb = Double(raw) / 1024
        return (kb >= 1 ? "\(Int(kb.rounded()))" : "0", "KB")
    }

    private static func oneDecimal(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    /// 列表行只要「日期」一段：「12-14」。时分留在 VoiceOver 的 label 里。
    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "MM-dd"
        return formatter.string(from: date)
    }
}

/// 全部记录（原首屏列表搬到这里）：逐条看时长/日期、重试失败、删原件（两段式确认不变）。
///
/// 行内只留「时长 + 日期」两段（原先是 时间 + 时长 + 状态长句 + 错误长句 四段挤在一起）；
/// 状态退到图标颜色与 accessibilityValue，错误原因挪进删除二次确认的 message。
struct WatchRecordListView: View {
    @ObservedObject var store: WatchRecordingStore
    let onBack: () -> Void
    @State private var deletionCandidate: WatchRecording?
    @State private var showFirstDeletionConfirmation = false
    @State private var showUnsafeDeletionConfirmation = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 返回常驻在顶栏：原先挂在列表末尾，老花眼用户得滚过 7 条才找得到（id 不变）。
            // 审计：这一页原来没有标题、且状态栏下多出 29pt 空白（没忽略顶部安全区）。
            HStack(spacing: RBWatchTheme.Space.s2) {
                Button(action: onBack) {
                    HStack(spacing: RBWatchTheme.Space.s1) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: RBWatchTheme.Layout.chevron, weight: .semibold))
                        Text("返回")
                            .font(RBWatchTheme.Text.caption)
                    }
                    .foregroundStyle(RBWatchTheme.Palette.primary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("watch-records-back")

                Text("全部记录")
                    .font(RBWatchTheme.Text.caption)
                    .foregroundStyle(RBWatchTheme.Palette.muted)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, RBWatchTheme.Space.s1)
            .padding(.trailing, RBWatchTheme.Layout.clockReserve)
            .frame(height: RBWatchTheme.Layout.topBar, alignment: .bottom)

            ScrollView {
                VStack(alignment: .leading, spacing: RBWatchTheme.Layout.rowsGap) {
                    if store.recordings.isEmpty {
                        Text("暂无录音")
                            .font(RBWatchTheme.Text.body)
                            .foregroundStyle(RBWatchTheme.Palette.muted)
                            .padding(.top, RBWatchTheme.Space.s4)
                    }
                    ForEach(store.recordings, id: \.localId) { record in
                        row(record)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, RBWatchTheme.Space.s2)
                // 顶栏已经吃掉 topBar，这里不再留白（审计：多出 29pt 空白）。
                .padding(.top, 0)
                .padding(.bottom, RBWatchTheme.Layout.scrollFade)
                .accessibilityIdentifier("watch-record-list")
            }
            .overlay(alignment: .bottom) {
                // 末尾渐隐：告诉用户还能往下滚，别让半行看着像被裁坏。
                LinearGradient(
                    colors: [RBWatchTheme.Palette.bg.opacity(0), RBWatchTheme.Palette.bg],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: RBWatchTheme.Layout.scrollFade)
                .allowsHitTesting(false)
            }
        }
        .watchScreen()
        .ignoresSafeArea(edges: .top)
        .confirmationDialog("删除 Watch 原件？", isPresented: $showFirstDeletionConfirmation) {
            if let record = deletionCandidate {
                if store.deletionNeedsUnsafeConfirmation(record) {
                    Button("继续", role: .destructive) { showUnsafeDeletionConfirmation = true }
                } else {
                    Button("删除这条原件", role: .destructive) { delete(record, unsafe: false) }
                }
                Button("取消", role: .cancel) { deletionCandidate = nil }
            }
        } message: {
            if let record = deletionCandidate {
                if store.deletionNeedsUnsafeConfirmation(record) {
                    Text("这条录音尚未安全同步。\(record.lastError.map { "原因：" + errorText($0) + "。" } ?? "")")
                } else {
                    Text("iPhone 已安全保存，不代表已上传 Mac。")
                }
            }
        }
        .alert("尚未安全同步，永久删除？", isPresented: $showUnsafeDeletionConfirmation) {
            Button("永久删除，不可恢复", role: .destructive) {
                if let record = deletionCandidate { delete(record, unsafe: true) }
            }
            Button("保留原件", role: .cancel) { deletionCandidate = nil }
        } message: {
            Text("iPhone 未确认安全保存，或 Watch 原件已变化。删除后无法从录音豆恢复。")
        }
    }

    /// 一行 = 时长（15pt 加粗）+ 日期（13pt 灰）+ 右侧重试/删除图标；行高 38pt（≥36）。
    ///
    /// 左右分两段：左段「时长 + 日期」吃满剩余宽度，右段图标整体 `.fixedSize()`。
    /// 这样重试和删除两个图标同时出现时（失败态），挤掉的是日期而不是让整行溢出表宽。
    /// 一行 = 时长（15pt 加粗）+ 时刻（13pt 灰）+ 状态图标 + 删除（失败时多一个重试）。
    ///
    /// 审计三改：① 日期换成**时刻**——同一屏 5 条全是 `12-14`，光看日期分不出是哪次；
    /// ② 状态**肉眼可见**（原先只进 VoiceOver，等待/排队/失败长得一模一样）；
    /// ③ 数字与时刻按 `.firstTextBaseline` 对齐（原先差 3px）。
    /// 宽度不够时先砍时刻、再砍状态图标，不砍触控热区（老花眼）。
    private func row(_ record: WatchRecording) -> some View {
        let showsRetry = record.state == .syncFailed && !record.failureIsPermanent
        return HStack(spacing: RBWatchTheme.Space.s2) {
            HStack(alignment: .firstTextBaseline, spacing: RBWatchTheme.Space.s1) {
                Text(WatchDurationText.duration(record.durationMs))
                    .font(RBWatchTheme.Text.bodyStrong)
                    .monospacedDigit()
                    .foregroundStyle(RBWatchTheme.Palette.text)
                    .lineLimit(1)
                if !showsRetry {
                    Text(WatchTimeText.hhmm(record.recordedAt))
                        .font(RBWatchTheme.Text.caption)
                        .monospacedDigit()
                        .foregroundStyle(RBWatchTheme.Palette.muted)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 0) {
                Image(systemName: stateIcon(record))
                    .font(.system(size: RBWatchTheme.Layout.rowIcon, weight: .semibold))
                    .foregroundStyle(stateTint(record))
                    .accessibilityHidden(true)

                if showsRetry {
                    Button {
                        store.manualRetry(localId: record.localId)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: RBWatchTheme.Layout.rowIcon, weight: .semibold))
                            .foregroundStyle(RBWatchTheme.Palette.primary)
                            .frame(minWidth: RBWatchTheme.Layout.ghostButton)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("watch-record-retry-\(record.localId)")
                    .accessibilityLabel("重试 \(WatchDurationText.spoken(record.durationMs)) 这条")
                }

                Button {
                    deletionCandidate = record
                    showFirstDeletionConfirmation = true
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: RBWatchTheme.Layout.rowIcon, weight: .semibold))
                        .foregroundStyle(RBWatchTheme.Palette.rec)
                        .frame(minWidth: RBWatchTheme.Layout.ghostButton)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("watch-record-delete-\(record.localId)")
                .accessibilityLabel("删除 \(WatchTimeText.hhmm(record.recordedAt)) 这条")
            }
            .fixedSize()
        }
        .padding(.horizontal, RBWatchTheme.Space.s2)
        .padding(.vertical, RBWatchTheme.Space.s1)
        .frame(minHeight: RBWatchTheme.Layout.ghostButton)
        .background(
            RoundedRectangle(cornerRadius: RBWatchTheme.Radius.sm, style: .continuous)
                .fill(RBWatchTheme.Palette.surface)
        )
        // 审计：卡片与页面底只差 1.09:1，行边界全靠 3.5pt 间隙——加 1 个设备像素描边。
        .overlay(
            RoundedRectangle(cornerRadius: RBWatchTheme.Radius.sm, style: .continuous)
                .strokeBorder(RBWatchTheme.Palette.line, lineWidth: RBWatchTheme.Layout.hairline)
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            "\(WatchDurationText.duration(record.durationMs))，"
            + "\(SettingsRowFormat.day(record.recordedAt)) \(WatchTimeText.hhmm(record.recordedAt))，"
            + stateText(record)
        )
    }

    /// 行右侧的状态图标：已存 iPhone 用金色手机、待传/排队用上传箭头、失败用感叹号。
    private func stateIcon(_ record: WatchRecording) -> String {
        switch record.state {
        case .storedOnPhone: return "iphone"
        case .pendingSync, .queued: return "arrow.up.circle"
        case .syncFailed: return record.failureIsPermanent ? "exclamationmark.octagon" : "exclamationmark.triangle"
        case .recording, .finalizing: return "waveform"
        case .interrupted: return "pause.circle"
        }
    }

    private func stateTint(_ record: WatchRecording) -> Color {
        switch record.state {
        case .storedOnPhone: return RBWatchTheme.Palette.primary
        case .syncFailed: return RBWatchTheme.Palette.rec
        case .recording, .finalizing: return RBWatchTheme.Palette.rec
        default: return RBWatchTheme.Palette.muted
        }
    }

    private func delete(_ record: WatchRecording, unsafe: Bool) {
        try? store.delete(localId: record.localId, confirmUnsafe: unsafe)
        deletionCandidate = nil
    }

    private func stateText(_ record: WatchRecording) -> String {
        switch record.state {
        case .recording: return "录音中"
        case .finalizing: return "正在保存"
        case .pendingSync: return "等待同步"
        case .queued: return "排队中"
        case .storedOnPhone: return "已存 iPhone"
        case .interrupted: return "中断已保存"
        case .syncFailed: return record.failureIsPermanent ? "同步被拒" : "同步失败"
        }
    }

    private func errorText(_ code: String) -> String {
        switch code {
        case "microphone_permission_denied": return "未获麦克风权限"
        case "manifest_write_failed", "manifest_load_failed", "recorder_start_and_manifest_failed": return "状态保存失败，请保留原件并重试"
        case "recorder_start_failed": return "无法开始录音"
        case "invalid_audio": return "音频不可读，原件已保留"
        case "digest_mismatch": return "摘要不一致，原件已保留"
        case "id_conflict": return "同名录音内容冲突，已隔离"
        default: return "状态：\(code)"
        }
    }
}

/// 顶栏里的紧凑开关外观：30×18pt 胶囊 + 14pt 圆点，整组（标签 + 胶囊）都可点。
///
/// 只替换外观——`Toggle` 语义、`accessibilityIdentifier`、VoiceOver 读写都不变，
/// 之所以不用系统 `.switch` 是因为它 42pt 宽，加进顶栏会压到系统时间。
private struct HeaderSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: RBWatchTheme.Space.s1) {
            configuration.label

            Capsule()
                .fill(configuration.isOn ? RBWatchTheme.Palette.success : RBWatchTheme.Palette.line)
                .frame(width: RBWatchTheme.Layout.switchCapsuleW, height: RBWatchTheme.Layout.switchCapsuleH)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle()
                        .fill(configuration.isOn ? RBWatchTheme.Palette.primaryInk : RBWatchTheme.Palette.muted)
                        .frame(width: RBWatchTheme.Layout.switchKnob, height: RBWatchTheme.Layout.switchKnob)
                        .padding(.horizontal, RBWatchTheme.Layout.switchKnobInset)
                }
        }
        .contentShape(Rectangle())
        .onTapGesture { configuration.isOn.toggle() }
    }
}
