//
//  RBRecordingSettingsView.swift
//  Conduit
//
//  屏 07「设置」：Hermes 连接 / 代理状态 / 本机存储 / 快捷入口 / 关于。
//  - 凭据严格按 RBRecordingCredentialStore 的单一解析口径展示：若录音表单保存了
//    Hermes 地址且 Keychain 有部署 token，就用这一组；否则回落到当前 Conduit
//    dashboard 的地址 + session-token；不允许地址与 token 来自两套不同来源。
//  - 不显示明文 token（只显示是否已保存 / 掩码尾号）；不出现接收端地址、端口、
//    直连入口、访问令牌或写令牌输入。
//  - 代理状态来自 RBRecordingController.shared.health；「测试连接」经 RBAPIClient
//    GET {baseURL}/api/plugins/recorderbean/v1/health，展示 HTTP 状态码分类。
//  - 本机存储只读展示与导出台传 ID，不删除任何数据。
//

import SwiftUI

// MARK: - 固定文案

/// 屏 07 的固定文案（verbatim / String 常量，不触发 String Catalog 扫描）。
enum RBSettingsStrings {
    static let screenTitle = "录音豆"
    static let connectionSectionTitle = "Hermes 连接"
    static let proxySectionTitle = "代理状态"
    static let storageSectionTitle = "本机存储"
    static let entriesSectionTitle = "快捷入口"
    static let aboutSectionTitle = "关于"
    static let cardSectionTitle = "A5 录音卡"
    static let cardConnectHint = "连接、录音与取回卡片上的录音"
    static let cardManage = "管理录音卡"
    static let cardLinked = "已连接"
    static let cardUnlinked = "未连接"
    static let cardSerial = "序列号"
    static let cardBattery = "电量"
    static let cardFree = "剩余容量"
    static let cardSourceNote = "会议录音可放在卡上录，连手机后取回、入库、自动上传；不接入实时字幕。"

    static let addressRowLabel = "已解析地址"
    static let hostRowLabel = "当前主机"
    static let sourceRowLabel = "凭据来源"
    static let tokenRowLabel = "部署 token"
    static let connectionNotConfigured = "未配置"
    static let connectionSavedAddressMissingToken = "已保存地址 · 缺少部署 token"
    static let connectionSourceForm = "录音连接表单 · Keychain 部署 token"
    static let connectionSourceDashboard = "Conduit 登录 · 仪表板 session-token"
    static let connectionSourceKeychain = "Keychain 部署 token（配当前仪表板地址）"
    static let connectionSourceNone = "未配置 Hermes 连接"
    static let tokenNotSaved = "未保存"
    static let tokenSavedTailPrefix = "已保存（末尾 "
    static let tokenSavedTailSuffix = "）"
    static let tokenSavedMasked = "已保存（已掩码）"
    static let connectionResolutionNote = "录音模块所有请求只使用这一组地址与 token：若在下方录音表单保存了地址和部署 token，就用这一组；否则复用当前 Conduit 仪表板登录的地址与 session-token。两处来源不会拼在一起。"

    static let healthRowLabel = "当前健康状态"
    static let healthUnknown = "unknown · 尚未检查"
    static let healthReady = "ready · 代理可用"
    static let healthNotSignedIn = "notSignedIn · 未登录或未配置连接"
    static let healthNeedsRelogin = "needsRelogin · 会话失效，需重新登录"
    static let healthProxyUnavailable = "proxyUnavailable · 代理暂不可用"
    static let healthOffline = "offline · 网络不可用"
    static let healthUnknownHint = "点「测试连接」检查 Hermes 代理健康。"
    static let healthReadyHint = "Hermes 代理健康，停止录音后自动上传。"
    static let healthNotSignedInHint = "先登录 Hermes 或保存部署 session-token；本地录音仍会保存，连接后自动续传。"
    static let healthNeedsReloginHint = "请重新登录 Hermes，或更换部署 session-token；本机待传音频已保留。"
    static let healthProxyUnavailableHint = "Hermes 代理或插件暂不可用；仍可本地录音，恢复后自动续传。"
    static let healthOfflineHint = "当前网络不可用；仍可本地录音，网络恢复后自动续传。"

