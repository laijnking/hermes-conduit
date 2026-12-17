//
//  RBRecordingCredentials.swift
//  Conduit
//
// 录音传输凭据：baseURL 复用 Conduit 的 Hermes 连接（当前 dashboard 的
// normalizedURL），部署 session-token 存 Keychain（kSecAttrAccessibleAfterFirstUnlock），
// 请求显式带 X-Hermes-Session-Token。App 不保存 receiver token，也不直连 receiver。
//

import Foundation
import Security

/// 上传所需凭据；每次投递/重试都重新取，避免用过期的地址或令牌。
struct UploadCredentials: Equatable {
    let baseURL: URL
    let sessionToken: String
}

/// Keychain 令牌存储的最小接口，便于测试替换（模拟器测试宿主无 Keychain 权限）。
protocol RBRecordingSecureTokenStoring: AnyObject {
    func load() -> String?
    @discardableResult func save(_ token: String) -> Bool
    func delete()
}

/// 生产实现：通用密码项，kSecAttrAccessibleAfterFirstUnlock（可在首次解锁后的后台回调读取）。
final class RBRecordingKeychainTokenStore: RBRecordingSecureTokenStoring {
    static let service = "com.liuaj.conduit.recording"
    static let account = "recording.hermes-deployment-session-token.v1"

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
        ]
    }

    func load() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let token = String(data: data, encoding: .utf8) else {
            return nil
        }
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    @discardableResult
    func save(_ token: String) -> Bool {
        let normalized = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, let data = normalized.data(using: .utf8) else { return false }
        let query = baseQuery
        let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else { return false }
        var insert = query
        insert[kSecValueData as String] = data
        // 要求：部署 token 存 Keychain，kSecAttrAccessibleAfterFirstUnlock。
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
    }

    func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}

/// 测试用内存存储。
final class RBRecordingInMemoryTokenStore: RBRecordingSecureTokenStoring {
    private(set) var token: String?

    init(token: String? = nil) { self.token = token }

    func load() -> String? { token }

    @discardableResult
    func save(_ token: String) -> Bool {
        self.token = token
        return true
    }

    func delete() { token = nil }
}

/// 录音传输凭据解析（可在后台回调/非主线程调用）。
enum RBRecordingCredentialStore {
    nonisolated(unsafe) static var tokenStore: RBRecordingSecureTokenStoring = RBRecordingKeychainTokenStore()
    nonisolated(unsafe) static var baseURLResolver: () -> URL? = { defaultBaseURL() }
    nonisolated(unsafe) static var dashboardResolver: () -> SavedDashboard? = { defaultActiveDashboard() }
    /// Phase 0 最小录音页保存的 Hermes 仪表板地址（非秘密，存 UserDefaults）。
    static let baseURLDefaultsKey = "rb.recording.baseURL.v1"

