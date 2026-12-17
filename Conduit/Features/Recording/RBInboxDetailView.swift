//
//  RBInboxDetailView.swift
//  Conduit
//
//  屏 03 详情：GET notifications/{seq} 取完整 title/body/source/createdAt；
//  录音类通知可拉 RBRecordingLibraryAPI.detail(id:) 并打开 RBRecordingDetailView；
//  taskId 可跳任务详情；fault 通道用醒目样式。
//

import SwiftUI
import UIKit

enum RBInboxDetailStrings {
    static let screenTitle = "通知详情"
    static let loadingTitle = "正在取正文…"
    static let errorTitle = "正文没取到"
    static let retry = "重试"
    static let noBody = "这条通知没有正文。"
    static let secretHidden = "机密通知只显示标题，正文不在 App 内展示。"
    static let bodySection = "正文"
    static let infoSection = "通知信息"
    static let relatedSection = "关联内容"
    static let copy = "复制"
    static let copied = "已复制"
    static let markRead = "标为已读"
    static let markUnread = "标为未读"
    static let faultTitle = "故障提醒"
    static let faultHint = "这是运维告警，请优先处理。"
    static let taskLinkTitle = "打开任务详情"
    static let recordingLinkTitle = "打开录音详情"
    static let recordingLoading = "正在读取关联录音…"
    static let recordingErrorTitle = "关联录音没取到"
    static let recordingMissing = "关联录音不存在或已删除。"
    static let labelSource = "来源"
    static let labelTime = "时间"
    static let labelSeq = "序号"
    static let labelKind = "类型"
    static let labelChannel = "通道"
    static let labelPrivacy = "隐私"
    static let labelRecId = "录音 ID"
    static let labelTaskId = "任务 ID"
    static let labelIdeaId = "点子 ID"
    static let labelDailyDate = "日报日期"
    static let labelConversationId = "会话 ID"
    static let labelRead = "已读状态"
    static let readValue = "已读"
    static let unreadValue = "未读"
    static let recordingFallbackTitle = "关联录音"
}

struct RBInboxDetailView: View {
    let item: RBInboxItem

    @ObservedObject private var store = RBInboxStore.shared
    @State private var detail: RBInboxDetail?
    @State private var isLoading = true
    @State private var errorText: String?
    @State private var recording: RBLibraryRecording?
    @State private var recordingLoading = false
    @State private var recordingError: String?
    @State private var copied = false

    private var currentItem: RBInboxItem {
        store.items.first { $0.seq == item.seq } ?? item
    }