    static let testConnection = "测试连接"
    static let testingConnection = "正在测试连接…"
    static let refreshStatus = "刷新状态"
    static let refreshAccessibility = "刷新设置状态"
    static let testResultLabel = "最近测试"
    static let testIdle = "尚未测试：点「测试连接」检查 HTTP 状态码。"
    static let retry = "重试"
    static let resultOk = "ok=true · 代理可用"
    static let resultAuth = "会话无效，请重新登录 Hermes"
    static let resultForbidden = "无权限访问录音代理，请重新登录或更换 token"
    static let resultNotFound = "代理路径不存在，请确认 Hermes 的 recorderbean 插件已启用"
    static let resultServer = "Hermes 代理暂不可用，稍后再试"
    static let resultHTTP = "请求失败"
    static let resultHealthNotOK = "响应 ok!=true，健康检查未通过"
    static let resultInvalidResponse = "响应格式异常，不是有效的健康检查响应"
    static let resultNetwork = "网络错误：无法连接 Hermes，请检查网络或地址"
    static let resultNotConfigured = "未配置：没有可用的 Hermes 地址或 token"
    static let resultInvalidAddress = "地址无效：无法解析 Hermes 仪表板地址"
    static let resultVersionPrefix = " · 版本 "

    static let storageReadFailed = "读取本机录音目录失败，可点重试。"
    static let storageRecordingsLabel = "本地录音"
    static let storageSizeLabel = "占用空间"
    static let storagePendingLabel = "待上传"
    static let storageUploadedLabel = "已上传副本"
    static let storageQueueHealthLabel = "队列健康"
    static let storageSysQueueLabel = "系统队列"
    static let storageZero = "0 KB"
    static let storageNote = "录音先写入 Documents/recordings/*.m4a 与 Documents/index.json，后台队列在 Documents/upload-queue.json。上传成功后不会自动删除本机副本；只有在「本机待处理」里主动删除才移除本机文件（不影响 Mac 服务端）。本页只读与导出，不删除任何数据；卸载 App 会连同本地容器一起移除。"
    static let queueClean = "正常"
    static let queueNeedsLogin = "有录音需重新登录后才会续传"
    static let queueProxyUnavailable = "最近一次上传遇到代理不可用"
    static let queueOffline = "最近一次上传遇到网络错误"
    static let exportPendingIDs = "导出待传 ID"
    static let openPending = "本机待处理"

    static let entryOnboardingTitle = "首次连接"
    static let entryOnboardingSubtitle = "Hermes 登录 · 连接 · 健康检查"
    static let entrySearchTitle = "搜索"
    static let entrySearchSubtitle = "标题与正文"
    static let entryExportTitle = "导出"
    static let entryExportSubtitle = "生成 zip"
    static let entryPendingTitle = "本机待处理"
    static let entryPendingSubtitle = "队列 · 重试 · 导出待传 ID"

    static let appVersionLabel = "App 版本"
    static let buildLabel = "构建号"
    static let bundleIDLabel = "Bundle ID"
    static let proxyPrefixLabel = "代理前缀"
    static let unknownValue = "未知"
    static let aboutSharedBackendNote = "新 App 与旧 App（dou.lianxiaoyun.com）共用同一份后端录音数据：录音都保存在 Mac 上的录音豆服务里，新旧 App 只是上传入口不同。"
    static let aboutProxyNote = "所有录音请求只走 Hermes 仪表板代理前缀 /api/plugins/recorderbean/v1；App 不直连接收服务，也不保存接收端访问令牌或写令牌。"
}

// MARK: - 连接解析快照

/// 凭据来源（与 RBRecordingCredentialStore.loadUploadCredentials 的单一解析口径一致）。
enum RBRecordingCredentialSource: String, Sendable {
    case recordingFormKeychain
    case dashboardSession
    case keychainToken
    case savedAddressMissingToken
    case none
}

/// 当前解析到的 Hermes 连接（只含 host/地址/来源/掩码尾号，不含明文 token）。
struct RBRecordingConnectionSnapshot: Equatable, Sendable {
    let address: String?
    let host: String?
    let source: RBRecordingCredentialSource
    let hasToken: Bool
    let tokenTail: String?
    let hasDashboard: Bool
    let dashboardLabel: String?
    let dashboardHost: String?
    let hasDashboardSessionToken: Bool
    let hasKeychainDeploymentToken: Bool

    var isConfigured: Bool {
        hasToken && !(address ?? "").isEmpty
    }

    func addressText() -> String {
        guard let address, !address.isEmpty else { return RBSettingsStrings.connectionNotConfigured }
        return address
    }

    func hostDisplay() -> String {
        guard let host, !host.isEmpty else { return RBSettingsStrings.connectionNotConfigured }
        return host
    }

