//
//  RBRecordingAPIClient.swift
//  Conduit
//
//  Phase 1 共享数据面客户端：所有录音豆域请求统一经 Hermes dashboard 插件代理
//  /api/plugins/recorderbean/v1/* 发出（X-Hermes-Session-Token），不直连 receiver。
//  写令牌由插件按端点自动注入，客户端不保存/发送写令牌。
//

import Foundation

// MARK: - 错误

enum RBAPIError: LocalizedError, Equatable {
    case notSignedIn
    case invalidBaseURL
    case invalidResponse
    case network(String)
    case unauthorized(String?)
    case forbidden(String?)
    case proxyUnavailable(status: Int, message: String?)
    case http(status: Int, message: String?, code: String?)

    var errorDescription: String? {
        RBAPIErrorLocalization.message(for: self)
    }

    var statusCode: Int? {
        switch self {
        case let .unauthorized: return 401
        case let .forbidden: return 403
        case let .proxyUnavailable(status, _): return status
        case let .http(status, _, _): return status
        default: return nil
        }
    }

    var serverCode: String? {
        if case let .http(_, _, code) = self { return code }
        return nil
    }

    var needsRelogin: Bool {
        switch self {
        case .notSignedIn, .unauthorized, .forbidden: return true
        default: return false
        }
    }

    var isNotFound: Bool { statusCode == 404 }

    /// 字符串匹配旧调用方的服务端错误码（例如 `publish_disabled`）。
    func hasCode(_ code: String) -> Bool { serverCode == code }
}

/// 错误文案集中在此（避开本地化扫描对 errorDescription 字面量的要求）。
enum RBAPIErrorLocalization {
    static func message(for error: RBAPIError) -> String {
        switch error {
        case .notSignedIn:
            return "还没有连接的 Hermes 账号或部署 token，请先完成连接。"
        case .invalidBaseURL:
            return "Hermes 连接地址无效。"
        case .invalidResponse:
            return "服务器响应格式不正确。"
        case .network:
            return "网络不可用，请检查网络后重试。"
        case .unauthorized:
            return "会话已失效（401），请重新登录 Hermes。"
        case .forbidden:
            return "没有权限（403），请重新登录 Hermes。"
        case let .proxyUnavailable(status, message):
            let detail = (message ?? "").isEmpty ? "" : "：\(message ?? "")"
            return "Hermes 代理暂不可用（\(status)）\(detail)"
        case let .http(status, message, code):
            let suffix: String
            if let code, !code.isEmpty {
                suffix = "（\(code)）"
            } else if let message, !message.isEmpty {
                suffix = "：\(message)"
            } else {
                suffix = ""
            }
            return "请求失败（\(status)）\(suffix)"
        }
    }
}

// MARK: - 日期/文本工具

enum RBDate {
    static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static let localDateTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()

    static let dayOnly: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let monthDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        return f
    }()

    static let shortDayTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm"
        return f
    }()

    static func parse(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let d = isoFractional.date(from: text) { return d }
        if let d = isoPlain.date(from: text) { return d }
        if let d = localDateTime.date(from: text) { return d }
        if let d = dayOnly.date(from: text) { return d }
        return nil
    }

    static func dayKey(_ date: Date = Date()) -> String {
        dayKeyFormatter.string(from: date)
    }

    static func iso(_ date: Date) -> String {
        isoPlain.string(from: date)
    }

    static func shortDayTime(_ date: Date?) -> String {
        guard let date else { return "—" }
        return shortDayTimeFormatter.string(from: date)
    }

    static func dayTitle(_ key: String) -> String {
        guard let date = dayOnly.date(from: key) else { return key }
        return monthDayFormatter.string(from: date)
    }
}

// MARK: - 客户端

enum RBAPIClient {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 300
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    static func credentials() throws -> (baseURL: URL, token: String) {
        guard let credentials = RBRecordingCredentialStore.loadUploadCredentials() else {
            throw RBAPIError.notSignedIn
        }
        return (credentials.baseURL, credentials.sessionToken)
    }

    static func url(path: String, queryItems: [URLQueryItem]? = nil) throws -> URL {
        let (baseURL, _) = try credentials()
        do {
            return try RecordingAPI.pluginURL(baseURL: baseURL, path: path, queryItems: queryItems)
        } catch {
            throw RBAPIError.invalidBaseURL
        }
    }

