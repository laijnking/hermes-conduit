//
//  RBRecordingSettingsView.swift
//  Conduit
//
//  设置 › 录音豆：配置并保存录音上传的 Hermes 仪表板地址与部署 session-token。
//

import SwiftUI

struct RBRecordingSettingsView: View {
    var body: some View {
        SettingsDetailContainer {
            ConduitSettingsSection(
                title: "录音豆 · 录音上传",
                symbol: "mic.fill",
                tint: .conduitAccent
            ) {
                Text(verbatim: "录音经 Hermes 仪表板代理上传到 Mac 上的录音豆服务；与旧 App（dou.lianxiaoyun.com）共用同一份录音数据。地址与部署 token 只保存在本机，保存一次后长期有效。")
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                RBRecordingConnectionForm()
            }
            ConduitSettingsSection(
                title: "配置说明",
                symbol: "info.circle",
                tint: .conduitAccent
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: "仪表板地址：hermes.51jhow.com（即 https://hermes.51jhow.com）")
                    Text(verbatim: "Token：Hermes 仪表板的部署 session-token，在 Mac 上位于 ~/.hermes/webapp/deployment-session-token；不是 Conduit 的登录密码。")
                    Text(verbatim: "token 存在本机 Keychain（AfterFirstUnlock），地址存在本机偏好设置；重装 App 或换手机时可能需要重新粘贴一次。")
                }
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(Text(verbatim: "录音豆"))
    }
}