    func sourceText() -> String {
        switch source {
        case .recordingFormKeychain:
            return RBSettingsStrings.connectionSourceForm
        case .dashboardSession:
            return RBSettingsStrings.connectionSourceDashboard
        case .keychainToken:
            return RBSettingsStrings.connectionSourceKeychain
        case .savedAddressMissingToken:
            return RBSettingsStrings.connectionSavedAddressMissingToken
        case .none:
            return RBSettingsStrings.connectionSourceNone
        }
    }

    func tokenText() -> String {
        guard hasToken else { return RBSettingsStrings.tokenNotSaved }
        if let tokenTail, !tokenTail.isEmpty {
            return RBSettingsStrings.tokenSavedTailPrefix + tokenTail + RBSettingsStrings.tokenSavedTailSuffix
        }
        return RBSettingsStrings.tokenSavedMasked
    }

    /// 按 RBRecordingCredentialStore 解析当前连接；只读，不写 token、不打印 token。
    static func current() -> RBRecordingConnectionSnapshot {
        let savedURL = RBRecordingCredentialStore.savedConnectionURL()
        let keychainTokenBefore = RBRecordingCredentialStore.tokenStore.load()?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolved = RBRecordingCredentialStore.loadUploadCredentials()
        let dashboard = RBRecordingCredentialStore.activeDashboard()
        let dashboardSession = dashboardSessionToken(for: dashboard)
        let dashboardURL = dashboard.flatMap {
            normalizedURL(from: $0.normalizedURL) ?? normalizedURL(from: $0.pendingURL)
        }
        let dashboardHost = dashboardURL.flatMap { hostText(from: $0.absoluteString) }

        let source: RBRecordingCredentialSource
        let addressURL: URL?
        if let savedURL {
            if resolved != nil {
                source = .recordingFormKeychain
                addressURL = savedURL
            } else {
                source = .savedAddressMissingToken
                addressURL = savedURL
            }
        } else if let resolved {
            source = dashboardSession != nil ? .dashboardSession : .keychainToken
            addressURL = resolved.baseURL
        } else {
            source = .none
            addressURL = dashboardURL ?? RBRecordingCredentialStore.defaultBaseURL()
        }

        let resolvedToken = resolved?.sessionToken
        return RBRecordingConnectionSnapshot(
            address: addressURL?.absoluteString,
            host: addressURL.flatMap { hostText(from: $0.absoluteString) },
            source: source,
            hasToken: resolved != nil,
            tokenTail: maskedTail(of: resolvedToken),
            hasDashboard: dashboard != nil,
            dashboardLabel: dashboard?.label,
            dashboardHost: dashboardHost,
            hasDashboardSessionToken: dashboardSession != nil,
            hasKeychainDeploymentToken: !keychainTokenBefore.isEmpty
        )
    }

    /// 只保留末尾 4 位用于掩码展示；短 token 一律不显示尾号，避免泄露整段凭据。
    static func maskedTail(of token: String?) -> String? {
        guard let token = token?.trimmingCharacters(in: .whitespacesAndNewlines), token.count >= 8 else {
            return nil
        }
        return String(token.suffix(4))
    }

    static func hostText(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        if let url = URL(string: withScheme), let host = url.host, !host.isEmpty {
            let lower = host.lowercased()
            if let port = url.port {
                return "\(lower):\(port)"
            }
            return lower
        }
        let stripped = trimmed
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
        let cut = stripped.split(separator: "/").first.map(String.init) ?? stripped
        return cut.lowercased()
    }

    static func normalizedURL(from raw: String?) -> URL? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        let normalized = (try? ConnectionURLPolicy.normalizedBaseURL(withScheme)) ?? withScheme
        guard let url = URL(string: normalized),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        return url
    }

    private static func dashboardSessionToken(for dashboard: SavedDashboard?) -> String? {
        guard let dashboard,
              let tokens = KeychainHelper.loadNativeOAuthTokens(dashboardID: dashboard.id),
              tokens.isSessionToken else { return nil }
        let token = tokens.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty ? nil : token
    }
}

// MARK: - 代理健康展示与测试

