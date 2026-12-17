//
//  RBRecordingOnboardingView.swift
//  Conduit
//
//  屏 11「首次连接」：三步说明 + Hermes 连接表单 + 健康检查/本机待传队列。
//  - 第 1 步：Hermes 登录/连接说明（Conduit 登录页负责账号登录；未登录也能先录音离线保存）；
//  - 第 2 步：连接 Hermes 仪表板代理（RBRecordingConnectionForm：Hermes 地址 + 部署
//    session-token，或复用 Conduit dashboard 登录态）；
//  - 第 3 步：代理健康检查与本地待传队列（实时 health / pendingCount / 最近错误，可重新检查）；
//  - 错误态覆盖未配置、401/403、代理不可用、离线，并说明仍可本地录音待恢复上传；
//  - 不接管启动流程、不强制弹窗阻塞，继续按钮只回调 onContinue 或 dismiss；保留无参 init。
//

import SwiftUI

/// 屏 11 的固定文案（verbatim / String 常量，不触发 String Catalog 扫描）。
enum RBOnboardingStrings {
    static let title = "首次连接"
    static let subtitle = "三步连上 Hermes 仪表板代理；不连接也能先本地录音。"
    static let continueTitle = "继续"
    static let step1Tag = "第 1 步"
    static let step1Title = "Hermes 登录 / 连接"
    static let step1Body = "Conduit 登录页负责账号登录；未登录也可以先本地录音离线保存，连接恢复后自动续传。"
    static let step1DashboardLabel = "Conduit 仪表板"
    static let step1LoginLabel = "账号登录"
    static let step1LocalTokenLabel = "本机部署 token"
    static let step1OfflineNote = "不登录也能进入录音页起录：录音先存在本机，等登录或连接恢复后再上传。"
    static let dashboardNotSaved = "未保存仪表板"
    static let dashboardLoggedIn = "已登录（检测到 session-token）"
    static let dashboardLoggedOut = "未登录或未检测到 session-token"
    static let keychainTokenSaved = "已保存到 Keychain"
    static let keychainTokenNotSaved = "未保存"

    static let step2Tag = "第 2 步"
    static let step2Title = "连接 Hermes 仪表板代理"
    static let step2Body = "填写 Hermes 仪表板地址与部署 session-token；也可以不单独保存连接，复用当前 Conduit 仪表板登录的地址与 session-token。这里不是接收端地址，不需要访问令牌或写令牌。"
    static let step2TokenNote = "token 留空时仅在地址不变时沿用已保存 token；换主机必须填写对应的部署 session-token。"

    static let step3Tag = "第 3 步"
    static let step3Title = "代理健康检查与本地待传队列"
    static let step3Body = "检查 Hermes 代理是否可用，并查看本机待传数量与最近错误；代理不可用或离线时，录音仍保存在本机。"
    static let healthLabel = "连接健康"
    static let pendingLabel = "本机待传"
    static let queueHealthLabel = "队列健康"
    static let latestCheckLabel = "最近测试"
    static let latestErrorLabel = "最近错误"
    static let localFilesLabel = "本机录音文件"
    static let recheck = "重新检查"
    static let checking = "正在检查…"
    static let notChecked = "尚未检查"
    static let noError = "暂无错误"

    static let successTitlePrefix = "已连接 "
    static let fallbackHost = "Hermes 仪表板"
    static let successBackendNote = "录音经 Hermes 仪表板代理（/api/plugins/recorderbean/v1）上传到 Mac 上的录音豆服务；与旧 App（dou.lianxiaoyun.com）共用同一份后端数据。"
    static let successPendingNote = "本机待传录音会在连接可用后自动续传。"
    static let unconfiguredTitle = "还没配置 Hermes 连接"
    static let unconfiguredMessage = "请在第 2 步填写 Hermes 仪表板地址与部署 session-token，或先完成 Conduit 登录。未配置时仍可本地录音，连接后自动续传。"
    static let authTitle = "连接需要重新登录或更换 token"
    static let authMessage = "会话被 Hermes 拒绝：请重新登录 Hermes（Conduit 登录页），或在第 2 步更换部署 session-token；本机待传录音已保留。"
    static let invalidTitle = "连接配置或响应异常"
    static let invalidMessage = "请检查 Hermes 仪表板地址是否形如 https://hermes.51jhow.com，并确认 recorderbean 插件已启用；仍可本地录音，待恢复后自动续传。"
    static let proxyTitle = "Hermes 代理暂不可用"
    static let proxyMessage = "Hermes 代理或插件暂不可用：仍可本地录音，恢复后自动续传。"
    static let offlineTitle = "网络不可用"
    static let offlineMessage = "当前网络不可用：仍可本地录音并离线保存，网络恢复后自动续传。"
    static let checkingTitle = "尚未完成检查"
    static let checkingMessage = "点「重新检查」刷新代理健康与本地待传队列。"
    static let statusSuffixPrefix = "（HTTP "
    static let statusSuffixSuffix = "）"
}

