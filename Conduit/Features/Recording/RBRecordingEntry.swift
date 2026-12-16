//
//  RBRecordingEntry.swift
//  Conduit
//
//  Phase 0's way into Recording when no Hermes session or connection is up
//  (P0-4b): the sign-in screen keeps LoginView unchanged and offers this
//  entry over it, so a recording can start offline and upload once Hermes
//  is reachable.
//

import SwiftUI

/// The button the sign-in screen overlays: opens the standalone recording
/// screen without needing a Hermes connection.
struct RBRecordingEntryButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 15, weight: .semibold))
                Text(verbatim: RBRecordingStrings.loginEntry)
                    .scaledFont(.subheadline.weight(.semibold))
            }
            .foregroundStyle(Color.conduitAccent)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .conduitGlassControl(cornerRadius: 22, tint: .conduitAccent.opacity(0.12))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(Text(verbatim: RBRecordingStrings.loginEntryAccessibility))
        .accessibilityIdentifier("recording.loginEntry")
    }
}

/// Phase 0's standalone recording screen: its own navigation stack with a
/// Close button, presented from RootView while Conduit is on the sign-in
/// screen. Inside the V2 shell the same `RBRecordingView` is a tab instead.
struct RBRecordingStandaloneView: View {
    let connectionHint: RBRecordingConnectionHint
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            RBRecordingView(
                connectionHint: connectionHint,
                showsCloseButton: true,
                onClose: onClose
            )
        }
    }
}
