//
//  RBRecordingView.swift
//  Conduit
//
//  Phase 0's minimal recording screen (P0-4b): start/stop, elapsed time from
//  `RBRecordingController.shared.phase`, the pending upload count, and an
//  error / re-login hint. Phase 1 extends it to screens 01/09: entry cards
//  (today / all recordings / pending / search / export / settings / onboarding),
//  recent recordings, and the basic in-recording workbench (pause/resume,
//  stop, collapse/expand). Realtime captions stay out of Phase 1 (gap).
//

import Foundation
import SwiftUI

/// Fixed copy for Phase 0's recording screen, kept in one place. Phase 1
/// moves these strings into the String Catalogs with the rest of the app.
enum RBRecordingStrings {
    static let tabTitle = "录音"
    static let hubTabTitle = "收件箱/任务"
    static let workbenchTabTitle = "工作台"
    static let screenTitle = "录音"
    static let close = "关闭"
    static let start = "开始录音"
    static let stop = "停止录音"
    static let idle = "准备就绪"
    static let recording = "录音中"
    static let saving = "保存中…"
    static let pendingLabel = "本机待上传"
    static let refresh = "刷新"
    static let connectedHint = "已连接 Hermes，停止录音后自动上传。"
    static let offlineHint = "未连接 Hermes：录音先保存在本机，连接恢复后自动续传。"
    static let needsLoginHint = "需重新登录 Hermes 才能上传；录音仍保存在本机，登录后自动续传。"
    static let loginEntry = "录音"
    static let loginEntryAccessibility = "打开录音"
    static let connectionTitle = "Hermes 连接"
    static let connectionAddressPrompt = "Hermes 仪表板地址"
    static let connectionTokenPrompt = "部署 session token"
    static let connectionSave = "保存连接"
    static let connectionSaved = "已保存连接，正在检查…"
    static let connectionSaveFailed = "保存失败：请检查地址与 token。"
    static let connectionKeyboardDone = "完成"
    static let connectionSavedSummaryPrefix = "已保存连接："
    static let connectionTokenSavedHint = "token 已保存在本机；地址不变时可留空，直接点保存连接。"
    static let connectionTokenKeptPrompt = "已保存 token（留空保持不变）"
    static let libraryTitle = "最近录音"
    static let librarySearchPrompt = "搜索标题、分类、摘要"
    static let libraryRefresh = "刷新"
    static let detailTitle = "录音详情"
    static let detailRename = "重命名"
    static let detailRenameTitle = "重命名录音"
    static let detailRenameField = "标题"
    static let detailRenameMessage = "输入新的标题"
    static let detailMore = "更多"
    static let detailDelete = "永久删除"
    static let detailDeleteTitle = "删除这条录音？"
    static let detailDeleteMessage = "永久删除会同时删除 Mac 上的 meta、转写、整理稿与音频，无法恢复。"
    static let detailDeleteConfirm = "永久删除"
    static let detailDeleteMenu = "永久删除"
    static let cancel = "取消"
    static let save = "保存"
    static let play = "播放录音"
    static let pause = "暂停"
    static let settingsTitle = "录音豆 · 录音上传"
    static let settingsExplainTitle = "配置说明"
}