    /// 保存连接表单：规范化 baseURL（无 scheme 补 https://）并保存部署 token。
    /// token 留空表示沿用本机已保存的 token；此时地址 host/端口必须与当前地址一致，
    /// 避免把旧 token 配到另一台服务器。
    @discardableResult
    static func saveConnection(baseURL: String, sessionToken: String) -> Bool {
        guard let normalized = normalizedURL(baseURL) else { return false }
        let trimmed = sessionToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            guard hasStoredSessionToken(),
                  let current = normalizedURL(savedConnectionURLString()),
                  current.host?.lowercased() == normalized.host?.lowercased(),
                  current.port == normalized.port else { return false }
        } else {
            guard saveDeploymentSessionToken(trimmed) else { return false }
        }
        UserDefaults.standard.set(normalized.absoluteString, forKey: baseURLDefaultsKey)
        return true
    }

    /// 本机是否已有可用的部署 token（或当前 dashboard 的 session-token）。
    static func hasStoredSessionToken() -> Bool {
        if let dashboard = activeDashboard(),
           let tokens = KeychainHelper.loadNativeOAuthTokens(dashboardID: dashboard.id),
           tokens.isSessionToken,
           !tokens.accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return tokenStore.load()?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    static func clearSavedBaseURL() {
        UserDefaults.standard.removeObject(forKey: baseURLDefaultsKey)
    }

    /// 录音页连接表单预填地址：已保存地址优先，否则当前 dashboard / 旧连接。
    static func savedConnectionURLString() -> String {
        if let raw = UserDefaults.standard.string(forKey: baseURLDefaultsKey),
           let url = normalizedURL(raw) {
            return url.absoluteString
        }
        return defaultBaseURL()?.absoluteString ?? ""
    }

    /// 明文部署 token 只写 Keychain；不写 UserDefaults/日志。
    @discardableResult
    static func saveDeploymentSessionToken(_ token: String) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return tokenStore.save(trimmed)
    }

    static func clearDeploymentSessionToken() {
        tokenStore.delete()
    }

    /// 用户通过录音连接表单保存的地址（规范化为 URL）；没有保存则 nil。
    static func savedConnectionURL() -> URL? {
        guard let raw = UserDefaults.standard.string(forKey: baseURLDefaultsKey) else { return nil }
        return normalizedURL(raw)
    }

    static func loadSessionToken() -> String? {
        // 复用 Conduit 现有 session-token 登录（Keychain scoped by dashboard）：
        // 登录/轮换后立即取到新值，并同步到录音模块自己的 AfterFirstUnlock
        // 记录，供后台回调读取。没有 Conduit session-token 时再用该记录。
        if let dashboard = activeDashboard(),
           let tokens = KeychainHelper.loadNativeOAuthTokens(dashboardID: dashboard.id),
           tokens.isSessionToken {
            let token = tokens.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
            if !token.isEmpty {
                if tokenStore.load() != token {
                    _ = tokenStore.save(token)
                }
                return token
            }
        }
        if let stored = tokenStore.load()?.trimmingCharacters(in: .whitespacesAndNewlines), !stored.isEmpty {
            return stored
        }
        return nil
    }

    /// 单一凭据口径：
    /// 1) 表单保存了地址且录音模块 Keychain 有部署 token → 用这一对（地址/token 同源）；
    /// 2) 否则用当前 Conduit dashboard 的地址 + session-token；
    /// 3) 都没有则未连接。
    /// 不把“表单地址”和“dashboard token”拼成一对，避免地址与令牌来自不同服务器。
    static func loadUploadCredentials() -> UploadCredentials? {
        if let savedURL = savedConnectionURL() {
            if let token = tokenStore.load()?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
                return UploadCredentials(baseURL: savedURL, sessionToken: token)
            }
            // 保存的地址仍在但录音 Keychain token 被清（如重装/清 Keychain）：
            // 只有当前 dashboard 与保存地址同 host 时才复用 dashboard 的 session-token，
            // 不同 host 绝不混配，避免把 token 发给另一台服务器。
            if let dashboard = activeDashboard(),
               let dashboardURL = normalizedURL(dashboard.normalizedURL) ?? normalizedURL(dashboard.pendingURL),
               sameOrigin(savedURL, dashboardURL),
               let token = loadSessionToken(), !token.isEmpty {
                return UploadCredentials(baseURL: savedURL, sessionToken: token)
            }
            return nil
        }
        guard let baseURL = baseURLResolver() else { return nil }
        // baseURLResolver 有注入（测试）或生产默认；token 优先 dashboard，再录音模块记录。
        if let token = loadSessionToken(), !token.isEmpty {
            return UploadCredentials(baseURL: baseURL, sessionToken: token)
        }
        return nil
    }

    static func activeDashboard() -> SavedDashboard? {
        dashboardResolver()
    }

    static func defaultActiveDashboard() -> SavedDashboard? {
        guard let registry = SavedDashboardRegistryStore.load() else { return nil }
        if let id = registry.activeDashboardID, let dashboard = registry.dashboard(with: id) {
            return dashboard
        }
        return registry.dashboards.first
    }

    /// baseURL 取 Hermes 连接：优先当前 dashboard 的 normalizedURL，回落旧连接记录与
    /// 最近一次 dashboard 地址。不读取/不接受 receiver 地址或 token。
    static func defaultBaseURL() -> URL? {
        if let saved = savedConnectionURL() {
            return saved
        }
        if let dashboard = activeDashboard(),
           let url = normalizedURL(dashboard.normalizedURL) ?? normalizedURL(dashboard.pendingURL) {
            return url
        }
        if let connection = KeychainHelper.loadConnection(),
           let url = normalizedURL(connection.baseUrl) {
            return url
        }
        if let remembered = UserDefaults.standard.string(forKey: "conduit.dashboardURL"),
           let url = normalizedURL(remembered) {
            return url
        }
        return nil
    }

    private static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let lh = lhs.host?.lowercased(), let rh = rhs.host?.lowercased(),
              lh == rh, lhs.port == rhs.port,
              lhs.scheme?.lowercased() == rhs.scheme?.lowercased() else { return false }
        return true
    }

    private static func normalizedURL(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        let normalized = (try? ConnectionURLPolicy.normalizedBaseURL(withScheme)) ?? withScheme
        guard let url = URL(string: normalized), url.scheme?.lowercased() == "https" || url.scheme?.lowercased() == "http" else {
            return nil
        }
        return url
    }
}

/// 凭据指纹（用于判断轮换后重投；不落盘明文 token）。
enum RBRecordingCredentialFingerprint {
    static func tag(for credentials: UploadCredentials) -> String {
        // 轻量稳定指纹：不需要加密强度，只需发现 token/baseURL 变化。
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        let bytes = Array((credentials.sessionToken + "|" + credentials.baseURL.absoluteString).utf8)
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
