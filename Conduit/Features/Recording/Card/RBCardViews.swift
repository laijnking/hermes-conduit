//
//  RBCardViews.swift
//  Conduit
//
//  方案 51：A5 录音卡的界面（屏 10 + 录音根页的来源分段）。
//  实时字幕不接入（用户 2026-12-18 明确）；只做连接、卡录音、取回、入库、上传。
//

import SwiftUI

enum RBCardStrings {
    static let sourcePhone = "手机"
    static let sourceCard = "录音卡"
    static let connect = "连接录音卡"
    static let scanning = "正在查找附近的录音卡…"
    static let noCard = "没有发现录音卡。请确认卡片已开机、在附近。"
    static let scan = "扫描附近卡片"
    static let disconnect = "断开录音卡"
    static let disconnectTitle = "断开录音卡？"
    static let disconnectMessage = "断开会结束卡上的录音；已取回的文件不受影响。"
    static let connected = "已连接"
    static let notConnected = "未连接"
    static let connecting = "连接中"
    static let failed = "连接失败"
    static let battery = "电量"
    static let free = "剩余容量"
    static let firmware = "固件"
    static let serial = "序列号"
    static let refreshList = "刷新列表"
    static let fetchAll = "全部取回"
    static let fetching = "取回中"
    static let startRecord = "开始录音"
    static let pauseRecord = "暂停"
    static let resumeRecord = "继续"
    static let stopRecord = "停止录音"
    static let noFiles = "卡片上还没有录音。"
    static let deleteFile = "删除卡片上的文件"
    static let deleteFileTitle = "删除卡片上的这份录音？"
    static let deleteFileMessage = "只删除卡片上的文件；已取回并入库的录音不受影响。"
    static let retry = "重试"
    static let manage = "管理录音卡"
    static let fetchPolicy = "自动取回"
    static let chargeOnly = "仅充电时取回"
    static let mockNotice = "模拟设备：只用于界面验收，不会产生真实录音。"
    static let recentOnCard = "卡上最近的录音"
    static let recordingOnCard = "录音卡录音中"
    static let pausedOnCard = "录音卡已暂停"
    static let phoneRecording = "手机正在录音，先停手机录音再录卡。"
    static let cardRecording = "录音卡正在录音，先停卡录音再录手机。"
    static let cancel = "取消"
    static let done = "完成"
    static let delete = "删除"
    static let openSettings = "去设置打开蓝牙"
    static let ready = "待机（未在录音）"
    static let fetchOne = "取回"
    static let fetchOff = "自动取回已关闭，可手动取回"
}