/// 屏 01/09 新增文案（固定中文，走 verbatim，不触发 String Catalog 扫描）。
enum RBRootStrings {
    static let entriesTitle = "录音与入口"
    static let entryToday = "今天"
    static let entryTodaySub = "时间线"
    static let entryAll = "全部录音"
    static let entryAllSub = "按天分组 · 可搜"
    static let entryPending = "本机待处理"
    static let entryPendingSub = "队列 · 重试 · 删除"
    static let entrySearch = "搜索"
    static let entrySearchSub = "标题与正文"
    static let entryExport = "导出"
    static let entryExportSub = "生成 zip"
    static let entrySettings = "设置"
    static let entrySettingsSub = "连接与代理"
    static let entryOnboarding = "首次连接"
    static let entryOnboardingSub = "Hermes 连接"
    static let paused = "已暂停"
    static let pausedTitle = "已暂停 · 未在收声"
    static let recordingTitle = "正在录音"
    static let minimalTitle = "录音中 · 最小面板"
    static let workbenchNote = "实时字幕延后到 Phase 3，本期只做基础录音与计时。"
    static let pauseButton = "暂停"
    static let resumeButton = "继续"
    static let stopButton = "停止"
    static let collapseButton = "收起工作台"
    static let expandButton = "展开"
    static let pauseAccessibility = "暂停录音"
    static let resumeAccessibility = "继续录音"
    static let stopAccessibility = "停止录音"
    static let collapseAccessibility = "收起工作台"
    static let expandAccessibility = "展开工作台"
    static let expandHint = "工作台已收起，录音继续；点展开可回到完整面板。"
}

/// How the screen should hint at Hermes' connection: recording itself works
/// offline, and uploads resume once Hermes is reachable again.
enum RBRecordingConnectionHint: Equatable {
    case connected
    case offline
    case needsLogin
}

/// Phase 0's minimal recording screen extended for Phase 1 (screens 01/09).
/// Everything it shows about recording and the pending queue comes from
/// `RBRecordingController`; the only local state is the error a start threw,
/// the in-flight button guard, and the collapsed workbench flag.
struct RBRecordingView: View {
    @ObservedObject private var controller = RBRecordingController.shared
    @ObservedObject private var card = RBRecordingController.shared.card
    private let connectionHint: RBRecordingConnectionHint
    private let showsCloseButton: Bool
    private let onClose: (() -> Void)?

    /// An error thrown by `start()`; nil while the last attempt stood.
    @State private var errorMessage: String? = nil
    /// One start/stop at a time, while the controller finishes its work.
    @State private var isBusy = false
    /// 屏 09：工作台折叠成最小面板（录音继续）。
    @State private var isWorkbenchCollapsed = false
    /// 方案 51：录音根页的来源（手机 / A5 录音卡）。
    @State private var recordSource: RecordSource = .phone

    init(
        connectionHint: RBRecordingConnectionHint = .offline,
        showsCloseButton: Bool = false,
        onClose: (() -> Void)? = nil
    ) {
        self.connectionHint = connectionHint
        self.showsCloseButton = showsCloseButton
        self.onClose = onClose
    }

    private var isRecording: Bool {
        if case .recording = controller.phase { return true }
        return false
    }

    private var isPaused: Bool {
        isRecording && controller.isPaused
    }

    private var isSaving: Bool {
        if case .saving = controller.phase { return true }
        return false
    }

    private var elapsed: TimeInterval {
        if case .recording(let elapsed) = controller.phase { return elapsed }
        return 0
    }

    private var phaseText: String {
        switch controller.phase {
        case .idle: return RBRecordingStrings.idle
        case .recording: return isPaused ? RBRootStrings.paused : RBRecordingStrings.recording
        case .saving: return RBRecordingStrings.saving
        }
    }

    private var pendingCountText: String {
        String(controller.pendingCount)
    }

    /// The error last reported by the controller: one `start()` threw, or
    /// the controller's own `alertMessage` (a refused permission, an
    /// interrupted recording). Nil while everything stood.
    private var shownError: String? {
        errorMessage ?? controller.alertMessage
    }

    /// The hint about uploads, from the controller's connection health once
    /// it has probed, else the caller's view of Hermes' state (before the
    /// first probe answers).
    private var resolvedHint: RBRecordingConnectionHint {
        switch controller.health {
        case .ready:
            return .connected
        case .needsRelogin, .notSignedIn:
            return .needsLogin
        case .proxyUnavailable, .offline:
            return .offline
        case .unknown:
            return connectionHint
        }
    }

