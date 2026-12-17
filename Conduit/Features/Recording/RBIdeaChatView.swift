//
//  RBIdeaChatView.swift
//  Conduit
//
//  屏 13「问（多轮）」：顶部模式切换「深聊 / 快问」。
//  - 深聊：多轮消息流（用户/助手/任务结果）、2 秒轮询、失败重试（同一 clientMsgId）、
//    复制/ShareLink 导出对话；
//  - 快问：POST brain/ask（带 context {recordingId: ideaId}）→ 轮询 job →
//    展示 answer 与 actions（open_recording 提示 / create_task 真建任务 / open_settings 提示）。
//  ideaId 为空时禁止发送并提示。
//

import SwiftUI
import UIKit

enum RBIdeaChatMode: String, Hashable {
    case chat
    case quick

    var title: String {
        self == .chat ? RBIdeaChatStrings.modeChat : RBIdeaChatStrings.modeQuick
    }
}

struct RBIdeaChatView: View {
    let ideaId: String
    var ideaTitle: String?

    @StateObject private var store: RBIdeaChatStore
    @State private var mode: RBIdeaChatMode = .chat
    @State private var input = ""
    @State private var notice: String?
    @State private var noticeTask: Task<Void, Never>?
    @FocusState private var inputFocused: Bool

    init(ideaId: String = "", ideaTitle: String? = nil) {
        self.ideaId = ideaId
        self.ideaTitle = ideaTitle
        _store = StateObject(wrappedValue: RBIdeaChatStore(ideaId: ideaId))
    }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            VStack(spacing: 0) {
                modeBar
                if let notice, !notice.isEmpty {
                    noticeBanner(notice)
                }
                if !store.hasIdeaId {
                    missingIdBanner
                }
                content
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .navigationTitle(Text(verbatim: RBIdeaChatStrings.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { moreMenu }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.13")
        .task { await store.load() }
        .onDisappear {
            noticeTask?.cancel()
            store.stopPolling()
            store.cancelAsk()
        }
    }

    // MARK: - 顶部

    private var subtitleText: String {
        let fromStore = store.ideaTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !fromStore.isEmpty { return fromStore }
        let hint = (ideaTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !hint.isEmpty { return hint }
        return ideaId
    }

    private var modeBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                modeButton(.chat, identifier: "askModeChat")
                modeButton(.quick, identifier: "askModeQuick")
            }
            .padding(4)
            .conduitGlassControl(cornerRadius: 16, interactive: false)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("askMode")

            if !subtitleText.isEmpty {
                Text(verbatim: subtitleText)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("chatIdeaTitle")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private func modeButton(_ item: RBIdeaChatMode, identifier: String) -> some View {
        let selected = mode == item
        return Button {
            withAnimation(.easeOut(duration: 0.15)) { mode = item }
        } label: {
            Text(verbatim: item.title)
                .scaledFont(.footnote.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(selected ? Color.primary.opacity(0.10) : Color.clear)
                )
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var moreMenu: some View {
        Menu {
            Button {
                copyConversation()
            } label: {
                Label {
                    Text(verbatim: RBIdeaChatStrings.copyConversation)
                } icon: {
                    Image(systemName: "doc.on.doc")
                }
            }
            if !conversationText.isEmpty {
                ShareLink(item: conversationText) {
                    Label {
                        Text(verbatim: RBIdeaChatStrings.exportConversation)
                    } icon: {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
            Button(role: .destructive) {
                input = ""
                inputFocused = false
                showNotice(RBIdeaChatStrings.clearedInput)
            } label: {
                Label {
                    Text(verbatim: RBIdeaChatStrings.clearInput)
                } icon: {
                    Image(systemName: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel(Text(verbatim: RBIdeaChatStrings.more))
        .accessibilityIdentifier("chatMenu")
    }

    private func noticeBanner(_ text: String) -> some View {
        Text(verbatim: text)
            .scaledFont(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .conduitGlassControl(cornerRadius: 12, interactive: false)
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("askNotice")
    }

    private var missingIdBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
            Text(verbatim: RBIdeaChatStrings.emptyIdeaId)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 12, interactive: false)
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .accessibilityIdentifier("chatMissingIdea")
    }

    @ViewBuilder
    private var content: some View {
        if mode == .chat {
            chatContent
        } else {
            quickContent
        }
    }

    // MARK: - 深聊

    private var chatContent: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if !store.hasIdeaId {
                        RBStateView(
                            kind: .empty,
                            title: RBIdeaChatStrings.emptyTitle,
                            message: RBIdeaChatStrings.emptyIdeaId,
                            identifier: "chatMissingState"
                        )
                    } else if store.messages.isEmpty && store.isLoading {
                        RBStateView(
                            kind: .loading,
                            title: RBIdeaChatStrings.loading,
                            identifier: "chatLoading"
                        )
                    } else if store.messages.isEmpty && store.displayedError == nil {
                        chatEmptyState
                    } else {
                        ForEach(Array(store.messages.enumerated()), id: \.element.id) { index, message in
                            bubble(message, groupEnd: isGroupEnd(index))
                                .id(message.seq)
                        }
                        if let error = store.displayedError, !error.isEmpty {
                            failureBubble(error)
                        }
                        if showsThinking {
                            thinkingBubble
                                .id("chatThinkingBubble")
                        }
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("chatBottom")
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: store.messages.count) { _, _ in scrollToBottom(proxy) }
            .onChange(of: store.pending) { _, _ in scrollToBottom(proxy) }
            .onAppear { scrollToBottom(proxy) }
        }
    }

    private var chatEmptyState: some View {
        VStack(spacing: 12) {
            RBStateView(
                kind: .empty,
                title: RBIdeaChatStrings.emptyTitle,
                message: RBIdeaChatStrings.emptyMessage,
                identifier: "chatEmpty"
            )
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(RBIdeaChatStrings.chatSuggestions.enumerated()), id: \.offset) { index, text in
                        suggestionChip(text, identifier: "chatSuggestion-\(index)") {
                            input = text
                            inputFocused = true
                        }
                    }
                }
                .padding(.vertical, 1)
            }
        }
        .padding(.top, 16)
    }

    private func suggestionChip(_ text: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: text)
                .scaledFont(.caption)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Color.primary.opacity(0.06), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(Text(verbatim: text))
    }

    @ViewBuilder
    private func bubble(_ message: RBIdeaChatMessage, groupEnd: Bool) -> some View {
        if message.isTaskResult {
            taskResultBubble(message)
        } else if message.isUser {
            userBubble(message, groupEnd: groupEnd)
        } else {
            assistantBubble(message, groupEnd: groupEnd)
        }
    }

    private func userBubble(_ message: RBIdeaChatMessage, groupEnd: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 4) {
                VStack(alignment: .leading, spacing: 6) {
                    if message.isVoice {
                        voiceBadge(durationMs: message.durationMs)
                    }
                    Text(verbatim: message.text)
                        .scaledFont(.body)
                        .foregroundStyle(.primary)
                        .lineSpacing(4)
                        .multilineTextAlignment(.leading)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 16,
                        bottomLeadingRadius: 16,
                        bottomTrailingRadius: 4,
                        topTrailingRadius: 16,
                        style: .continuous
                    )
                    .fill(Color.conduitAccent.opacity(0.14))
                )
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 16,
                        bottomLeadingRadius: 16,
                        bottomTrailingRadius: 4,
                        topTrailingRadius: 16,
                        style: .continuous
                    )
                    .strokeBorder(Color.conduitAccent.opacity(0.20), lineWidth: 1)
                )
                .accessibilityIdentifier(message.isVoice ? "chatVoiceBubble" : "chatUserBubble")

                if groupEnd, let stamp = timeLabel(message.at) {
                    Text(verbatim: stamp)
                        .scaledFont(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func voiceBadge(durationMs: Int?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "waveform")
                .font(.system(size: 11, weight: .semibold))
            Text(verbatim: RBIdeaChatStrings.voiceBadge)
                .scaledFont(.caption2.weight(.semibold))
            if let durationMs, durationMs > 0 {
                let seconds = max(1, Int((Double(durationMs) / 1000.0).rounded()))
                Text(verbatim: "\(seconds)″")
                    .scaledFont(.caption2)
            }
        }
        .foregroundStyle(Color.conduitAccent)
    }

    private func assistantBubble(_ message: RBIdeaChatMessage, groupEnd: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                VStack(alignment: .leading, spacing: 6) {
                    whoRow
                    Text(verbatim: message.text)
                        .scaledFont(.body)
                        .foregroundStyle(.primary)
                        .lineSpacing(4)
                        .multilineTextAlignment(.leading)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 16,
                        bottomLeadingRadius: 4,
                        bottomTrailingRadius: 16,
                        topTrailingRadius: 16,
                        style: .continuous
                    )
                    .fill(Color.primary.opacity(0.05))
                )
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 16,
                        bottomLeadingRadius: 4,
                        bottomTrailingRadius: 16,
                        topTrailingRadius: 16,
                        style: .continuous
                    )
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
                .contextMenu {
                    Button {
                        copyText(message.text)
                    } label: {
                        Label {
                            Text(verbatim: RBIdeaChatStrings.copyReply)
                        } icon: {
                            Image(systemName: "doc.on.doc")
                        }
                    }
                }

                if groupEnd, let stamp = timeLabel(message.at) {
                    Text(verbatim: stamp)
                        .scaledFont(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 44)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chatAssistantBubble")
    }

    private var whoRow: some View {
        HStack(spacing: 5) {
            Image(systemName: "bubble.left")
                .font(.system(size: 11, weight: .medium))
            Text(verbatim: RBIdeaChatStrings.assistantName)
                .scaledFont(.caption)
                .lineLimit(1)
        }
        .foregroundStyle(Color.conduitAccent)
    }

    private func taskResultBubble(_ message: RBIdeaChatMessage) -> some View {
        HStack {
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                Text(verbatim: message.text)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                let status = (message.taskStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !status.isEmpty {
                    RBBadgeView(text: RBIdeaChatStrings.taskStatusPrefix + status, tint: Color.conduitAccent)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.primary.opacity(0.05)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chatTaskResult")
    }

    private var showsThinking: Bool {
        (store.pending || store.isSending) && store.messages.isEmpty == false
    }

    private var thinkingBubble: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                whoRow
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(verbatim: RBIdeaChatStrings.thinking)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("chatThinking")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                UnevenRoundedRectangle(
                    topLeadingRadius: 16,
                    bottomLeadingRadius: 4,
                    bottomTrailingRadius: 16,
                    topTrailingRadius: 16,
                    style: .continuous
                )
                .fill(Color.primary.opacity(0.05))
            )
            .overlay(
                UnevenRoundedRectangle(
                    topLeadingRadius: 16,
                    bottomLeadingRadius: 4,
                    bottomTrailingRadius: 16,
                    topTrailingRadius: 16,
                    style: .continuous
                )
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
            Spacer(minLength: 44)
        }
    }

    private func failureBubble(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 12, weight: .semibold))
                Text(verbatim: RBIdeaChatStrings.replyFailedTitle)
                    .scaledFont(.caption.weight(.semibold))
            }
            .foregroundStyle(.orange)

            Text(verbatim: text)
                .scaledFont(.footnote)
                .foregroundStyle(.primary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

            if !store.pending && !store.isSending {
                Button {
                    retryChat()
                } label: {
                    Text(verbatim: RBIdeaChatStrings.retry)
                        .scaledFont(.footnote.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(Capsule().fill(Color.orange.opacity(0.12)))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("chatErrorRetry")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: 16,
                bottomLeadingRadius: 4,
                bottomTrailingRadius: 16,
                topTrailingRadius: 16,
                style: .continuous
            )
            .fill(Color.orange.opacity(0.08))
        )
        .overlay(
            UnevenRoundedRectangle(
                topLeadingRadius: 16,
                bottomLeadingRadius: 4,
                bottomTrailingRadius: 16,
                topTrailingRadius: 16,
                style: .continuous
            )
            .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chatErrorBar")
    }

    private func isGroupEnd(_ index: Int) -> Bool {
        let messages = store.messages
        guard index >= 0, index < messages.count else { return false }
        guard index + 1 < messages.count else { return true }
        let current = messages[index]
        let next = messages[index + 1]
        return next.isUser != current.isUser || next.isTaskResult != current.isTaskResult
    }

    private func timeLabel(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let date = RBDate.parse(trimmed) {
            return RBDate.clockFormatter.string(from: date)
        }
        return trimmed.count <= 8 ? trimmed : nil
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo("chatBottom", anchor: .bottom)
        }
    }

    // MARK: - 快问

    private var quickContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if !store.hasIdeaId {
                    RBStateView(
                        kind: .empty,
                        title: RBIdeaChatStrings.quickEmptyTitle,
                        message: RBIdeaChatStrings.emptyIdeaId,
                        identifier: "quickAskMissingState"
                    )
                } else {
                    quickContextRow
                    if store.askEntries.isEmpty {
                        quickEmptyState
                    } else {
                        ForEach(store.askEntries) { entry in
                            quickEntryCard(entry)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 12)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var quickContextRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "scope")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.conduitAccent)
            Text(verbatim: quickContextText)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("quickAskContext")
    }

    private var quickContextText: String {
        guard store.hasIdeaId else { return RBIdeaChatStrings.quickContextNone }
        let label = subtitleText.isEmpty ? store.ideaId : subtitleText
        return RBIdeaChatStrings.quickContextPrefix + label
    }

    private var quickEmptyState: some View {
        VStack(spacing: 12) {
            RBStateView(
                kind: .empty,
                title: RBIdeaChatStrings.quickEmptyTitle,
                message: RBIdeaChatStrings.quickEmptyMessage,
                identifier: "quickAskEmpty"
            )
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(RBIdeaChatStrings.quickSuggestions.enumerated()), id: \.offset) { index, text in
                        suggestionChip(text, identifier: "quickSuggestion-\(index)") {
                            input = text
                            inputFocused = true
                        }
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    private func quickEntryCard(_ entry: RBIdeaAskEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "text.bubble.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.conduitAccent)
                    .accessibilityHidden(true)
                Text(verbatim: entry.question)
                    .scaledFont(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                Spacer(minLength: 8)
                Text(verbatim: RBUI.dateText(entry.createdAt))
                    .scaledFont(.caption2)
                    .foregroundStyle(.tertiary)
            }

            if entry.isPending {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(verbatim: RBIdeaChatStrings.thinkingQuick)
                        .scaledFont(.footnote)
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("quickAskThinking")
            } else {
                if !entry.answer.isEmpty {
                    Text(verbatim: entry.answer)
                        .scaledFont(.footnote)
                        .foregroundStyle(.primary)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("quickAskAnswer")
                } else if (entry.error ?? "").isEmpty {
                    Text(verbatim: RBIdeaChatStrings.answerEmpty)
                        .scaledFont(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("quickAskAnswer")
                }
                if let error = entry.error, !error.isEmpty {
                    Text(verbatim: error)
                        .scaledFont(.footnote)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("quickAskError")
                }
                if !entry.actions.isEmpty {
                    actionList(entry)
                }
                if entry.actions.isEmpty, !(entry.error ?? "").isEmpty {
                    Button {
                        Task { @MainActor in
                            await store.askQuick(entry.question)
                        }
                    } label: {
                        Text(verbatim: RBIdeaChatStrings.retry)
                            .scaledFont(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(Capsule().fill(Color.orange.opacity(0.12)))
                    }
                    .buttonStyle(PressableButtonStyle())
                    .disabled(store.isAsking)
                    .accessibilityIdentifier("quickAskRetry")
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quickAskEntry")
    }

    private func actionList(_ entry: RBIdeaAskEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: RBIdeaChatStrings.actionsTitle)
                .scaledFont(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(entry.actions) { action in
                Button {
                    Task { @MainActor in
                        let text = await store.performAskAction(action, entry: entry)
                        showNotice(text)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: Self.symbol(for: action.kind))
                            .font(.system(size: 11, weight: .semibold))
                        Text(verbatim: action.label.isEmpty ? action.kind : action.label)
                            .scaledFont(.caption.weight(.semibold))
                        Spacer(minLength: 4)
                    }
                    .foregroundStyle(Color.conduitAccent)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 32)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .conduitGlassControl(cornerRadius: 14, interactive: false)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("askAction-\(action.kind)")
            }
        }
    }

    private static func symbol(for kind: String) -> String {
        switch kind.lowercased() {
        case "open_recording": return "waveform"
        case "create_task": return "checklist"
        case "open_settings": return "gearshape"
        default: return "arrow.right.circle"
        }
    }

    // MARK: - 底部输入条

    private var inputPlaceholder: String {
        mode == .chat ? RBIdeaChatStrings.inputPlaceholderChat : RBIdeaChatStrings.inputPlaceholderQuick
    }

    private var canSend: Bool {
        guard store.hasIdeaId else { return false }
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if mode == .chat {
            return !store.pending && !store.isSending
        }
        return !store.isAsking
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(inputPlaceholder, text: $input, axis: .vertical)
                .lineLimit(1...4)
                .focused($inputFocused)
                .scaledFont(.footnote)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(minHeight: 44, alignment: .topLeading)
                .background(
                    Color.primary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .accessibilityIdentifier("chatInput")

            Button {
                submit()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(
                        Circle().fill(canSend ? Color.conduitAccent : Color.secondary.opacity(0.45))
                    )
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(!canSend)
            .accessibilityLabel(Text(verbatim: RBIdeaChatStrings.send))
            .accessibilityIdentifier("chatSend")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(.ultraThinMaterial)
    }

    // MARK: - 动作

    private var conversationText: String {
        if mode == .chat {
            return store.chatTranscriptText()
        }
        return store.quickTranscriptText()
    }

    private func copyConversation() {
        let text = conversationText
        guard !text.isEmpty else {
            showNotice(RBIdeaChatStrings.noConversation)
            return
        }
        UIPasteboard.general.string = text
        showNotice(RBIdeaChatStrings.copiedConversation)
    }

    private func copyText(_ text: String) {
        UIPasteboard.general.string = text
        showNotice(RBIdeaChatStrings.copiedReply)
    }

    private func submit() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard store.hasIdeaId else {
            showNotice(RBIdeaChatStrings.emptyIdeaId)
            return
        }
        guard !text.isEmpty else {
            showNotice(RBIdeaChatStrings.emptyQuestion)
            return
        }
        if mode == .chat {
            guard !store.pending, !store.isSending else { return }
            input = ""
            Task { @MainActor in
                await store.send(text)
            }
        } else {
            guard !store.isAsking else { return }
            input = ""
            inputFocused = false
            Task { @MainActor in
                await store.askQuick(text)
            }
        }
    }

    private func retryChat() {
        Task { @MainActor in
            await store.retry()
        }
    }

    @MainActor
    private func showNotice(_ text: String) {
        noticeTask?.cancel()
        notice = text
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            if notice == text { notice = nil }
        }
    }
}
