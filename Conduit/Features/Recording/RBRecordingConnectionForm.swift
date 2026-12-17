//
//  RBRecordingConnectionForm.swift
//  Conduit
//
//  Hermes 连接配置（录音模块唯一连接输入，屏 07 / 屏 11 共用）：
//  - Hermes 仪表板地址存 UserDefaults（rb.recording.baseURL.v1），预填 savedConnectionURLString；
//  - 部署 session-token 存 Keychain（AfterFirstUnlock），明文永不显示、不写日志；
//  - 保存走 RBRecordingController.saveHermesConnection（内部 RBRecordingCredentialStore.saveConnection），
//    保存后由控制器触发 refreshPending 并刷新健康态；
//  - token 留空时沿用旧 token 的逻辑不变（换 host 必须重填），并给出具体错误提示；
//  - 保留现有无障碍标识：url / token / save / saved / saveFailed(savedFailed) / savedSummary / hasSaved / keyboard.done。
//

import SwiftUI

/// 连接表单的固定文案（verbatim / String 常量，不触发 String Catalog 扫描）。
enum RBConnectionFormStrings {
    static let addressLabel = "Hermes 仪表板地址"
    static let tokenLabel = "部署 session-token"
    static let scopeNote = "只填 Hermes 仪表板地址与部署 session-token；不是接收端地址，不需要访问令牌或写令牌。"
    static let addressHint = "例如 https://hermes.51jhow.com（只填 Hermes 仪表板地址）。"
    static let tokenHint = "部署 session-token 只保存在本机 Keychain（AfterFirstUnlock），不会显示明文；不是 Conduit 登录密码。"
    static let saving = "正在保存并检查连接…"
    static let saved = "已保存连接，并已刷新待传队列、检查代理状态。"
    static let addressMissing = "请填写 Hermes 仪表板地址。"
    static let addressInvalid = "Hermes 仪表板地址无效：请填 https:// 开头或只填主机名。"
    static let tokenMissing = "还没有保存部署 session-token，请粘贴后保存。"
    static let tokenMissingForNewHost = "新地址与已保存连接的主机不同：请填写对应的部署 session-token，留空不会沿用旧 token。"
    static let fallbackFailed = "保存失败：请检查地址与 token。"
    static let savedPrefix = "已保存连接："
    static let savedTokenOnly = "已保存 token"
}

struct RBRecordingConnectionForm: View {
    @ObservedObject private var controller = RBRecordingController.shared
    @State private var address = RBRecordingCredentialStore.savedConnectionURLString()
    @State private var token = ""
    @State private var phase: Phase = .idle
    @State private var hasStoredToken = RBRecordingCredentialStore.hasStoredSessionToken()
    @FocusState private var focus: Field?

    private let onSaved: (() -> Void)?

    private enum Field: Hashable {
        case address
        case token
    }

    private enum Phase: Equatable {
        case idle
        case saving
        case saved
        case failed(String)
    }

    init(onSaved: (() -> Void)? = nil) {
        self.onSaved = onSaved
    }