    var body: some View {
        ZStack {
            ConduitBackdrop(drifts: false)
            ScrollView {
                VStack(spacing: 20) {
                    sourceSwitcher
                    if recordSource == .card {
                        RBCardRecordPanel()
                    } else if isRecording && isWorkbenchCollapsed {
                        timerBlock
                        minimalRecordingPanel
                    } else {
                        timerBlock
                        recordButton
                        if isRecording {
                            recordingWorkbench
                        }
                    }
                    quickEntriesCard
                    RBRecordingRecentCard()
                    pendingCard
                    connectionCard
                    messageBlock
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 56)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.immediately)
        }
        .navigationTitle(Text(verbatim: RBRecordingStrings.screenTitle))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCloseButton, let onClose {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        onClose()
                    } label: {
                        Text(verbatim: RBRecordingStrings.close)
                    }
                    .accessibilityIdentifier("recording.close")
                }
            }
        }
        .task {
            recordSource = card.selectedSource
            card.setRecordSource(recordSource)
            card.bootstrap()
            await controller.refreshPending()
            await RBRecordingLibraryStore.shared.refresh()
        }
        .onChange(of: recordSource) { _, source in
            card.setRecordSource(source)
        }
        .onChange(of: isRecording) { _, recording in
            if !recording {
                isWorkbenchCollapsed = false
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.01")
    }

    private var sourceSwitcher: some View {
        RBSegmentedChoice(
            items: [(.phone, RBCardStrings.sourcePhone), (.card, RBCardStrings.sourceCard)],
            selection: $recordSource,
            identifier: "sourceSwitcher"
        )
        .accessibilityIdentifier("sourceSwitcher")
    }

    // MARK: - 计时 / 状态

    private var timerBlock: some View {
        VStack(spacing: 6) {
            Text(verbatim: formatted(elapsed))
                .scaledFont(ScaledFont.system(.largeTitle, design: .rounded, weight: .semibold).monospacedDigit())
                .foregroundStyle(isRecording ? (isPaused ? Color.orange : Color.conduitAccent) : Color.primary)
                .contentTransition(.numericText())
                .animation(.default, value: elapsed)
            Text(verbatim: phaseText)
                .scaledFont(.headline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("recording.timer")
    }

    private var recordButton: some View {
        Button(action: toggleRecording) {
            ZStack {
                Circle()
                    .fill(isRecording ? Color.red : Color.conduitAccent)
                    .frame(width: 128, height: 128)
                    .shadow(color: (isRecording ? Color.red : Color.conduitAccent).opacity(0.3), radius: 18, y: 8)
                Image(systemName: isRecording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 152, height: 152)
            .contentShape(Circle())
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(isBusy || isSaving)
        .opacity(isSaving ? 0.5 : 1)
        .accessibilityLabel(Text(verbatim: isRecording ? RBRecordingStrings.stop : RBRecordingStrings.start))
        .accessibilityIdentifier("recording.toggle")
    }

    // MARK: - 屏 09：基础录音态工作台

    private var recordingWorkbench: some View {
        RBCardBox {
            HStack(spacing: 8) {
                Circle()
                    .fill(isPaused ? Color.orange : Color.red)
                    .frame(width: 10, height: 10)
                    .accessibilityHidden(true)
                Text(verbatim: isPaused ? RBRootStrings.pausedTitle : RBRootStrings.recordingTitle)
                    .scaledFont(.subheadline.weight(.semibold))
                Spacer(minLength: 6)
                Text(verbatim: formatted(elapsed))
                    .scaledFont(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(verbatim: RBRootStrings.workbenchNote)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("recording.workbenchNote")
            HStack(spacing: 8) {
                workbenchButton(
                    title: isPaused ? RBRootStrings.resumeButton : RBRootStrings.pauseButton,
                    symbol: isPaused ? "play.fill" : "pause.fill",
                    identifier: "recording.pause",
                    accessibilityLabel: isPaused ? RBRootStrings.resumeAccessibility : RBRootStrings.pauseAccessibility
                ) {
                    controller.togglePause()
                }
                workbenchButton(
                    title: RBRootStrings.stopButton,
                    symbol: "stop.fill",
                    identifier: "recording.stop",
                    accessibilityLabel: RBRootStrings.stopAccessibility
                ) {
                    toggleRecording()
                }
                workbenchButton(
                    title: RBRootStrings.collapseButton,
                    symbol: "chevron.down",
                    identifier: "recording.collapse",
                    accessibilityLabel: RBRootStrings.collapseAccessibility
                ) {
                    withAnimation(.easeOut(duration: 0.18)) {
                        isWorkbenchCollapsed = true
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recording.workbench")
    }

    private var minimalRecordingPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Circle()
                    .fill(isPaused ? Color.orange : Color.red)
                    .frame(width: 10, height: 10)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: isPaused ? RBRootStrings.pausedTitle : RBRootStrings.minimalTitle)
                        .scaledFont(.footnote.weight(.semibold))
                    Text(verbatim: formatted(elapsed))
                        .scaledFont(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button {
                    controller.togglePause()
                } label: {
                    Image(systemName: isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(PressableButtonStyle())
                .conduitGlassControl(cornerRadius: 20)
                .accessibilityLabel(Text(verbatim: isPaused ? RBRootStrings.resumeAccessibility : RBRootStrings.pauseAccessibility))
                .accessibilityIdentifier("recording.pause")

                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        isWorkbenchCollapsed = false
                    }
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(PressableButtonStyle())
                .conduitGlassControl(cornerRadius: 20)
                .accessibilityLabel(Text(verbatim: RBRootStrings.expandAccessibility))
                .accessibilityIdentifier("recording.expand")

                Button {
                    toggleRecording()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.red)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(PressableButtonStyle())
                .conduitGlassControl(cornerRadius: 20, tint: Color.red.opacity(0.10))
                .accessibilityLabel(Text(verbatim: RBRootStrings.stopAccessibility))
                .accessibilityIdentifier("recording.stop")
            }
            Text(verbatim: RBRootStrings.expandHint)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 20, interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recording.minimalPanel")
    }

    private func workbenchButton(
        title: String,
        symbol: String,
        identifier: String,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(verbatim: title)
                    .scaledFont(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 38)
        }
        .buttonStyle(PressableButtonStyle())
        .conduitGlassControl(cornerRadius: 16)
        .accessibilityLabel(Text(verbatim: accessibilityLabel))
        .accessibilityIdentifier(identifier)
    }

    // MARK: - 入口卡片

    private var quickEntriesCard: some View {
        RBCardBox {
            RBSectionHeader(title: RBRootStrings.entriesTitle, identifier: "rb.entry.title")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                entryLink(
                    title: RBRootStrings.entryToday,
                    subtitle: RBRootStrings.entryTodaySub,
                    symbol: "sun.max",
                    destination: { RBTodayView() },
                    identifier: "rb.entry.today"
                )
                entryLink(
                    title: RBRootStrings.entryAll,
                    subtitle: RBRootStrings.entryAllSub,
                    symbol: "list.bullet.rectangle",
                    destination: { RBRecordingLibraryListView() },
                    identifier: "rb.entry.recordings"
                )
                entryLink(
                    title: RBRootStrings.entryPending,
                    subtitle: RBRootStrings.entryPendingSub,
                    symbol: "tray.and.arrow.up",
                    destination: { RBRecordingPendingView() },
                    identifier: "rb.entry.pending"
                )
                entryLink(
                    title: RBRootStrings.entrySearch,
                    subtitle: RBRootStrings.entrySearchSub,
                    symbol: "magnifyingglass",
                    destination: { RBSearchView() },
                    identifier: "rb.entry.search"
                )
                entryLink(
                    title: RBRootStrings.entryExport,
                    subtitle: RBRootStrings.entryExportSub,
                    symbol: "square.and.arrow.up",
                    destination: { RBExportView() },
                    identifier: "rb.entry.export"
                )
                entryLink(
                    title: RBRootStrings.entrySettings,
                    subtitle: RBRootStrings.entrySettingsSub,
                    symbol: "gearshape",
                    destination: { RBRecordingSettingsView() },
                    identifier: "rb.entry.settings"
                )
                entryLink(
                    title: RBRootStrings.entryOnboarding,
                    subtitle: RBRootStrings.entryOnboardingSub,
                    symbol: "link",
                    destination: { RBRecordingOnboardingView() },
                    identifier: "rb.entry.connect"
                )
            }
        }
    }

    private func entryLink<Destination: View>(
        title: String,
        subtitle: String,
        symbol: String,
        @ViewBuilder destination: @escaping () -> Destination,
        identifier: String
    ) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.conduitAccent)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title)
                        .scaledFont(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(verbatim: subtitle)
                        .scaledFont(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 48)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier(identifier)
    }

    // MARK: - 待上传 / 连接

    private var pendingCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.up")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.conduitAccent)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: RBRecordingStrings.pendingLabel)
                    .scaledFont(.subheadline.weight(.semibold))
                Text(verbatim: pendingCountText)
                    .scaledFont(.title3.weight(.semibold).monospacedDigit())
                    .accessibilityIdentifier("recording.pendingCount")
            }
            Spacer(minLength: 8)
            Button {
                Task { @MainActor in await controller.refreshPending() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(PressableButtonStyle())
            .conduitGlassControl(cornerRadius: 20)
            .accessibilityLabel(Text(verbatim: RBRecordingStrings.refresh))
            .accessibilityIdentifier("recording.refreshPending")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 20, interactive: false)
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: RBRecordingStrings.connectionTitle)
                .scaledFont(.subheadline.weight(.semibold))
            RBRecordingConnectionForm()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 20, interactive: false)
    }

    private var messageBlock: some View {
        VStack(spacing: 10) {
            if let shownError {
                messageRow(
                    symbol: "exclamationmark.triangle.fill",
                    tint: .orange,
                    text: shownError,
                    identifier: "recording.error"
                )
            }
            switch resolvedHint {
            case .connected:
                messageRow(
                    symbol: "checkmark.icloud",
                    tint: .green,
                    text: RBRecordingStrings.connectedHint,
                    identifier: "recording.connection.connected"
                )
            case .offline:
                messageRow(
                    symbol: "wifi.slash",
                    tint: Color.secondary,
                    text: RBRecordingStrings.offlineHint,
                    identifier: "recording.connection.offline"
                )
            case .needsLogin:
                messageRow(
                    symbol: "person.crop.circle.badge.exclamationmark",
                    tint: .orange,
                    text: RBRecordingStrings.needsLoginHint,
                    identifier: "recording.connection.needsLogin"
                )
            }
        }
    }

    private func messageRow(symbol: String, tint: Color, text: String, identifier: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    private func toggleRecording() {
        guard !isBusy, !isSaving else { return }
        let wasRecording = isRecording
        errorMessage = nil
        isBusy = true
        Task { @MainActor in
            do {
                if wasRecording {
                    await controller.stop()
                } else {
                    try await controller.start()
                }
                await controller.refreshPending()
                if wasRecording {
                    // 上传完成后刷新服务端录音列表；上传约 1–3 秒，稍后再拉一次。
                    await RBRecordingLibraryStore.shared.refresh()
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(2))
                        await RBRecordingLibraryStore.shared.refresh()
                    }
                }
            } catch {
                if let alert = controller.alertMessage, !alert.isEmpty {
                    errorMessage = alert
                } else {
                    errorMessage = error.localizedDescription
                }
            }
            isBusy = false
        }
    }

    private func formatted(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }
}