/// 屏 11 底部状态卡的类型。
enum RBOnboardingStatusKind: Equatable {
    case success
    case unconfigured
    case auth
    case invalid
    case proxy
    case offline
    case checking
}

struct RBRecordingOnboardingView: View {
    @ObservedObject private var controller = RBRecordingController.shared
    @Environment(\.dismiss) private var dismiss
    private let onContinue: (() -> Void)?

    @State private var connection = RBRecordingConnectionSnapshot.current()
    @State private var storage = RBStorageSnapshot.empty
    @State private var checkResult: RBProxyHealthResult?
    @State private var isChecking = false

    init(onContinue: (() -> Void)? = nil) {
        self.onContinue = onContinue
    }

    var body: some View {
        RBPageScaffold {
            VStack(alignment: .leading, spacing: 14) {
                headerRow
                step1Card
                step2Card
                step3Card
                statusCard
            }
        }
        .navigationTitle(Text(verbatim: RBOnboardingStrings.title))
        .navigationBarTitleDisplayMode(.inline)
        .task { await runCheck() }
        .onChange(of: controller.health) { _, _ in
            reloadConnection()
            reloadStorage()
        }
        .onChange(of: controller.pendingCount) { _, _ in
            reloadStorage()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.11")
    }

    // MARK: - 头部

    private var headerRow: some View {
        RBPageHeader(
            title: RBOnboardingStrings.title,
            subtitle: RBOnboardingStrings.subtitle
        ) {
            Button {
                continueTapped()
            } label: {
                Text(verbatim: RBOnboardingStrings.continueTitle)
                    .scaledFont(.footnote.weight(.semibold))
                    .foregroundStyle(Color.conduitAccent)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
            }
            .buttonStyle(PressableButtonStyle())
            .conduitGlassControl(cornerRadius: 18, tint: Color.conduitAccent.opacity(0.12))
            .accessibilityIdentifier("onboarding.continue")
        }
    }

    // MARK: - 第 1 步：Hermes 登录 / 连接

    private var step1Card: some View {
        stepCard(
            tag: RBOnboardingStrings.step1Tag,
            title: RBOnboardingStrings.step1Title,
            identifier: "onboarding.step.1"
        ) {
            Text(verbatim: RBOnboardingStrings.step1Body)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                RBInfoRow(label: RBOnboardingStrings.step1DashboardLabel, value: dashboardText)
                RBInfoRow(label: RBOnboardingStrings.step1LoginLabel, value: dashboardLoginText)
                RBInfoRow(label: RBOnboardingStrings.step1LocalTokenLabel, value: localTokenText)
            }
            Text(verbatim: RBOnboardingStrings.step1OfflineNote)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var dashboardText: String {
        if let host = connection.dashboardHost, !host.isEmpty { return host }
        if let label = connection.dashboardLabel, !label.isEmpty { return label }
        return RBOnboardingStrings.dashboardNotSaved
    }

    private var dashboardLoginText: String {
        connection.hasDashboardSessionToken
            ? RBOnboardingStrings.dashboardLoggedIn
            : RBOnboardingStrings.dashboardLoggedOut
    }

    private var localTokenText: String {
        connection.hasKeychainDeploymentToken
            ? RBOnboardingStrings.keychainTokenSaved
            : RBOnboardingStrings.keychainTokenNotSaved
    }

    // MARK: - 第 2 步：连接 Hermes 仪表板代理

    private var step2Card: some View {
        stepCard(
            tag: RBOnboardingStrings.step2Tag,
            title: RBOnboardingStrings.step2Title,
            identifier: "onboarding.step.2"
        ) {
            Text(verbatim: RBOnboardingStrings.step2Body)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            RBRecordingConnectionForm(onSaved: {
                Task { @MainActor in handleConnectionSaved() }
            })
            Text(verbatim: RBOnboardingStrings.step2TokenNote)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 第 3 步：代理健康检查与本地待传队列

    private var step3Card: some View {
        let info = RBRecordingHealthDisplay.info(for: controller.health)
        return stepCard(
            tag: RBOnboardingStrings.step3Tag,
            title: RBOnboardingStrings.step3Title,
            identifier: "onboarding.step.3"
        ) {
            Text(verbatim: RBOnboardingStrings.step3Body)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                RBInfoRow(label: RBOnboardingStrings.healthLabel, value: info.label)
                    .accessibilityIdentifier("onboarding.health")
                RBInfoRow(label: RBOnboardingStrings.pendingLabel, value: storage.pendingText())
                    .accessibilityIdentifier("onboarding.pendingCount")
                RBInfoRow(label: RBOnboardingStrings.queueHealthLabel, value: storage.queueHealthText())
                RBInfoRow(label: RBOnboardingStrings.latestCheckLabel, value: latestCheckText)
                    .accessibilityIdentifier("onboarding.lastCheck")
                RBInfoRow(label: RBOnboardingStrings.latestErrorLabel, value: latestErrorText)
                    .accessibilityIdentifier("onboarding.lastError")
                RBInfoRow(label: RBOnboardingStrings.localFilesLabel, value: storage.recordingsText())
            }
            if let detail = checkResult?.detailText(), !detail.isEmpty {
                Text(verbatim: detail)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            RBPrimaryButton(
                title: isChecking ? RBOnboardingStrings.checking : RBOnboardingStrings.recheck,
                systemImage: "arrow.clockwise",
                isDisabled: isChecking,
                identifier: "onboarding.check"
            ) {
                Task { await runCheck() }
            }
            Text(verbatim: info.hint)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var latestCheckText: String {
        guard let checkResult else { return RBOnboardingStrings.notChecked }
        return checkResult.displayText()
    }

    private var latestErrorText: String {
        let recordings = controller.localRecordings()
        let latest = recordings
            .filter { !($0.lastError ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.recordedAt > $1.recordedAt }
            .first
        if let error = latest?.lastError, !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return error
        }
        if let result = checkResult, !result.isSuccess {
            return result.displayText()
        }
        if controller.health == .needsRelogin { return RBSettingsStrings.healthNeedsReloginHint }
        if controller.health == .proxyUnavailable { return RBSettingsStrings.healthProxyUnavailableHint }
        if controller.health == .offline { return RBSettingsStrings.healthOfflineHint }
        return RBOnboardingStrings.noError
    }

    // MARK: - 底部状态卡

    private var statusCard: some View {
        let status = statusPresentation()
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: status.symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(status.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: status.title)
                    .scaledFont(.subheadline.weight(.semibold))
                    .foregroundStyle(status.kind == .success ? .green : .primary)
                Text(verbatim: status.message)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 18, interactive: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("onboarding.status")
    }

    private func statusPresentation() -> (
        kind: RBOnboardingStatusKind,
        title: String,
        message: String,
        symbol: String,
        tint: Color
    ) {
        if let result = checkResult {
            switch result.kind {
            case .success:
                return successPresentation()
            case .notConfigured:
                return unconfiguredPresentation()
            case .invalidAddress, .healthNotOK:
                return invalidPresentation(status: result.statusCode)
            case .invalidResponse:
                return invalidPresentation(status: result.statusCode)
            case .unauthorized, .forbidden:
                return authPresentation(status: result.statusCode)
            case let .notFound(status):
                return invalidPresentation(status: status)
            case .serverError:
                return proxyPresentation(status: result.statusCode)
            case let .httpError(status, _):
                if status == 404 {
                    return invalidPresentation(status: status)
                }
                return proxyPresentation(status: status)
            case .network:
                return offlinePresentation()
            }
        }
        switch controller.health {
        case .ready:
            return successPresentation()
        case .needsRelogin:
            return authPresentation(status: nil)
        case .notSignedIn:
            return unconfiguredPresentation()
        case .proxyUnavailable:
            return proxyPresentation(status: nil)
        case .offline:
            return offlinePresentation()
        case .unknown:
            if connection.isConfigured {
                return checkingPresentation()
            }
            return unconfiguredPresentation()
        }
    }

    private func successPresentation() -> (
        kind: RBOnboardingStatusKind, title: String, message: String, symbol: String, tint: Color
    ) {
        let rawHost = connection.host ?? connection.address ?? ""
        let host = rawHost.isEmpty ? RBOnboardingStrings.fallbackHost : rawHost
        return (
            .success,
            RBOnboardingStrings.successTitlePrefix + host,
            RBOnboardingStrings.successBackendNote + "\n" + RBOnboardingStrings.successPendingNote,
            "checkmark.circle.fill",
            .green
        )
    }

    private func unconfiguredPresentation() -> (
        kind: RBOnboardingStatusKind, title: String, message: String, symbol: String, tint: Color
    ) {
        (
            .unconfigured,
            RBOnboardingStrings.unconfiguredTitle,
            RBOnboardingStrings.unconfiguredMessage,
            "link.badge.plus",
            .orange
        )
    }

    private func authPresentation(status: Int?) -> (
        kind: RBOnboardingStatusKind, title: String, message: String, symbol: String, tint: Color
    ) {
        (
            .auth,
            RBOnboardingStrings.authTitle,
            appendStatus(RBOnboardingStrings.authMessage, status: status),
            "person.crop.circle.badge.exclamationmark",
            .orange
        )
    }

    private func invalidPresentation(status: Int?) -> (
        kind: RBOnboardingStatusKind, title: String, message: String, symbol: String, tint: Color
    ) {
        (
            .invalid,
            RBOnboardingStrings.invalidTitle,
            appendStatus(RBOnboardingStrings.invalidMessage, status: status),
            "exclamationmark.triangle.fill",
            .orange
        )
    }

    private func proxyPresentation(status: Int?) -> (
        kind: RBOnboardingStatusKind, title: String, message: String, symbol: String, tint: Color
    ) {
        (
            .proxy,
            RBOnboardingStrings.proxyTitle,
            appendStatus(RBOnboardingStrings.proxyMessage, status: status),
            "exclamationmark.icloud",
            .orange
        )
    }

    private func offlinePresentation() -> (
        kind: RBOnboardingStatusKind, title: String, message: String, symbol: String, tint: Color
    ) {
        (
            .offline,
            RBOnboardingStrings.offlineTitle,
            RBOnboardingStrings.offlineMessage,
            "wifi.slash",
            .secondary
        )
    }

    private func checkingPresentation() -> (
        kind: RBOnboardingStatusKind, title: String, message: String, symbol: String, tint: Color
    ) {
        (
            .checking,
            RBOnboardingStrings.checkingTitle,
            RBOnboardingStrings.checkingMessage,
            "arrow.triangle.2.circlepath.icloud",
            .secondary
        )
    }

    private func appendStatus(_ message: String, status: Int?) -> String {
        guard let status else { return message }
        return message + RBOnboardingStrings.statusSuffixPrefix + "\(status)" + RBOnboardingStrings.statusSuffixSuffix
    }

    // MARK: - 卡片 / 动作

    private func stepCard<Content: View>(
        tag: String,
        title: String,
        identifier: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        RBCardBox {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                RBBadgeView(text: tag)
                Text(verbatim: title)
                    .scaledFont(.subheadline.weight(.semibold))
            }
            content()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private func continueTapped() {
        if let onContinue {
            onContinue()
        } else {
            dismiss()
        }
    }

    @MainActor
    private func runCheck() async {
        if isChecking { return }
        isChecking = true
        let result = await RBProxyHealthTester.probe()
        checkResult = result
        await controller.refreshPending()
        reloadConnection()
        reloadStorage()
        isChecking = false
    }

    @MainActor
    private func handleConnectionSaved() {
        checkResult = nil
        reloadConnection()
        reloadStorage()
    }

    @MainActor
    private func reloadConnection() {
        connection = RBRecordingConnectionSnapshot.current()
    }

    @MainActor
    private func reloadStorage() {
        storage = RBStorageSnapshot.current(controller: controller)
    }
}