    /// 已保存时摘要只显示实际 host（不含明文 token）。
    private var savedSummary: String? {
        guard hasStoredToken else { return nil }
        let raw = RBRecordingCredentialStore.savedConnectionURLString()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return RBConnectionFormStrings.savedTokenOnly }
        let host = RBRecordingConnectionSnapshot.hostText(from: raw)
        return RBConnectionFormStrings.savedPrefix + (host.isEmpty ? raw : host)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let savedSummary {
                Label(savedSummary, systemImage: "checkmark.shield")
                    .scaledFont(.footnote.weight(.medium))
                    .foregroundStyle(Color.conduitAccent)
                    .accessibilityIdentifier("recording.connection.savedSummary")
            }
            Text(verbatim: RBConnectionFormStrings.scopeNote)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            fieldLabel(RBConnectionFormStrings.addressLabel)
            TextField(RBRecordingStrings.connectionAddressPrompt, text: $address)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .scaledFont(.footnote)
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .focused($focus, equals: .address)
                .accessibilityIdentifier("recording.connection.url")
            Text(verbatim: RBConnectionFormStrings.addressHint)
                .scaledFont(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            fieldLabel(RBConnectionFormStrings.tokenLabel)
            SecureField(
                hasStoredToken ? RBRecordingStrings.connectionTokenKeptPrompt : RBRecordingStrings.connectionTokenPrompt,
                text: $token
            )
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .scaledFont(.footnote)
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .focused($focus, equals: .token)
                .accessibilityIdentifier("recording.connection.token")
            if hasStoredToken {
                Text(verbatim: RBRecordingStrings.connectionTokenSavedHint)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("recording.connection.hasSaved")
            }
            Text(verbatim: RBConnectionFormStrings.tokenHint)
                .scaledFont(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                save()
            } label: {
                Text(verbatim: RBRecordingStrings.connectionSave)
                    .scaledFont(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(PressableButtonStyle())
            .conduitGlassControl(cornerRadius: 16)
            .disabled(phase == .saving)
            .accessibilityIdentifier("recording.connection.save")
            statusBlock
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(RBRecordingStrings.connectionKeyboardDone) {
                    focus = nil
                }
                .accessibilityIdentifier("recording.keyboard.done")
            }
        }
        .onAppear {
            if address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                address = RBRecordingCredentialStore.savedConnectionURLString()
            }
            hasStoredToken = RBRecordingCredentialStore.hasStoredSessionToken()
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(verbatim: text)
            .scaledFont(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var statusBlock: some View {
        switch phase {
        case .idle:
            EmptyView()
        case .saving:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(verbatim: RBConnectionFormStrings.saving)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("recording.connection.saving")
        case .saved:
            Text(verbatim: RBConnectionFormStrings.saved)
                .scaledFont(.footnote)
                .foregroundStyle(.green)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("recording.connection.saved")
        case let .failed(message):
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: message)
                    .scaledFont(.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("recording.connection.saveFailed")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("recording.connection.savedFailed")
        }
    }

    private func save() {
        guard phase != .saving else { return }
        focus = nil
        let addressValue = address
        let tokenValue = token
        phase = .saving
        Task { @MainActor in
            let ok = await controller.saveHermesConnection(baseURL: addressValue, sessionToken: tokenValue)
            if ok {
                token = ""
                hasStoredToken = RBRecordingCredentialStore.hasStoredSessionToken()
                let saved = RBRecordingCredentialStore.savedConnectionURLString()
                if !saved.isEmpty { address = saved }
                phase = .saved
                onSaved?()
            } else {
                hasStoredToken = RBRecordingCredentialStore.hasStoredSessionToken()
                phase = .failed(failureReason(address: addressValue, token: tokenValue))
            }
        }
    }

    /// 保存失败时给出可操作的原因（不涉及明文 token，也不打印日志）。
    private func failureReason(address rawAddress: String, token rawToken: String) -> String {
        let trimmedAddress = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAddress.isEmpty else { return RBConnectionFormStrings.addressMissing }
        guard let normalized = RBRecordingConnectionSnapshot.normalizedURL(from: trimmedAddress) else {
            return RBConnectionFormStrings.addressInvalid
        }
        let trimmedToken = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedToken.isEmpty {
            guard RBRecordingCredentialStore.hasStoredSessionToken() else {
                return RBConnectionFormStrings.tokenMissing
            }
            let currentURL = RBRecordingConnectionSnapshot.normalizedURL(
                from: RBRecordingCredentialStore.savedConnectionURLString()
            )
            let sameHost = currentURL?.host?.lowercased() == normalized.host?.lowercased()
            let samePort = currentURL?.port == normalized.port
            if !(sameHost && samePort) {
                return RBConnectionFormStrings.tokenMissingForNewHost
            }
        }
        return RBConnectionFormStrings.fallbackFailed
    }
}
