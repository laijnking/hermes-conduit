//
//  RBRecordingConnectionForm.swift
//  Conduit
//
//  录音豆录音上传的 Hermes 连接配置（Phase 0/1）：
//  地址存 UserDefaults、部署 session-token 存 Keychain（AfterFirstUnlock），
//  保存一次后长期有效；录音页与设置 › 录音豆 共用。
//

import SwiftUI

struct RBRecordingConnectionForm: View {
    @ObservedObject private var controller = RBRecordingController.shared
    @State private var address = RBRecordingCredentialStore.savedConnectionURLString()
    @State private var token = ""
    @State private var savedNow = false
    @State private var saveFailed = false
    @State private var hasStoredToken = RBRecordingCredentialStore.hasStoredSessionToken()
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case address
        case token
    }

    private var savedSummary: String? {
        guard hasStoredToken else { return nil }
        let raw = RBRecordingCredentialStore.savedConnectionURLString()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "已保存 token" }
        let host = raw
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return RBRecordingStrings.connectionSavedSummaryPrefix + host
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let savedSummary {
                Label(savedSummary, systemImage: "checkmark.shield")
                    .scaledFont(.footnote.weight(.medium))
                    .foregroundStyle(Color.conduitAccent)
                    .accessibilityIdentifier("recording.connection.savedSummary")
            }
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
                    .accessibilityIdentifier("recording.connection.hasSaved")
            }
            Button {
                save()
            } label: {
                Text(verbatim: RBRecordingStrings.connectionSave)
                    .scaledFont(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(PressableButtonStyle())
            .conduitGlassControl(cornerRadius: 16)
            .accessibilityIdentifier("recording.connection.save")
            if savedNow {
                Text(verbatim: RBRecordingStrings.connectionSaved)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("recording.connection.saved")
            }
            if saveFailed {
                Text(verbatim: RBRecordingStrings.connectionSaveFailed)
                    .scaledFont(.footnote)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("recording.connection.saveFailed")
            }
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

    private func save() {
        focus = nil
        let addressValue = address
        let tokenValue = token
        Task { @MainActor in
            let ok = await controller.saveHermesConnection(baseURL: addressValue, sessionToken: tokenValue)
            savedNow = ok
            saveFailed = !ok
            if ok {
                token = ""
                hasStoredToken = RBRecordingCredentialStore.hasStoredSessionToken()
                let saved = RBRecordingCredentialStore.savedConnectionURLString()
                if !saved.isEmpty { address = saved }
            }
        }
    }
}