/// RBRecordingController.health 的文案/图标/颜色映射。
enum RBRecordingHealthDisplay {
    static func info(for health: RBRecordingHealth) -> (label: String, hint: String, symbol: String, tint: Color) {
        switch health {
        case .ready:
            return (
                RBSettingsStrings.healthReady,
                RBSettingsStrings.healthReadyHint,
                "checkmark.icloud",
                .green
            )
        case .needsRelogin:
            return (
                RBSettingsStrings.healthNeedsRelogin,
                RBSettingsStrings.healthNeedsReloginHint,
                "person.crop.circle.badge.exclamationmark",
                .orange
            )
        case .notSignedIn:
            return (
                RBSettingsStrings.healthNotSignedIn,
                RBSettingsStrings.healthNotSignedInHint,
                "person.crop.circle.badge.exclamationmark",
                .orange
            )
        case .proxyUnavailable:
            return (
                RBSettingsStrings.healthProxyUnavailable,
                RBSettingsStrings.healthProxyUnavailableHint,
                "exclamationmark.icloud",
                .orange
            )
        case .offline:
            return (
                RBSettingsStrings.healthOffline,
                RBSettingsStrings.healthOfflineHint,
                "wifi.slash",
                .secondary
            )
        case .unknown:
            return (
                RBSettingsStrings.healthUnknown,
                RBSettingsStrings.healthUnknownHint,
                "arrow.triangle.2.circlepath.icloud",
                .secondary
            )
        }
    }
}

/// 一次代理健康测试的分类结果（含 HTTP 状态码，不保存/不打印 token）。
struct RBProxyHealthResult: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case success(status: Int, version: String?)
        case notConfigured
        case invalidAddress
        case unauthorized(status: Int)
        case forbidden(status: Int)
        case notFound(status: Int)
        case serverError(status: Int, detail: String?)
        case httpError(status: Int, detail: String?)
        case healthNotOK(status: Int)
        case invalidResponse(status: Int?)
        case network
    }

    let kind: Kind

    var isSuccess: Bool {
        if case .success = kind { return true }
        return false
    }

    var statusCode: Int? {
        switch kind {
        case let .success(status, _),
             let .unauthorized(status),
             let .forbidden(status),
             let .notFound(status),
             let .serverError(status, _),
             let .httpError(status, _),
             let .healthNotOK(status):
            return status
        case let .invalidResponse(status):
            return status
        case .notConfigured, .invalidAddress, .network:
            return nil
        }
    }

    var needsRelogin: Bool {
        switch kind {
        case .unauthorized, .forbidden: return true
        default: return false
        }
    }

    var isProxyUnavailable: Bool {
        switch kind {
        case .serverError, .notFound, .healthNotOK: return true
        case let .httpError(status, _):
            return status == 404 || (500..<600).contains(status)
        default:
            return false
        }
    }

    var isOffline: Bool {
        if case .network = kind { return true }
        return false
    }

    var isNotConfigured: Bool {
        switch kind {
        case .notConfigured, .invalidAddress: return true
        default: return false
        }
    }

    func displayText() -> String {
        switch kind {
        case let .success(status, version):
            var text = "HTTP \(status) · " + RBSettingsStrings.resultOk
            if let version, !version.isEmpty {
                text += RBSettingsStrings.resultVersionPrefix + version
            }
            return text
        case let .unauthorized(status):
            return "HTTP \(status) · " + RBSettingsStrings.resultAuth
        case let .forbidden(status):
            return "HTTP \(status) · " + RBSettingsStrings.resultForbidden
        case let .notFound(status):
            return "HTTP \(status) · " + RBSettingsStrings.resultNotFound
        case let .serverError(status, _):
            return "HTTP \(status) · " + RBSettingsStrings.resultServer
        case let .httpError(status, _):
            return "HTTP \(status) · " + RBSettingsStrings.resultHTTP
        case let .healthNotOK(status):
            return "HTTP \(status) · " + RBSettingsStrings.resultHealthNotOK
        case let .invalidResponse(status):
            if let status {
                return "HTTP \(status) · " + RBSettingsStrings.resultInvalidResponse
            }
            return RBSettingsStrings.resultInvalidResponse
        case .network:
            return RBSettingsStrings.resultNetwork
        case .notConfigured:
            return RBSettingsStrings.resultNotConfigured
        case .invalidAddress:
            return RBSettingsStrings.resultInvalidAddress
        }
    }

    func detailText() -> String? {
        switch kind {
        case let .serverError(_, detail), let .httpError(_, detail):
            guard let detail, !detail.isEmpty else { return nil }
            return detail
        default:
            return nil
        }
    }

    func accessibilityText() -> String {
        if let detail = detailText(), !detail.isEmpty {
            return displayText() + " · " + detail
        }
        return displayText()
    }
}

/// 代理健康探测：经 RBAPIClient GET {baseURL}/api/plugins/recorderbean/v1/health。
enum RBProxyHealthTester {
    private struct RBPayload: Decodable {
        let ok: Bool?
        let version: String?
    }