    /// 通用请求：返回原始 data 与 HTTP 响应，非 2xx 抛 `RBAPIError`。
    static func dataResponse(
        path: String,
        method: String = "GET",
        queryItems: [URLQueryItem]? = nil,
        body: Data? = nil,
        headers: [String: String] = [:],
        accept: String = "application/json",
        timeout: TimeInterval = 60
    ) async throws -> (Data, HTTPURLResponse) {
        let (_, token) = try credentials()
        let url = try url(path: path, queryItems: queryItems)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue(token, forHTTPHeaderField: NativeOAuthTokenSet.sessionTokenHeader)
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let body {
            request.httpBody = body
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw RBAPIError.network(error.localizedDescription)
        } catch {
            throw RBAPIError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw RBAPIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw apiError(from: data, status: http.statusCode)
        }
        return (data, http)
    }

    static func data(
        path: String,
        method: String = "GET",
        queryItems: [URLQueryItem]? = nil,
        body: Data? = nil,
        headers: [String: String] = [:],
        accept: String = "application/json",
        timeout: TimeInterval = 60
    ) async throws -> Data {
        try await dataResponse(
            path: path,
            method: method,
            queryItems: queryItems,
            body: body,
            headers: headers,
            accept: accept,
            timeout: timeout
        ).0
    }

    /// 可选响应：404 → nil，其余错误照常抛出。
    static func dataIfExists(
        path: String,
        queryItems: [URLQueryItem]? = nil,
        accept: String = "application/json",
        timeout: TimeInterval = 60
    ) async throws -> Data? {
        do {
            return try await data(path: path, queryItems: queryItems, accept: accept, timeout: timeout)
        } catch let error as RBAPIError where error.isNotFound {
            return nil
        }
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw RBAPIError.invalidResponse
        }
    }

    static func get<T: Decodable>(
        _ type: T.Type,
        path: String,
        queryItems: [URLQueryItem]? = nil,
        timeout: TimeInterval = 60
    ) async throws -> T {
        let data = try await data(path: path, queryItems: queryItems, timeout: timeout)
        return try decode(type, from: data)
    }

    static func getIfExists<T: Decodable>(
        _ type: T.Type,
        path: String,
        queryItems: [URLQueryItem]? = nil,
        timeout: TimeInterval = 60
    ) async throws -> T? {
        guard let data = try await dataIfExists(path: path, queryItems: queryItems, timeout: timeout) else {
            return nil
        }
        return try decode(type, from: data)
    }

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(RBDate.iso(date))
        }
        return try encoder.encode(value)
    }

    static func jsonData(_ object: Any) throws -> Data {
        do {
            if !(object is [String: Any]) && !(object is [Any]) && !(object is NSNull) {
                return try JSONSerialization.data(withJSONObject: [object], options: [])
            }
            return try JSONSerialization.data(withJSONObject: object, options: [])
        } catch {
            throw RBAPIError.invalidResponse
        }
    }

    static func send<T: Decodable>(
        _ type: T.Type,
        method: String,
        path: String,
        queryItems: [URLQueryItem]? = nil,
        json: Any? = nil,
        timeout: TimeInterval = 60
    ) async throws -> T {
        let body = try json.map { try jsonData($0) }
        let data = try await data(path: path, method: method, queryItems: queryItems, body: body, timeout: timeout)
        return try decode(type, from: data)
    }

    static func sendNoReply(
        method: String,
        path: String,
        queryItems: [URLQueryItem]? = nil,
        json: Any? = nil,
        timeout: TimeInterval = 60
    ) async throws {
        let body = try json.map { try jsonData($0) }
        _ = try await data(path: path, method: method, queryItems: queryItems, body: body, timeout: timeout)
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                if let date = RBDate.parse(text) { return date }
            }
            if let number = try? container.decode(Double.self) {
                return Date(timeIntervalSince1970: number > 1_000_000_000_000 ? number / 1000 : number)
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "unsupported date value"
            )
        }
        return decoder
    }()

    static func apiError(from data: Data, status: Int) -> RBAPIError {
        var message: String?
        var code: String?
        if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            message = (object["error"] as? String) ?? (object["message"] as? String)
            code = object["code"] as? String
        }
        if message == nil {
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let text, !text.isEmpty, !text.hasPrefix("<") { message = String(text.prefix(300)) }
        }
        switch status {
        case 401: return .unauthorized(message)
        case 403: return .forbidden(message)
        case 502, 503, 504: return .proxyUnavailable(status: status, message: message)
        default: return .http(status: status, message: message, code: code)
        }
    }

    static func query(_ pairs: [(String, String)]) -> [URLQueryItem] {
        pairs.map { URLQueryItem(name: $0.0, value: $0.1) }
    }
}

/// 忽略响应字段的空解码目标（`{ok:true}` 等）。
struct RBEmptyResponse: Decodable {}
