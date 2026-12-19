//
//  RBRecordingPendingView.swift
//  Conduit
//
//  屏 12「本机待处理」：读取 RBRecordingController 暴露的本机索引
//  （RecordingStore.recordingsSnapshot）与系统后台队列 pendingLocalIds()；
//  展示 pending / 失败 / 已上传本机副本，支持重试、全部重试、删除本机录音
//  （不影响服务端）、刷新与导出待传 id JSON。
//

import SwiftUI

// MARK: - 固定文案

enum RBPendingStrings {
    static let title = "本机待处理"
    static let subtitle = "本机队列 · 重试 · 删除 · 导出待传 ID"
    static let refresh = "刷新"
    static let refreshing = "刷新中…"
    static let retryAll = "全部重试"
    static let retryingAll = "重试中…"
    static let exportButton = "导出待传 ID"
    static let exportTitle = "待传录音 ID 列表"
    static let pendingStat = "待传"
    static let failedStat = "失败"
    static let uploadedStat = "已上传本机"
    static let sectionFailed = "失败"
    static let sectionPending = "等待上传"
    static let sectionUploaded = "已上传 · 本机副本"
    static let retry = "重试"
    static let delete = "删除"
    static let cancel = "取消"
    static let emptyTitle = "现在没有本机录音"
    static let emptyMessage = "录完音会自动上传；已上传的本机副本与服务端记录会分别列在这里。"
    static let loadingTitle = "正在清点本机队列…"
    static let blockedText = "本机文件不完整，不能重传；可删除后重录。"
    static let queuedText = "在系统队列里"
    static let noSizeText = "大小未知"
    static let deleteTitle = "删除这条本机录音？"
    static let deleteConfirm = "删除本机录音"
    static let deleteMessage = "只删除这台 iPhone 上的本机音频与上传任务，不影响已上传到服务端的录音。"
    static let deletedLocal = "已删除本机录音（服务端记录不受影响）"
    static let blockedCannotRetry = "这条音频文件不完整，传不上去；可以删掉后重录。"
    static let retryQueued = "已重新排队，正在上传"
    static let retryFailedPrefix = "重试没成功："
    static let retryAllQueuedPrefix = "已重新排队 "
    static let retryAllQueuedSuffix = " 条"
    static let retryAllNone = "没有可重试的录音"
    static let refreshed = "队列已刷新"
    static let unknownTitle = "本地录音"
    static let healthChecking = "正在检查连接与队列…"
    static let healthReady = "连接正常，队列会自动上传。"
    static let healthNeedsLogin = "需重新登录 Hermes：本地录音保留，登录后自动续传。"
    static let healthNotSignedIn = "尚未登录 Hermes：录音会先保存在本机，登录后自动续传。"
    static let healthProxyDown = "Hermes 代理暂不可用：本地录音保留，恢复后自动续传。"
    static let healthOffline = "当前网络不可用：本地录音保留，恢复后自动续传。"
    static let blockedHintPrefix = "有 "
    static let blockedHintSuffix = " 条本机音频不完整，不能重传，可删除后重录。"
    static let localCountTitle = "本机音频"
    static let healthTitle = "队列健康"
    static let refreshAccessibility = "刷新本机队列"
}

struct RBPendingExportItem: Codable {
    let localId: String
    let serverId: String?
    let status: String
    let recordedAt: Date
    let durationMs: Int
    let fileName: String
    let error: String?
    let queued: Bool
}

// MARK: - 屏 12

struct RBRecordingPendingView: View {
    @ObservedObject private var controller = RBRecordingController.shared

    @State private var recordings: [Recording] = []
    @State private var queuedIds: Set<String> = []
    @State private var pendingDelete: Recording? = nil
    @State private var notice: String? = nil
    @State private var noticeTask: Task<Void, Never>? = nil
    @State private var isRetryingAll = false
    @State private var isRefreshing = false

    private var pendingItems: [Recording] {
        recordings.filter {
            $0.status == .pending || $0.status == .uploading || $0.status == .needsLogin
        }
    }

    private var failedItems: [Recording] {
        recordings.filter { $0.status == .failed }
    }

    private var uploadedItems: [Recording] {
        recordings.filter { $0.status == .uploaded && controller.hasLocalAudio($0) }
    }

    private var nonUploadedItems: [Recording] {
        recordings.filter { $0.status != .uploaded }
    }

