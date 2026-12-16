//
//  RBRecordingView.swift
//  Conduit
//
//  Phase 0's minimal recording screen (P0-4b): start/stop, elapsed time from
//  `RBRecordingController.shared.phase`, the pending upload count, and an
//  error / re-login hint. Recording, queueing and uploading belong to P0-4a;
//  this screen only calls the controller's frozen interface.
//

import Foundation
import SwiftUI

/// Fixed copy for Phase 0's recording screen, kept in one place. Phase 1
/// moves these strings into the String Catalogs with the rest of the app.
enum RBRecordingStrings {
    static let tabTitle = "录音"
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
}

/// How the screen should hint at Hermes' connection: recording itself works
/// offline, and uploads resume once Hermes is reachable again.
enum RBRecordingConnectionHint: Equatable {
    case connected
    case offline
    case needsLogin
}

/// Phase 0's minimal recording screen. Everything it shows about recording
/// and the pending queue comes from `RBRecordingController`; the only local
/// state is the error a start threw and the in-flight button guard.
struct RBRecordingView: View {
    @ObservedObject private var controller = RBRecordingController.shared
    private let connectionHint: RBRecordingConnectionHint
    private let showsCloseButton: Bool
    private let onClose: (() -> Void)?

    /// An error thrown by `start()`; nil while the last attempt stood.
    @State private var errorMessage: String?
    /// One start/stop at a time, while the controller finishes its work.
    @State private var isBusy = false
    /// Phase 0 connection form: dashboard URL + deployment session token.
    @State private var connectionAddress = RBRecordingCredentialStore.savedConnectionURLString()
    @State private var connectionToken = ""
    @State private var connectionSaved = false
    @State private var connectionSaveFailed = false
    @FocusState private var connectionFocus: ConnectionField?

    private enum ConnectionField: Hashable {
        case address
        case token
    }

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
        case .recording: return RBRecordingStrings.recording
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
                VStack(spacing: 24) {
                    timerBlock
                    recordButton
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
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(RBRecordingStrings.connectionKeyboardDone) {
                    connectionFocus = nil
                }
                .accessibilityIdentifier("recording.keyboard.done")
            }
        }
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
        .task { await controller.refreshPending() }
    }

    private var timerBlock: some View {
        VStack(spacing: 6) {
            Text(verbatim: formatted(elapsed))
                .scaledFont(ScaledFont.system(.largeTitle, design: .rounded, weight: .semibold).monospacedDigit())
                .foregroundStyle(isRecording ? Color.conduitAccent : Color.primary)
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
            TextField(RBRecordingStrings.connectionAddressPrompt, text: $connectionAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .scaledFont(.footnote)
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .focused($connectionFocus, equals: .address)
                .accessibilityIdentifier("recording.connection.url")
            SecureField(RBRecordingStrings.connectionTokenPrompt, text: $connectionToken)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .scaledFont(.footnote)
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .focused($connectionFocus, equals: .token)
                .accessibilityIdentifier("recording.connection.token")
            Button {
                Task { @MainActor in
                    let ok = await controller.saveHermesConnection(baseURL: connectionAddress, sessionToken: connectionToken)
                    connectionSaved = ok
                    connectionSaveFailed = !ok
                    if ok { connectionToken = "" }
                }
            } label: {
                Text(verbatim: RBRecordingStrings.connectionSave)
                    .scaledFont(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(PressableButtonStyle())
            .conduitGlassControl(cornerRadius: 16)
            .accessibilityIdentifier("recording.connection.save")
            if connectionSaved {
                Text(verbatim: RBRecordingStrings.connectionSaved)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("recording.connection.saved")
            }
            if connectionSaveFailed {
                Text(verbatim: RBRecordingStrings.connectionSaveFailed)
                    .scaledFont(.footnote)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("recording.connection.saveFailed")
            }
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
            } catch {
                errorMessage = error.localizedDescription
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