/// 卡状态条（连接状态、序列号、电量/容量）。
struct RBCardStatusBar: View {
    let status: CardDeviceStatus?
    let linkState: CardLinkState
    let lastSyncAt: Date?
    var isMock: Bool = false
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: linkState.isConnected ? "sdcard.fill" : "sdcard")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(linkState.isConnected ? Color.conduitAccent : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(verbatim: title)
                            .scaledFont(.subheadline.weight(.semibold))
                        if isMock {
                            Text(verbatim: "模拟")
                                .scaledFont(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                    Text(verbatim: subtitle)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier("cardStatusBar")
    }

    private var title: String {
        if let status { return status.name.isEmpty ? RBCardStrings.sourceCard : status.name }
        return linkState.isConnected ? RBCardStrings.connected : RBCardStrings.notConnected
    }

    private var subtitle: String {
        if let status {
            let serial = status.serialSuffix.isEmpty ? "—" : "SN ····\(status.serialSuffix)"
            let sync = CardFormat.relativeSync(lastSyncAt)
            return "\(serial) · 电量 \(status.battery)% · \(sync)"
        }
        switch linkState {
        case .scanning: return RBCardStrings.scanning
        case .connecting: return RBCardStrings.connecting
        case .failed(let message): return message
        default: return "点击连接录音卡"
        }
    }
}

/// 录音根页的录音卡面板（与手机面板互斥）。
struct RBCardRecordPanel: View {
    @ObservedObject private var card = RBRecordingController.shared.card
    @ObservedObject private var controller = RBRecordingController.shared
    @State private var showSheet = false
    @State private var pendingDelete: CardFile?

    var body: some View {
        VStack(spacing: 12) {
            RBCardStatusBar(
                status: card.status,
                linkState: card.linkState,
                lastSyncAt: card.lastSyncAt,
                isMock: card.isMock,
                open: { showSheet = true }
            )

            if !card.linkState.isConnected {
                RBPrimaryButton(
                    title: RBCardStrings.connect,
                    systemImage: "antenna.radiowaves.left.and.right",
                    identifier: "cardConnectButton"
                ) {
                    showSheet = true
                }
            } else {
                timerBlock
                controls
                if card.cardMayStillBeRecording {
                    Text(verbatim: RBCardText.c43)
                        .scaledFont(.caption)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("cardPendingStopText")
                }
                if let error = card.errorMessage {
                    Text(verbatim: error)
                        .scaledFont(.caption)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("cardErrorText")
                }
                fetchStatus
                recentFiles
                RBQuietButton(
                    title: RBCardStrings.manage,
                    systemImage: "sdcard",
                    identifier: "cardManageButton"
                ) { showSheet = true }
            }
        }
        .padding(14)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .sheet(isPresented: $showSheet) {
            RBCardSheetView()
        }
        .confirmationDialog(
            RBCardStrings.deleteFileTitle,
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button(RBCardStrings.delete, role: .destructive) {
                if let pendingDelete { Task { await card.delete(pendingDelete.id) } }
                pendingDelete = nil
            }
            Button(RBCardStrings.cancel, role: .cancel) {}
        } message: {
            Text(verbatim: RBCardStrings.deleteFileMessage)
        }
        .onAppear { card.setCardPanelVisible(true) }
        .onDisappear { card.setCardPanelVisible(false) }
    }

    private var timerBlock: some View {
        VStack(spacing: 2) {
            Text(verbatim: timerText)
                .scaledFont(ScaledFont.system(.largeTitle, design: .monospaced, weight: .light))
                .monospacedDigit()
                .foregroundStyle(card.captureState.isActive ? Color.conduitAccent : Color.primary)
                .accessibilityIdentifier("cardTimerText")
            Text(verbatim: stateText)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("cardStateText")
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if card.cardMayStillBeRecording && card.captureState == .idle {
                // 重开后不得把卡当空闲再发 start：只允许先停止上一次仍在进行的卡录音。
                RBPrimaryButton(title: RBCardStrings.stopRecord, identifier: "cardStopButton") {
                    Task { await card.stopPendingCapture() }
                }
            } else if card.captureState == .idle {
                RBPrimaryButton(title: RBCardStrings.startRecord, identifier: "cardRecordButton") {
                    Task { await card.startCapture() }
                }
            } else if card.captureState == .recording {
                RBQuietButton(title: RBCardStrings.pauseRecord, identifier: "cardPauseButton") {
                    Task { await card.pauseCapture() }
                }
                RBPrimaryButton(title: RBCardStrings.stopRecord, identifier: "cardStopButton", action: {
                    Task { await card.stopCapture() }
                })
            } else {
                RBQuietButton(title: RBCardStrings.resumeRecord, identifier: "cardResumeButton") {
                    Task { await card.resumeCapture() }
                }
                RBPrimaryButton(title: RBCardStrings.stopRecord, identifier: "cardStopButton", action: {
                    Task { await card.stopCapture() }
                })
            }
        }
    }

    @ViewBuilder
    private var fetchStatus: some View {
        if card.fetch.phase != .idle, let text = fetchStatusText {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(verbatim: text)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                let count = card.files.filter { $0.state.isOnCard && $0.localState == .none }.count
                if count > 0, !card.captureState.isActive {
                    Button(RBCardStrings.fetchAll) {
                        Task { await card.fetchAll() }
                    }
                    .scaledFont(.caption.weight(.semibold))
                    .accessibilityIdentifier("cardFetchButton")
                }
            }
            .accessibilityIdentifier("cardFetchStatus")
        }
    }

    private var fetchStatusText: String? {
        switch card.fetch.phase {
        case .idle: return nil
        case .waiting(let reason): return reason
        case .fetching(let name, let completed, let total):
            return "\(RBCardStrings.fetching) \(name) \(Int(total > 0 ? Double(completed) / Double(total) * 100 : 0))%"
        case .paused(let reason): return reason
        case .finished(let message): return message
        }
    }

    private var recentFiles: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: RBCardStrings.recentOnCard)
                .scaledFont(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if card.files.isEmpty {
                Text(verbatim: RBCardStrings.noFiles)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(card.files.prefix(3)) { file in
                    HStack(spacing: 8) {
                        if let detailId = controller.detailRecordingId(forCardFile: file) {
                            NavigationLink {
                                RBRecordingDetailView(recording: RBLibraryRecording(id: detailId))
                            } label: {
                                HStack(spacing: 4) {
                                    recentFileInfo(file)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.tertiary)
                                        .accessibilityHidden(true)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("cardFileOpen.\(file.id)")
                        } else {
                            recentFileInfo(file)
                        }
                        Spacer(minLength: 0)
                        if file.state == .downloading {
                            Text(verbatim: "\(Int(file.progress * 100))%")
                                .scaledFont(.caption2)
                                .foregroundStyle(.secondary)
                        } else if file.isSelectable {
                            Button(RBCardStrings.fetchOne) {
                                Task { await card.fetch(file.id) }
                            }
                            .scaledFont(.caption2.weight(.semibold))
                            .accessibilityIdentifier("cardFileIngestButton.\(file.id)")
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func recentFileInfo(_ file: CardFile) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: file.name)
                .scaledFont(.caption.weight(.semibold))
                .lineLimit(1)
            Text(verbatim: "\(file.durationText) · \(file.displayTitle)")
                .scaledFont(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var timerText: String {
        let base = card.captureState.isActive ? card.elapsed : 0
        return CardFormat.duration(base)
    }

    private var stateText: String {
        switch card.captureState {
        case .recording: return RBCardStrings.recordingOnCard
        case .paused: return RBCardStrings.pausedOnCard
        case .idle: return RBCardStrings.ready
        }
    }
}

/// 录音卡唯一管理面板（连接页 + 管理页）。
struct RBCardSheetView: View {
    @ObservedObject private var card = RBRecordingController.shared.card
    @ObservedObject private var controller = RBRecordingController.shared
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: CardFile?
    @State private var showDisconnect = false
    @State private var openedRecordingId: String? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if card.isMock {
                        Text(verbatim: RBCardStrings.mockNotice)
                            .scaledFont(.caption)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("cardMockNotice")
                    }
                    if card.linkState.isConnected {
                        connectedContent
                    } else {
                        connectContent
                    }
                }
                .padding(16)
            }
            .background(RBScreenBackdrop())
            .navigationTitle(Text(verbatim: RBCardStrings.sourceCard))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(RBCardStrings.done) { dismiss() }
                        .accessibilityIdentifier("cardSheetDone")
                }
            }
            .task { if !card.hasBootstrapped { card.bootstrap() } }
            .navigationDestination(item: $openedRecordingId) { id in
                RBRecordingDetailView(recording: RBLibraryRecording(id: id))
            }
        }
        .confirmationDialog(
            RBCardStrings.deleteFileTitle,
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button(RBCardStrings.delete, role: .destructive) {
                if let pendingDelete { Task { await card.delete(pendingDelete.id) } }
                pendingDelete = nil
            }
            Button(RBCardStrings.cancel, role: .cancel) {}
        } message: {
            Text(verbatim: RBCardStrings.deleteFileMessage)
        }
        .confirmationDialog(RBCardStrings.disconnectTitle, isPresented: $showDisconnect, titleVisibility: .visible) {
            Button(RBCardStrings.disconnect, role: .destructive) { card.disconnect() }
            Button(RBCardStrings.cancel, role: .cancel) {}
        } message: {
            Text(verbatim: RBCardStrings.disconnectMessage)
        }
    }

    private var connectContent: some View {
        VStack(spacing: 12) {
            if card.isScanning || card.linkState == .scanning {
                ProgressView().tint(Color.conduitAccent)
                Text(verbatim: RBCardStrings.scanning)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            } else if card.scanResults.isEmpty {
                Text(verbatim: card.errorMessage ?? RBCardStrings.noCard)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("cardScanEmpty")
            } else {
                ForEach(card.scanResults) { descriptor in
                    Button {
                        Task { await card.connect(descriptor) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "sdcard")
                                .foregroundStyle(Color.conduitAccent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: descriptor.name)
                                    .scaledFont(.subheadline.weight(.semibold))
                                Text(verbatim: "SN ····\(descriptor.serialSuffix)")
                                    .scaledFont(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityIdentifier("cardDeviceRow.\(descriptor.id)")
                }
            }
            RBPrimaryButton(
                title: RBCardStrings.scan,
                systemImage: "antenna.radiowaves.left.and.right",
                isDisabled: card.isScanning || card.linkState.isBusy,
                identifier: "cardScanButton"
            ) { Task { await card.scan() } }
            if card.linkState == .failed("") {
                EmptyView()
            }
        }
    }

    private var connectedContent: some View {
        VStack(spacing: 12) {
            if let status = card.status {
                RBCardBox {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: status.name)
                            .scaledFont(.headline)
                        RBInfoRow(label: RBCardStrings.serial, value: status.serial)
                        RBInfoRow(label: RBCardStrings.firmware, value: status.firmware)
                        RBInfoRow(label: RBCardStrings.battery, value: "\(status.battery)%")
                        RBInfoRow(label: RBCardStrings.free, value: CardFormat.bytes(status.freeBytes))
                    }
                }
            }
            HStack(spacing: 8) {
                RBQuietButton(title: RBCardStrings.refreshList, identifier: "cardRefreshListButton") {
                    Task { await card.refreshCardFiles(silent: false) }
                }
                RBQuietButton(title: RBCardStrings.fetchAll, identifier: "cardFetchButton") {
                    Task { await card.fetchAll() }
                }
                RBQuietButton(title: RBCardStrings.disconnect, tint: .red, identifier: "cardDisconnectButton") {
                    showDisconnect = true
                }
            }
            Toggle(RBCardStrings.fetchPolicy, isOn: Binding(
                get: { card.fetch.policy.enabled },
                set: { card.setFetchPolicy(enabled: $0, chargeOnly: card.fetch.policy.chargeOnly) }
            ))
            .accessibilityIdentifier("cardFetchPolicyToggle")
            Toggle(RBCardStrings.chargeOnly, isOn: Binding(
                get: { card.fetch.policy.chargeOnly },
                set: { card.setFetchPolicy(enabled: card.fetch.policy.enabled, chargeOnly: $0) }
            ))
            .accessibilityIdentifier("cardChargeOnlyToggle")

            fileList
        }
    }

    private func detailAction(for file: CardFile) -> (() -> Void)? {
        guard let id = controller.detailRecordingId(forCardFile: file) else { return nil }
        return { openedRecordingId = id }
    }

    private var fileList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: RBCardStrings.recentOnCard)
                .scaledFont(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if card.files.isEmpty {
                Text(verbatim: RBCardStrings.noFiles)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(card.files) { file in
                    FCFileRow(file: file, card: card, onOpen: detailAction(for: file)) {
                        pendingDelete = file
                    }
                }
            }
        }
    }
}

