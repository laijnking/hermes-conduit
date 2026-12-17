//
//  RBRecordingUI.swift
//  Conduit
//
//  Phase 1 录音豆页面共用的轻量 UI 原语（Conduit 风格，固定中文 verbatim，
//  不触发 String Catalog 扫描）。各功能包只组合这些组件，不各自造卡片/按钮。
//

import SwiftUI

enum RBUI {
    static let pagePadding: CGFloat = 16
    static let cardRadius: CGFloat = 20

    static func durationText(seconds: Double?) -> String {
        let total = max(0, Int(seconds ?? 0))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    static func durationText(ms: Int?) -> String {
        durationText(seconds: Double(ms ?? 0) / 1000.0)
    }

    static func dateText(_ raw: String?) -> String {
        RBDate.shortDayTime(RBDate.parse(raw))
    }

    static func dateText(_ date: Date?) -> String {
        RBDate.shortDayTime(date)
    }

    static func dayText(_ raw: String?) -> String {
        guard let date = RBDate.parse(raw) else { return "—" }
        return RBDate.monthDayFormatter.string(from: date)
    }

    static func timeText(_ raw: String?) -> String {
        guard let date = RBDate.parse(raw) else { return "" }
        return RBDate.clockFormatter.string(from: date)
    }

    static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 页面底色（Conduit 统一背景）。
struct RBScreenBackdrop: View {
    var body: some View {
        ConduitBackdrop(drifts: false)
            .ignoresSafeArea()
    }
}

/// 玻璃卡片容器。
struct RBCardBox<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder let content: () -> Content

    init(padding: CGFloat = 16, @ViewBuilder content: @escaping () -> Content) {
        self.padding = padding
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: RBUI.cardRadius, interactive: false)
    }
}

/// 小节标题（可选右侧计数/动作文字）。
struct RBSectionHeader: View {
    let title: String
    var trailing: String? = nil
    var identifier: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: title)
                .scaledFont(.subheadline.weight(.semibold))
            Spacer(minLength: 8)
            if let trailing, !trailing.isEmpty {
                Text(verbatim: trailing)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier ?? "")
    }
}

/// 徽标（状态/分类/隐私）。
struct RBBadgeView: View {
    let text: String
    var tint: Color = Color.conduitAccent

    var body: some View {
        Text(verbatim: text)
            .scaledFont(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.12), in: Capsule())
    }
}

/// 空态/错误/加载。
struct RBStateView: View {
    enum Kind { case empty, error, loading }
    let kind: Kind
    let title: String
    var message: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var identifier: String? = nil

    var body: some View {
        VStack(spacing: 10) {
            if kind == .loading {
                ProgressView()
            } else {
                Image(systemName: kind == .error ? "exclamationmark.triangle" : "tray")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(kind == .error ? Color.orange : Color.secondary)
            }
            Text(verbatim: title)
                .scaledFont(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
            if let message, !message.isEmpty {
                Text(verbatim: message)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let actionTitle, let action {
                Button(action: action) {
                    Text(verbatim: actionTitle)
                        .scaledFont(.footnote.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 34)
                }
                .buttonStyle(PressableButtonStyle())
                .conduitGlassControl(cornerRadius: 17)
                .accessibilityIdentifier((identifier ?? "rb.state") + ".action")
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .conduitGlassControl(cornerRadius: RBUI.cardRadius, interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier ?? "rb.state")
    }
}

/// 主按钮。
struct RBPrimaryButton: View {
    let title: String
    var systemImage: String? = nil
    var isDisabled: Bool = false
    var identifier: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 14, weight: .semibold))
                }
                Text(verbatim: title)
                    .scaledFont(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isDisabled ? Color.secondary.opacity(0.5) : Color.conduitAccent)
            )
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(isDisabled)
        .accessibilityIdentifier(identifier ?? "rb.primary")
    }
}

/// 次要/安静按钮。
struct RBQuietButton: View {
    let title: String
    var systemImage: String? = nil
    var tint: Color = Color.conduitAccent
    var isDisabled: Bool = false
    var identifier: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(verbatim: title)
                    .scaledFont(.footnote.weight(.semibold))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .conduitGlassControl(cornerRadius: 17, tint: tint.opacity(0.10))
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(isDisabled)
        .accessibilityIdentifier(identifier ?? "rb.quiet")
    }
}

/// 表单输入框。
struct RBInputField: View {
    let placeholder: String
    @Binding var text: String
    var axisVertical: Bool = false
    var identifier: String? = nil
    var keyboard: UIKeyboardType = .default

    var body: some View {
        Group {
            if axisVertical {
                TextField(placeholder, text: $text, axis: .vertical)
                    .lineLimit(2...6)
            } else {
                TextField(placeholder, text: $text)
                    .keyboardType(keyboard)
            }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .scaledFont(.footnote)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 44, alignment: .topLeading)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityIdentifier(identifier ?? "rb.field")
    }
}

/// 分段选择条。
struct RBSegmentedChoice<Value: Hashable>: View {
    let items: [(value: Value, title: String)]
    @Binding var selection: Value
    var identifier: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.value) { item in
                Button {
                    selection = item.value
                } label: {
                    Text(verbatim: item.title)
                        .scaledFont(.caption.weight(selection == item.value ? .semibold : .regular))
                        .foregroundStyle(selection == item.value ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(selection == item.value ? Color.primary.opacity(0.12) : Color.clear)
                        )
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier((identifier ?? "rb.segment") + "." + "\(item.value)")
            }
        }
        .padding(4)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier ?? "rb.segment")
    }
}

/// 顶部错误横幅。
struct RBErrorBanner: View {
    let message: String
    var retryTitle: String? = "重试"
    var onRetry: (() -> Void)? = nil
    var identifier: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 14, weight: .semibold))
            Text(verbatim: message)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let onRetry {
                Button {
                    onRetry()
                } label: {
                    Text(verbatim: retryTitle ?? "重试")
                        .scaledFont(.caption.weight(.semibold))
                        .foregroundStyle(Color.conduitAccent)
                }
                .accessibilityIdentifier((identifier ?? "rb.error") + ".retry")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier ?? "rb.error")
    }
}

/// 行内值显示（标题+值）。
struct RBInfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(verbatim: label)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)
            Text(verbatim: value)
                .scaledFont(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}

/// 页面标题 + 可选右侧动作（用于无系统 navbar 的自定义头部）。
struct RBPageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let trailing: () -> Trailing

    init(title: String, subtitle: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .scaledFont(.title3.weight(.semibold))
                if let subtitle, !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
    }
}

/// 页面外框：背景 + 可滚动内容 + 统一内边距。
struct RBPageScaffold<Content: View>: View {
    let content: () -> Content
    var bottomPadding: CGFloat = 56

    init(bottomPadding: CGFloat = 56, @ViewBuilder content: @escaping () -> Content) {
        self.bottomPadding = bottomPadding
        self.content = content
    }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            ScrollView {
                content()
                    .padding(.horizontal, RBUI.pagePadding)
                    .padding(.top, 12)
                    .padding(.bottom, bottomPadding)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }
}