    private var blockedCount: Int {
        nonUploadedItems.filter { RecordingStore.isBlockedFromUpload($0) }.count
    }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    headerBlock
                    healthCard
                    statCard
                    actionsRow
                    if let notice, !notice.isEmpty {
                        Text(verbatim: notice)
                            .scaledFont(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .conduitGlassControl(cornerRadius: 14, interactive: false)
                            .accessibilityIdentifier("rb.pending.notice")
                    }
                    content
                }
                .padding(.horizontal, RBUI.pagePadding)
                .padding(.top, 12)
                .padding(.bottom, 56)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .refreshable { await refreshAll() }
        }
        .navigationTitle(Text(verbatim: RBPendingStrings.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await refreshAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(Text(verbatim: RBPendingStrings.refreshAccessibility))
                .accessibilityIdentifier("rb.pending.toolbarRefresh")
            }
        }
        .task {
            reload()
            await controller.refreshPending()
            reload()
        }
        .onChange(of: controller.pendingCount) { _, _ in reload() }
        .onChange(of: controller.health) { _, _ in reload() }
        .confirmationDialog(
            RBPendingStrings.deleteTitle,
            isPresented: deleteBinding,
            titleVisibility: .visible
        ) {
            Button(RBPendingStrings.deleteConfirm, role: .destructive) { confirmDelete() }
            Button(RBPendingStrings.cancel, role: .cancel) { pendingDelete = nil }
        } message: {
            Text(verbatim: RBPendingStrings.deleteMessage)
        }
        .onDisappear { noticeTask?.cancel() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.12")
    }

    // MARK: 头部 / 健康 / 统计

    private var headerBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: RBPendingStrings.title)
                .scaledFont(.title3.weight(.semibold))
            Text(verbatim: RBPendingStrings.subtitle)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var healthCard: some View {
        let summary = healthSummary
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: summary.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(summary.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: RBPendingStrings.healthTitle)
                    .scaledFont(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(verbatim: summary.text)
                    .scaledFont(.footnote)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
                if blockedCount > 0 {
                    Text(verbatim: RBPendingStrings.blockedHintPrefix + "\(blockedCount)" + RBPendingStrings.blockedHintSuffix)
                        .scaledFont(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 18, interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.pending.health")
    }

    private var statCard: some View {
        RBCardBox {
            HStack(alignment: .center, spacing: 10) {
                statItem(
                    value: "\(nonUploadedItems.count)",
                    label: RBPendingStrings.pendingStat,
                    identifier: "rb.pending.count"
                )
                Divider().frame(height: 28)
                statItem(
                    value: "\(failedItems.count)",
                    label: RBPendingStrings.failedStat,
                    identifier: "rb.pending.failedCount"
                )
                Divider().frame(height: 28)
                statItem(
                    value: "\(uploadedItems.count)",
                    label: RBPendingStrings.uploadedStat,
                    identifier: "rb.pending.uploadedCount"
                )
            }
        }
    }

    private func statItem(value: String, label: String, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value)
                .scaledFont(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .accessibilityIdentifier(identifier)
            Text(verbatim: label)
                .scaledFont(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    // MARK: 动作

    private var actionsRow: some View {
        HStack(spacing: 8) {
            Button {
                Task { await refreshAll() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                    Text(verbatim: isRefreshing ? RBPendingStrings.refreshing : RBPendingStrings.refresh)
                        .scaledFont(.footnote.weight(.semibold))
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
            }
            .buttonStyle(PressableButtonStyle())
            .conduitGlassControl(cornerRadius: 18)
            .disabled(isRefreshing)
            .accessibilityIdentifier("rb.pending.refresh")

            Button {
                retryAll()
            } label: {
                Text(verbatim: isRetryingAll ? RBPendingStrings.retryingAll : RBPendingStrings.retryAll)
                    .scaledFont(.footnote.weight(.semibold))
                    .foregroundStyle(Color.conduitAccent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
            }
            .buttonStyle(PressableButtonStyle())
            .conduitGlassControl(cornerRadius: 18, tint: Color.conduitAccent.opacity(0.12))
            .disabled(isRetryingAll)
            .accessibilityIdentifier("rb.pending.retryAll")

            Spacer(minLength: 4)

            ShareLink(item: exportJSON) {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 12, weight: .semibold))
                    Text(verbatim: RBPendingStrings.exportButton)
                        .scaledFont(.footnote.weight(.semibold))
                }
                .foregroundStyle(Color.conduitAccent)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .conduitGlassControl(cornerRadius: 18, tint: Color.conduitAccent.opacity(0.12))
            }
            .accessibilityIdentifier("rb.pending.export")
        }
    }

    // MARK: 正文

    @ViewBuilder
    private var content: some View {
        if recordings.isEmpty {
            RBStateView(
                kind: .empty,
                title: RBPendingStrings.emptyTitle,
                message: RBPendingStrings.emptyMessage,
                identifier: "rb.pending.empty"
            )
        } else {
            if !failedItems.isEmpty {
                sectionHeader(RBPendingStrings.sectionFailed, count: failedItems.count, identifier: "rb.pending.section.failed")
                ForEach(failedItems) { item in
                    row(item)
                }
            }
            if !pendingItems.isEmpty {
                sectionHeader(RBPendingStrings.sectionPending, count: pendingItems.count, identifier: "rb.pending.section.pending")
                ForEach(pendingItems) { item in
                    row(item)
                }
            }
            if !uploadedItems.isEmpty {
                sectionHeader(RBPendingStrings.sectionUploaded, count: uploadedItems.count, identifier: "rb.pending.section.uploaded")
                ForEach(uploadedItems) { item in
                    row(item)
                }
            }
        }
    }

    private func sectionHeader(_ title: String, count: Int, identifier: String) -> some View {
        RBSectionHeader(title: title, trailing: "\(count) 条", identifier: identifier)
    }

    private func rowHeader(_ item: Recording, queued: Bool, showsChevron: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: displayTitle(item))
                    .scaledFont(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Text(verbatim: metaText(item, queued: queued))
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 6)
            RBBadgeView(text: item.status.displayName, tint: statusTint(item.status))
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }

    private func row(_ item: Recording) -> some View {
        let blocked = RecordingStore.isBlockedFromUpload(item)
        let queued = queuedIds.contains(RecordingStore.idString(item.localId))
        let localId = RecordingStore.idString(item.localId)
        let detailId: String? = {
            guard item.status == .uploaded,
                  let serverId = item.serverId?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !serverId.isEmpty else { return nil }
            return serverId
        }()
        return VStack(alignment: .leading, spacing: 8) {
            if let detailId {
                NavigationLink {
                    RBRecordingDetailView(recording: RBLibraryRecording(id: detailId))
                } label: {
                    rowHeader(item, queued: queued, showsChevron: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("rb.pending.open.\(localId)")
            } else {
                rowHeader(item, queued: queued, showsChevron: false)
            }
            if blocked {
                Text(verbatim: RBPendingStrings.blockedText)
                    .scaledFont(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if let error = item.lastError, !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(verbatim: error)
                    .scaledFont(.caption)
                    .foregroundStyle(item.status == .failed ? .red : .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("rb.pending.row.error")
            }
            HStack(spacing: 8) {
                if item.status != .uploaded, !blocked {
                    Button {
                        retry(item)
                    } label: {
                        Text(verbatim: RBPendingStrings.retry)
                            .scaledFont(.caption.weight(.semibold))
                            .foregroundStyle(Color.conduitAccent)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 32)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .conduitGlassControl(cornerRadius: 16, tint: Color.conduitAccent.opacity(0.12))
                    .accessibilityIdentifier("rb.pending.retry")
                }
                Spacer(minLength: 4)
                Button {
                    pendingDelete = item
                } label: {
                    Text(verbatim: RBPendingStrings.delete)
                        .scaledFont(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                }
                .buttonStyle(PressableButtonStyle())
                .conduitGlassControl(cornerRadius: 16, tint: Color.red.opacity(0.10))
                .accessibilityIdentifier("rb.pending.delete")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 18, interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.pending.row")
        .accessibilityValue(localId)
    }

    // MARK: 读数

    private var healthSummary: (text: String, symbol: String, tint: Color) {
        let queueHealth = controller.localQueueHealth
        if queueHealth.hasNeedsLogin || controller.health == .needsRelogin {
            return (RBPendingStrings.healthNeedsLogin, "person.crop.circle.badge.exclamationmark", .orange)
        }
        if controller.health == .notSignedIn {
            return (RBPendingStrings.healthNotSignedIn, "person.crop.circle.badge.exclamationmark", .orange)
        }
        if queueHealth.proxyUnavailable || controller.health == .proxyUnavailable {
            return (RBPendingStrings.healthProxyDown, "exclamationmark.icloud", .orange)
        }
        if queueHealth.networkUnavailable || controller.health == .offline {
            return (RBPendingStrings.healthOffline, "wifi.slash", .secondary)
        }
        if controller.health == .ready {
            return (RBPendingStrings.healthReady, "checkmark.icloud", .green)
        }
        return (RBPendingStrings.healthChecking, "arrow.triangle.2.circlepath.icloud", .secondary)
    }

    private var exportJSON: String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let rows = nonUploadedItems.map { item in
            RBPendingExportItem(
                localId: RecordingStore.idString(item.localId),
                serverId: item.serverId,
                status: item.status.rawValue,
                recordedAt: item.recordedAt,
                durationMs: item.durationMs,
                fileName: item.fileName,
                error: item.lastError,
                queued: queuedIds.contains(RecordingStore.idString(item.localId))
            )
        }
        guard let data = try? encoder.encode(rows), let text = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return text
    }

    private func displayTitle(_ item: Recording) -> String {
        if (item.source ?? "").contains("A5") || (item.source ?? "").contains("录音卡") {
            let device = (item.deviceName ?? "").isEmpty ? "A5 录音卡" : (item.deviceName ?? "A5 录音卡")
            return "\(device) · \(RBUI.dateText(item.recordedAt))"
        }
        let name = (item.fileName as NSString).lastPathComponent
        let base: String
        if let dot = name.lastIndex(of: ".") {
            base = String(name[..<dot])
        } else {
            base = name
        }
        if base.isEmpty {
            return RBPendingStrings.unknownTitle + " · " + RBUI.dateText(item.recordedAt)
        }
        return base == RecordingStore.idString(item.localId)
            ? RBPendingStrings.unknownTitle + " · " + RBUI.dateText(item.recordedAt)
            : base
    }

    private func metaText(_ item: Recording, queued: Bool) -> String {
        var parts: [String] = [
            RBUI.dateText(item.recordedAt),
            RBUI.durationText(ms: item.durationMs),
            sizeText(item)
        ]
        if (item.source ?? "").contains("A5") || (item.source ?? "").contains("录音卡") {
            parts.insert("来源 " + ((item.deviceName ?? "").isEmpty ? "A5 录音卡" : (item.deviceName ?? "A5 录音卡")), at: 0)
        }
        if queued {
            parts.append(RBPendingStrings.queuedText)
        }
        return parts.joined(separator: " · ")
    }

    private func sizeText(_ item: Recording) -> String {
        let url = controller.localFileURL(for: item)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value, size > 0 else {
            return RBPendingStrings.noSizeText
        }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    private func statusTint(_ status: UploadStatus) -> Color {
        switch status {
        case .pending, .uploading: return Color.conduitAccent
        case .failed: return .red
        case .needsLogin: return .orange
        case .uploaded: return .green
        }
    }

    // MARK: 逻辑

    private var deleteBinding: Binding<Bool> {
        Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )
    }

    @MainActor
    private func reload() {
        recordings = controller.localRecordings().sorted { $0.recordedAt > $1.recordedAt }
        queuedIds = controller.queuedLocalIds()
    }

    @MainActor
    private func refreshAll() async {
        if isRefreshing { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await controller.refreshPending()
        reload()
        setNotice(RBPendingStrings.refreshed)
    }

    @MainActor
    private func retry(_ item: Recording) {
        if RecordingStore.isBlockedFromUpload(item) {
            setNotice(RBPendingStrings.blockedCannotRetry)
            return
        }
        controller.retryLocal(localId: item.localId)
        reload()
        setNotice(RBPendingStrings.retryQueued)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            await controller.refreshPending()
            reload()
            if let latest = controller.localRecordings().first(where: { $0.localId == item.localId }),
               latest.status == .failed,
               let error = latest.lastError {
                setNotice(RBPendingStrings.retryFailedPrefix + error)
            }
        }
    }

    @MainActor
    private func retryAll() {
        guard !isRetryingAll else { return }
        isRetryingAll = true
        Task { @MainActor in
            let count = await controller.retryAllLocal()
            reload()
            isRetryingAll = false
            if count > 0 {
                setNotice(RBPendingStrings.retryAllQueuedPrefix + "\(count)" + RBPendingStrings.retryAllQueuedSuffix)
            } else {
                setNotice(RBPendingStrings.retryAllNone)
            }
        }
    }

    @MainActor
    private func confirmDelete() {
        guard let item = pendingDelete else { return }
        pendingDelete = nil
        controller.deleteLocal(recording: item)
        reload()
        setNotice(RBPendingStrings.deletedLocal)
    }

    @MainActor
    private func setNotice(_ text: String) {
        noticeTask?.cancel()
        withAnimation(.easeOut(duration: 0.15)) { notice = text }
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                if notice == text { notice = nil }
            }
        }
    }
}