private struct FCFileRow: View {
    let file: CardFile
    @ObservedObject var card: CardStore
    let onOpen: (() -> Void)?
    let askDelete: () -> Void

    @ViewBuilder
    private var topRow: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: file.name)
                    .scaledFont(.footnote.weight(.semibold))
                    .lineLimit(1)
                Text(verbatim: "\(file.durationText) · \(file.byteText) · \(file.displayTitle)")
                    .scaledFont(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("cardFileState.\(file.id)")
            }
            Spacer(minLength: 0)
            if file.state == .downloading {
                Text(verbatim: "\(Int(file.progress * 100))%")
                    .scaledFont(.caption2)
                    .foregroundStyle(.secondary)
            } else if file.state == .downloaded || file.localState != .none {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            if onOpen != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let onOpen {
                Button(action: onOpen) { topRow }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("cardFileOpen.\(file.id)")
            } else {
                topRow
            }
            HStack(spacing: 8) {
                if file.isSelectable {
                    Button(RBCardStrings.fetchOne) {
                        Task { await card.fetch(file.id) }
                    }
                    .scaledFont(.caption2.weight(.semibold))
                    .accessibilityIdentifier("cardFileIngestButton.\(file.id)")
                }
                if let reason = file.state.failureMessage {
                    Text(verbatim: reason)
                        .scaledFont(.caption2)
                        .foregroundStyle(.orange)
                    Button(RBCardStrings.retry) {
                        Task { await card.fetch(file.id) }
                    }
                    .scaledFont(.caption2.weight(.semibold))
                    .accessibilityIdentifier("cardFileRetry.\(file.id)")
                }
                Spacer(minLength: 0)
                Button(role: .destructive) {
                    askDelete()
                } label: {
                    Label(RBCardStrings.delete, systemImage: "trash")
                        .labelStyle(.titleAndIcon)
                }
                .scaledFont(.caption2)
                .tint(.red)
                .accessibilityIdentifier("cardFileMenu.\(file.id)")
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cardFileRow.\(file.id)")
    }
}