    private var detailTitle: String {
        let text = (detail?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? item.taskTitle : text
    }

    private var isFault: Bool {
        item.isFaultChannel || (detail?.kind ?? "").lowercased() == "fault"
    }

    private var recId: String? {
        let direct = (detail?.recId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !direct.isEmpty { return direct }
        let value = (item.recId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private var taskId: String? {
        let direct = (detail?.taskId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !direct.isEmpty { return direct }
        let value = (item.taskId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if isFault {
                        faultBanner
                    }
                    headerCard
                    actionRow
                    if let syncError = store.readSyncError {
                        RBErrorBanner(
                            message: RBInboxStrings.syncErrorPrefix + syncError,
                            retryTitle: RBInboxDetailStrings.retry,
                            onRetry: { Task { await store.retryReadSync() } },
                            identifier: "rb.screen.03.detail.syncError"
                        )
                    }
                    bodyCard
                    if recId != nil || taskId != nil {
                        relatedCard
                    }
                    infoCard
                }
                .padding(.horizontal, RBUI.pagePadding)
                .padding(.top, 12)
                .padding(.bottom, 64)
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable {
                await load()
            }
        }
        .navigationTitle(Text(verbatim: RBInboxDetailStrings.screenTitle))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await load()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.03.detail")
    }

    // MARK: - 故障醒目样式

    private var faultBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: RBInboxDetailStrings.faultTitle)
                    .scaledFont(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                Text(verbatim: RBInboxDetailStrings.faultHint)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.orange.opacity(0.14),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.8), lineWidth: 1.5)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("rb.screen.03.detail.fault")
    }

    // MARK: - 头部

    private var headerCard: some View {
        RBCardBox {
            HStack(spacing: 6) {
                RBBadgeView(text: item.kindText, tint: isFault ? .orange : Color.conduitAccent)
                if let privacy = item.privacyText ?? RBInboxTime.privacyName(detail?.privacy) {
                    RBBadgeView(text: privacy, tint: .secondary)
                }
                Spacer(minLength: 0)
                Text(verbatim: currentItem.isRead ? RBInboxDetailStrings.readValue : RBInboxDetailStrings.unreadValue)
                    .scaledFont(.caption.weight(.semibold))
                    .foregroundStyle(currentItem.isRead ? Color.secondary : Color.conduitAccent)
                    .accessibilityIdentifier("rb.screen.03.detail.readState")
            }
            Text(verbatim: detailTitle)
                .scaledFont(.title3.weight(.semibold))
                .textSelection(.enabled)
                .accessibilityIdentifier("rb.screen.03.detail.title")
            HStack(spacing: 8) {
                Text(verbatim: RBInboxTime.sourceName(detail?.source ?? item.source))
                Text(verbatim: "·")
                Text(verbatim: RBInboxTime.absolute(detail?.createdAt ?? item.createdAt))
            }
            .scaledFont(.caption)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("rb.screen.03.detail.source")
        }
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            RBPrimaryButton(
                title: currentItem.isRead ? RBInboxDetailStrings.markUnread : RBInboxDetailStrings.markRead,
                systemImage: currentItem.isRead ? "envelope.badge" : "envelope.open",
                identifier: "rb.screen.03.detail.toggleRead"
            ) {
                let target = !currentItem.isRead
                Task { await store.setRead(seq: item.seq, read: target) }
            }
            RBQuietButton(
                title: copied ? RBInboxDetailStrings.copied : RBInboxDetailStrings.copy,
                systemImage: copied ? "checkmark" : "doc.on.doc",
                identifier: "rb.screen.03.detail.copy"
            ) {
                let text = (detail?.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                UIPasteboard.general.string = text.isEmpty ? detailTitle : text
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    copied = false
                }
            }
        }
    }

    // MARK: - 正文

    private var bodyCard: some View {
        RBCardBox {
            RBSectionHeader(title: RBInboxDetailStrings.bodySection)
            bodyContent
        }
        .accessibilityIdentifier("rb.screen.03.detail.bodyCard")
    }