    static func probe() async -> RBProxyHealthResult {
        do {
            let (data, response) = try await RBAPIClient.dataResponse(path: "health", timeout: 10)
            let status = response.statusCode
            guard let payload = try? JSONDecoder().decode(RBPayload.self, from: data) else {
                return RBProxyHealthResult(kind: .invalidResponse(status: status))
            }
            if payload.ok == true {
                return RBProxyHealthResult(kind: .success(status: status, version: payload.version))
            }
            return RBProxyHealthResult(kind: .healthNotOK(status: status))
        } catch is CancellationError {
            return RBProxyHealthResult(kind: .network)
        } catch let error as RBAPIError {
            return result(for: error)
        } catch {
            return RBProxyHealthResult(kind: .network)
        }
    }

    static func result(for error: RBAPIError) -> RBProxyHealthResult {
        switch error {
        case .notSignedIn:
            return RBProxyHealthResult(kind: .notConfigured)
        case .invalidBaseURL:
            return RBProxyHealthResult(kind: .invalidAddress)
        case .invalidResponse:
            return RBProxyHealthResult(kind: .invalidResponse(status: nil))
        case .network:
            return RBProxyHealthResult(kind: .network)
        case .unauthorized:
            return RBProxyHealthResult(kind: .unauthorized(status: 401))
        case .forbidden:
            return RBProxyHealthResult(kind: .forbidden(status: 403))
        case let .proxyUnavailable(status, detail):
            return RBProxyHealthResult(kind: .serverError(status: status, detail: detail))
        case let .http(status, detail, _):
            if status == 401 {
                return RBProxyHealthResult(kind: .unauthorized(status: status))
            }
            if status == 403 {
                return RBProxyHealthResult(kind: .forbidden(status: status))
            }
            if status == 404 {
                return RBProxyHealthResult(kind: .notFound(status: status))
            }
            if (500..<600).contains(status) {
                return RBProxyHealthResult(kind: .serverError(status: status, detail: detail))
            }
            return RBProxyHealthResult(kind: .httpError(status: status, detail: detail))
        }
    }
}

// MARK: - 本机存储快照

struct RBStorageSnapshot: Equatable, Sendable {
    let recordingFileCount: Int
    let totalBytes: Int64
    let indexedCount: Int
    let pendingCount: Int
    let failedCount: Int
    let needsLoginCount: Int
    let uploadedLocalCount: Int
    let queuedCount: Int
    let hasQueueNeedsLogin: Bool
    let queueProxyUnavailable: Bool
    let queueNetworkUnavailable: Bool
    let errorMessage: String?

    static let empty = RBStorageSnapshot(
        recordingFileCount: 0,
        totalBytes: 0,
        indexedCount: 0,
        pendingCount: 0,
        failedCount: 0,
        needsLoginCount: 0,
        uploadedLocalCount: 0,
        queuedCount: 0,
        hasQueueNeedsLogin: false,
        queueProxyUnavailable: false,
        queueNetworkUnavailable: false,
        errorMessage: nil
    )

    /// 读取 Documents/recordings 下的录音文件数量与总大小，以及控制器队列读数。
    @MainActor
    static func current(controller: RBRecordingController) -> RBStorageSnapshot {
        let fileManager = FileManager.default
        var fileCount = 0
        var totalBytes: Int64 = 0
        var readError: String?
        if let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first {
            let directory = documents.appendingPathComponent("recordings", isDirectory: true)
            if fileManager.fileExists(atPath: directory.path) {
                do {
                    let urls = try fileManager.contentsOfDirectory(
                        at: directory,
                        includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                        options: [.skipsHiddenFiles]
                    )
                    for url in urls {
                        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                        if values?.isRegularFile == false { continue }
                        fileCount += 1
                        totalBytes += Int64(values?.fileSize ?? 0)
                    }
                } catch {
                    readError = RBSettingsStrings.storageReadFailed
                }
            }
        } else {
            readError = RBSettingsStrings.storageReadFailed
        }

        let recordings = controller.localRecordings()
        let uploadedLocal = recordings.filter {
            $0.status == .uploaded && controller.hasLocalAudio($0)
        }.count
        let queueHealth = controller.localQueueHealth
        return RBStorageSnapshot(
            recordingFileCount: fileCount,
            totalBytes: totalBytes,
            indexedCount: recordings.count,
            pendingCount: controller.pendingCount,
            failedCount: recordings.filter { $0.status == .failed }.count,
            needsLoginCount: recordings.filter { $0.status == .needsLogin }.count,
            uploadedLocalCount: uploadedLocal,
            queuedCount: controller.queuedLocalIds().count,
            hasQueueNeedsLogin: queueHealth.hasNeedsLogin,
            queueProxyUnavailable: queueHealth.proxyUnavailable,
            queueNetworkUnavailable: queueHealth.networkUnavailable,
            errorMessage: readError
        )
    }