    @ViewBuilder
    private var bodyContent: some View {
        if isLoading && detail == nil {
            RBStateView(
                kind: .loading,
                title: RBInboxDetailStrings.loadingTitle,
                identifier: "rb.screen.03.detail.loading"
            )
        } else if let errorText, detail == nil {
            RBStateView(
                kind: .error,
                title: RBInboxDetailStrings.errorTitle,
                message: errorText,
                actionTitle: RBInboxDetailStrings.retry,
                action: { Task { await load() } },
                identifier: "rb.screen.03.detail.error"
            )
        } else if item.privacyText == RBInboxStrings.privacySecretLabel
                    || RBInboxTime.privacyName(detail?.privacy) == RBInboxStrings.privacySecretLabel {
            Text(verbatim: RBInboxDetailStrings.secretHidden)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("rb.screen.03.detail.secret")
        } else {
            let text = (detail?.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                Text(verbatim: RBInboxDetailStrings.noBody)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("rb.screen.03.detail.body")
            } else {
                Text(verbatim: text)
                    .scaledFont(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("rb.screen.03.detail.body")
            }
        }
    }

    // MARK: - 关联任务/录音

    private var relatedCard: some View {
        RBCardBox {
            RBSectionHeader(title: RBInboxDetailStrings.relatedSection)
            if let taskId {
                NavigationLink {
                    RBTaskDetailView(taskId: taskId)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "checklist")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.conduitAccent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: RBInboxDetailStrings.taskLinkTitle)
                                .scaledFont(.footnote.weight(.semibold))
                            Text(verbatim: taskId)
                                .scaledFont(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("rb.screen.03.detail.taskLink")
            }
            if let recId {
                recordingLinkSection(recId: recId)
            }
        }
    }

    @ViewBuilder
    private func recordingLinkSection(recId: String) -> some View {
        if recordingLoading && recording == nil {
            HStack(spacing: 8) {
                ProgressView()
                Text(verbatim: RBInboxDetailStrings.recordingLoading)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("rb.screen.03.detail.recordingLoading")
        } else if let recording {
            NavigationLink {
                RBRecordingDetailView(recording: recording)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "waveform")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.conduitAccent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: recording.displayTitle)
                            .scaledFont(.footnote.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 6) {
                            Text(verbatim: recording.statusName)
                            Text(verbatim: "·")
                            Text(verbatim: recording.durationText)
                        }
                        .scaledFont(.caption2)
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel(Text(verbatim: RBInboxDetailStrings.recordingLinkTitle))
            .accessibilityIdentifier("rb.screen.03.detail.recordingLink")
        } else if let recordingError {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: recordingError)
                    .scaledFont(.footnote)
                    .foregroundStyle(.orange)
                RBQuietButton(
                    title: RBInboxDetailStrings.retry,
                    systemImage: "arrow.clockwise",
                    identifier: "rb.screen.03.detail.recordingRetry"
                ) {
                    Task { await loadRecording(recId: recId) }
                }
            }
        } else {
            Text(verbatim: RBInboxDetailStrings.recordingMissing)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 信息

    private var infoCard: some View {
        RBCardBox {
            RBSectionHeader(title: RBInboxDetailStrings.infoSection)
            infoRow(RBInboxDetailStrings.labelSource, RBInboxTime.sourceName(detail?.source ?? item.source))
            infoRow(RBInboxDetailStrings.labelTime, RBInboxTime.absolute(detail?.createdAt ?? item.createdAt))
            infoRow(RBInboxDetailStrings.labelSeq, String(detail?.seq ?? item.seq))
            infoRow(RBInboxDetailStrings.labelKind, RBInboxTime.kindName(detail?.kind ?? item.kind))
            if let privacy = item.privacyText ?? RBInboxTime.privacyName(detail?.privacy) {
                infoRow(RBInboxDetailStrings.labelPrivacy, privacy)
            }
            infoRow(
                RBInboxDetailStrings.labelRead,
                currentItem.isRead ? RBInboxDetailStrings.readValue : RBInboxDetailStrings.unreadValue
            )
            if let recId {
                infoRow(RBInboxDetailStrings.labelRecId, recId)
            }
            if let taskId {
                infoRow(RBInboxDetailStrings.labelTaskId, taskId)
            }
            if let ideaId = nonEmpty(detail?.ideaId ?? item.ideaId) {
                infoRow(RBInboxDetailStrings.labelIdeaId, ideaId)
            }
            if let dailyDate = nonEmpty(detail?.dailyDate ?? item.dailyDate) {
                infoRow(RBInboxDetailStrings.labelDailyDate, dailyDate)
            }
            if let conversationId = nonEmpty(detail?.conversationId ?? item.conversationId) {
                infoRow(RBInboxDetailStrings.labelConversationId, conversationId)
            }
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        RBInfoRow(label: label, value: value)
    }

    private func nonEmpty(_ value: String?) -> String? {
        let text = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    // MARK: - 数据

    private func load() async {
        if detail == nil {
            isLoading = true
        }
        do {
            let fetched = try await RBInboxAPI.detail(seq: item.seq)
            detail = fetched
            errorText = nil
            isLoading = false
            if currentItem.isUnread {
                await store.setRead(seq: item.seq, read: true)
            }
        } catch is CancellationError {
            isLoading = false
        } catch {
            errorText = error.localizedDescription
            isLoading = false
        }
        if let recId {
            await loadRecording(recId: recId)
        }
    }

    private func loadRecording(recId: String) async {
        guard !recordingLoading else { return }
        recordingLoading = true
        do {
            recording = try await RBRecordingLibraryAPI.detail(id: recId)
            recordingError = nil
        } catch {
            recordingError = error.localizedDescription
        }
        recordingLoading = false
    }
}