    func recordingsText() -> String {
        "\(recordingFileCount) 个（索引 \(indexedCount) 条）"
    }

    func sizeText() -> String {
        guard totalBytes > 0 else { return RBSettingsStrings.storageZero }
        return ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }

    func pendingText() -> String {
        if failedCount == 0 && needsLoginCount == 0 {
            return "\(pendingCount) 条"
        }
        return "\(pendingCount) 条（失败 \(failedCount) · 需重登 \(needsLoginCount)）"
    }

    func uploadedText() -> String {
        "\(uploadedLocalCount) 条"
    }

    func queuedText() -> String {
        "\(queuedCount) 条排队"
    }

    func queueHealthText() -> String {
        if hasQueueNeedsLogin { return RBSettingsStrings.queueNeedsLogin }
        if queueProxyUnavailable { return RBSettingsStrings.queueProxyUnavailable }
        if queueNetworkUnavailable { return RBSettingsStrings.queueOffline }
        return RBSettingsStrings.queueClean
    }
}

/// 屏 07「导出待传 ID」的 JSON 行（不删除任何数据）。
struct RBSettingsPendingExportItem: Codable {
    let localId: String
    let serverId: String?
    let status: String
    let recordedAt: Date
    let durationMs: Int
    let fileName: String
    let error: String?
    let queued: Bool
}

// MARK: - 屏 07

struct RBRecordingSettingsView: View {
    @ObservedObject private var controller = RBRecordingController.shared
    @ObservedObject private var card = RBRecordingController.shared.card
    @State private var showCardSheet = false
    @State private var connection = RBRecordingConnectionSnapshot.current()
    @State private var storage = RBStorageSnapshot.empty
    @State private var testResult: RBProxyHealthResult?
    @State private var isTestingHealth = false
    @State private var isRefreshing = false

    var body: some View {
        SettingsDetailContainer {
            connectionSection
            cardSection
            proxySection
            storageSection
            entriesSection
            aboutSection
        }
        .navigationTitle(Text(verbatim: RBSettingsStrings.screenTitle))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await refreshAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isRefreshing)
                .accessibilityLabel(Text(verbatim: RBSettingsStrings.refreshAccessibility))
                .accessibilityIdentifier("settings.recording.refresh")
            }
        }
        .task { await refreshAll() }
        .onChange(of: controller.health) { _, _ in
            reloadConnection()
            reloadStorage()
        }
        .onChange(of: controller.pendingCount) { _, _ in
            reloadStorage()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.07")
    }

    // MARK: Hermes 连接

    private var connectionSection: some View {
        ConduitSettingsSection(
            title: RBSettingsStrings.connectionSectionTitle,
            symbol: "link.circle",
            tint: .conduitAccent
        ) {
            VStack(alignment: .leading, spacing: 8) {
                RBInfoRow(label: RBSettingsStrings.addressRowLabel, value: connection.addressText())
                RBInfoRow(label: RBSettingsStrings.hostRowLabel, value: connection.hostDisplay())
                RBInfoRow(label: RBSettingsStrings.sourceRowLabel, value: connection.sourceText())
                RBInfoRow(label: RBSettingsStrings.tokenRowLabel, value: connection.tokenText())
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("settings.recording.connectionSummary")
            Text(verbatim: RBSettingsStrings.connectionResolutionNote)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            RBRecordingConnectionForm(onSaved: {
                Task { @MainActor in handleConnectionSaved() }
            })
        }
    }

    // MARK: A5 录音卡（方案 51）

    private var cardSection: some View {
        ConduitSettingsSection(
            title: RBSettingsStrings.cardSectionTitle,
            symbol: "sdcard",
            tint: .conduitAccent
        ) {
            VStack(alignment: .leading, spacing: 8) {
                RBInfoRow(
                    label: RBSettingsStrings.cardManage,
                    value: card.linkState.isConnected
                        ? (card.status?.name ?? RBSettingsStrings.cardLinked)
                        : RBSettingsStrings.cardUnlinked
                )
                if let status = card.status {
                    RBInfoRow(label: RBSettingsStrings.cardSerial, value: status.serial)
                    RBInfoRow(label: RBSettingsStrings.cardBattery, value: "\(status.battery)%")
                    RBInfoRow(label: RBSettingsStrings.cardFree, value: CardFormat.bytes(status.freeBytes))
                }
                Text(verbatim: RBSettingsStrings.cardSourceNote)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                RBQuietButton(
                    title: RBSettingsStrings.cardManage,
                    systemImage: "sdcard",
                    identifier: "card.settings.manage"
                ) { showCardSheet = true }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("card.settings.section")
        }
        .sheet(isPresented: $showCardSheet) {
            RBCardSheetView()
        }
    }

    // MARK: 代理状态

    private var proxySection: some View {
        let info = RBRecordingHealthDisplay.info(for: controller.health)
        return ConduitSettingsSection(
            title: RBSettingsStrings.proxySectionTitle,
            symbol: "waveform.path.ecg",
            tint: .conduitAccent
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: info.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(info.tint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: RBSettingsStrings.healthRowLabel)
                            .scaledFont(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(verbatim: info.label)
                            .scaledFont(.footnote.weight(.semibold))
                        Text(verbatim: info.hint)
                            .scaledFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settings.recording.health")
            }
            testResultBlock
            HStack(spacing: 8) {
                testConnectionButton
                RBQuietButton(
                    title: RBSettingsStrings.refreshStatus,
                    systemImage: "arrow.triangle.2.circlepath",
                    isDisabled: isRefreshing,
                    identifier: "settings.recording.refreshHealth"
                ) {
                    Task { await refreshAll() }
                }
            }
        }
    }

    private var testConnectionButton: some View {
        Button {
            Task { await runHealthTest() }
        } label: {
            HStack(spacing: 6) {
                if isTestingHealth {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "checkmark.icloud")
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(verbatim: isTestingHealth ? RBSettingsStrings.testingConnection : RBSettingsStrings.testConnection)
                    .scaledFont(.footnote.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 40)
        }
        .buttonStyle(PressableButtonStyle())
        .conduitGlassControl(cornerRadius: 16, tint: Color.conduitAccent.opacity(0.10))
        .disabled(isTestingHealth)
        .accessibilityIdentifier("settings.recording.testConnection")
    }

    @ViewBuilder
    private var testResultBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: RBSettingsStrings.testResultLabel)
                .scaledFont(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if let testResult {
                Text(verbatim: testResult.displayText())
                    .scaledFont(.footnote.weight(.medium))
                    .foregroundStyle(testResult.isSuccess ? .green : .orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.recording.testResult")
                if let detail = testResult.detailText() {
                    Text(verbatim: detail)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !testResult.isSuccess {
                    Button {
                        Task { await runHealthTest() }
                    } label: {
                        Text(verbatim: RBSettingsStrings.retry)
                            .scaledFont(.caption.weight(.semibold))
                            .foregroundStyle(Color.conduitAccent)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 32)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .conduitGlassControl(cornerRadius: 16, tint: Color.conduitAccent.opacity(0.12))
                    .accessibilityIdentifier("settings.recording.testRetry")
                }
            } else {
                Text(verbatim: RBSettingsStrings.testIdle)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.recording.testResult")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings.recording.testBlock")
    }

    // MARK: 本机存储

    private var storageSection: some View {
        ConduitSettingsSection(
            title: RBSettingsStrings.storageSectionTitle,
            symbol: "internaldrive",
            tint: .conduitAccent
        ) {
            if let errorMessage = storage.errorMessage {
                RBErrorBanner(
                    message: errorMessage,
                    retryTitle: RBSettingsStrings.retry,
                    onRetry: { reloadStorage() },
                    identifier: "settings.recording.storageError"
                )
            }
            VStack(alignment: .leading, spacing: 8) {
                RBInfoRow(label: RBSettingsStrings.storageRecordingsLabel, value: storage.recordingsText())
                RBInfoRow(label: RBSettingsStrings.storageSizeLabel, value: storage.sizeText())
                RBInfoRow(label: RBSettingsStrings.storagePendingLabel, value: storage.pendingText())
                RBInfoRow(label: RBSettingsStrings.storageUploadedLabel, value: storage.uploadedText())
                RBInfoRow(label: RBSettingsStrings.storageQueueHealthLabel, value: storage.queueHealthText())
                RBInfoRow(label: RBSettingsStrings.storageSysQueueLabel, value: storage.queuedText())
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("settings.recording.storage")
            Text(verbatim: RBSettingsStrings.storageNote)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ShareLink(item: exportPendingJSON) {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 12, weight: .semibold))
                        Text(verbatim: RBSettingsStrings.exportPendingIDs)
                            .scaledFont(.footnote.weight(.semibold))
                    }
                    .foregroundStyle(Color.conduitAccent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .conduitGlassControl(cornerRadius: 18, tint: Color.conduitAccent.opacity(0.12))
                }
                .accessibilityIdentifier("settings.recording.exportPendingIDs")
                Spacer(minLength: 4)
                NavigationLink {
                    RBRecordingPendingView()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "tray.and.arrow.up")
                            .font(.system(size: 12, weight: .semibold))
                        Text(verbatim: RBSettingsStrings.openPending)
                            .scaledFont(.footnote.weight(.semibold))
                    }
                    .foregroundStyle(Color.conduitAccent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                }
                .buttonStyle(PressableButtonStyle())
                .conduitGlassControl(cornerRadius: 18, tint: Color.conduitAccent.opacity(0.12))
                .accessibilityIdentifier("settings.recording.openPending")
            }
        }
    }

    // MARK: 快捷入口

    private var entriesSection: some View {
        ConduitSettingsSection(
            title: RBSettingsStrings.entriesSectionTitle,
            symbol: "square.grid.2x2",
            tint: .conduitAccent
        ) {
            VStack(spacing: 8) {
                entryLink(
                    title: RBSettingsStrings.entryOnboardingTitle,
                    subtitle: RBSettingsStrings.entryOnboardingSubtitle,
                    symbol: "link",
                    destination: { RBRecordingOnboardingView() },
                    identifier: "rb.entry.onboarding"
                )
                entryLink(
                    title: RBSettingsStrings.entrySearchTitle,
                    subtitle: RBSettingsStrings.entrySearchSubtitle,
                    symbol: "magnifyingglass",
                    destination: { RBSearchView() },
                    identifier: "rb.entry.search"
                )
                entryLink(
                    title: RBSettingsStrings.entryExportTitle,
                    subtitle: RBSettingsStrings.entryExportSubtitle,
                    symbol: "square.and.arrow.up",
                    destination: { RBExportView() },
                    identifier: "rb.entry.export"
                )
                entryLink(
                    title: RBSettingsStrings.entryPendingTitle,
                    subtitle: RBSettingsStrings.entryPendingSubtitle,
                    symbol: "tray.and.arrow.up",
                    destination: { RBRecordingPendingView() },
                    identifier: "rb.entry.pending"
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
            .background(
                Color.primary.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier(identifier)
    }

    // MARK: 关于

    private var aboutSection: some View {
        ConduitSettingsSection(
            title: RBSettingsStrings.aboutSectionTitle,
            symbol: "info.circle",
            tint: .conduitAccent
        ) {
            VStack(alignment: .leading, spacing: 8) {
                RBInfoRow(label: RBSettingsStrings.appVersionLabel, value: appVersionText)
                RBInfoRow(label: RBSettingsStrings.buildLabel, value: buildNumberText)
                RBInfoRow(label: RBSettingsStrings.bundleIDLabel, value: bundleIDText)
                RBInfoRow(label: RBSettingsStrings.proxyPrefixLabel, value: RecordingAPI.proxyPathPrefix)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("settings.recording.about")
            Text(verbatim: RBSettingsStrings.aboutSharedBackendNote)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: RBSettingsStrings.aboutProxyNote)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var appVersionText: String {
        let value = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? RBSettingsStrings.unknownValue : trimmed
    }

    private var buildNumberText: String {
        let value = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? RBSettingsStrings.unknownValue : trimmed
    }

    private var bundleIDText: String {
        let value = Bundle.main.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? RBSettingsStrings.unknownValue : value
    }

    private var exportPendingJSON: String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let queuedIds = controller.queuedLocalIds()
        let rows = controller.localRecordings()
            .filter { $0.status != .uploaded }
            .sorted { $0.recordedAt > $1.recordedAt }
            .map { item in
                RBSettingsPendingExportItem(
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
        guard let data = try? encoder.encode(rows),
              let text = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return text
    }

    // MARK: 刷新 / 测试

    @MainActor
    private func refreshAll() async {
        if isRefreshing { return }
        isRefreshing = true
        await controller.refreshPending()
        reloadConnection()
        reloadStorage()
        isRefreshing = false
    }

    @MainActor
    private func runHealthTest() async {
        if isTestingHealth { return }
        isTestingHealth = true
        let result = await RBProxyHealthTester.probe()
        testResult = result
        await controller.refreshPending()
        reloadConnection()
        reloadStorage()
        isTestingHealth = false
    }

    @MainActor
    private func handleConnectionSaved() {
        testResult = nil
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
