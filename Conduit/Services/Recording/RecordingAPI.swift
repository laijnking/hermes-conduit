//
//  RecordingAPI.swift
//  Conduit
//
// Phase 0 录音传输层：新 App 不直连 receiver，只走 Hermes dashboard 的
// recorderbean 插件通用前缀 /api/plugins/recorderbean/v1/...，请求显式带
// X-Hermes-Session-Token（部署 token 存 Keychain，kSecAttrAccessibleAfterFirstUnlock）。
// 上传 multipart 字段与旧 receiver 契约一致（file + meta），按文件体上传并保留
// 精确 Content-Length。
//

import Foundation

// MARK: - Upload payloads

/// POST /api/plugins/recorderbean/v1/recordings 的 meta 字段（字段名与 Mac 端约定一致，禁止改动）。
struct UploadMeta: Codable, Equatable {
    let localId: String
    let recordedAt: String
    let durationMs: Int
    let deviceName: String
    let appVersion: String
    /// 可选以保持旧请求兼容；值为由客户端生成的小写 UUID。
    let conversationId: String?

    init(recording: Recording) {
        self.localId = recording.localId.uuidString.lowercased()
        self.recordedAt = RecordingAPI.iso8601String(from: recording.recordedAt)
        self.durationMs = recording.durationMs
        self.deviceName = recording.deviceName ?? RecordingAPI.deviceName
        self.appVersion = recording.appVersion ?? RecordingAPI.appVersion
        self.conversationId = recording.conversationId
    }

    init(
        localId: String,
        recordedAt: String,
        durationMs: Int,
        deviceName: String,
        appVersion: String,
        conversationId: String?
    ) {
        self.localId = localId
        self.recordedAt = recordedAt
        self.durationMs = durationMs
        self.deviceName = deviceName
        self.appVersion = appVersion
        self.conversationId = conversationId
    }
}

struct UploadResponse: Decodable, Equatable {
    let id: String
    let status: String
}

struct HealthInfo: Equatable {
    let ok: Bool
    let version: String?
}

private struct HealthResponse: Decodable {
    let ok: Bool?
    let version: String?
}

// MARK: - Errors

enum RecordingAPIError: LocalizedError, Equatable {
    case notSignedIn
    case invalidBaseURL
    case cannotReadFile
    case invalidResponse
    case healthNotOK
    case unauthorized(message: String?)
    case forbidden(message: String?)
    case proxyUnavailable(status: Int, message: String?)
    case http(status: Int, message: String?)
    case network(message: String)

    var errorDescription: String? {
        RecordingAPILocalization.message(for: self)
    }

    /// 401/403/无会话：需要重新登录，队列保留。
    var needsRelogin: Bool {
        switch self {
        case .notSignedIn, .unauthorized, .forbidden: return true
        default: return false
        }
    }

    var isProxyUnavailable: Bool {
        if case .proxyUnavailable = self { return true }
        return false
    }
}

/// 错误与状态文案集中在此。
enum RecordingAPILocalization {
    static func message(for error: RecordingAPIError) -> String {
        switch error {
        case .notSignedIn:
            return RBRecordingLocalization.notSignedIn
        case .invalidBaseURL:
            return "Hermes 连接地址无效。"
        case .cannotReadFile:
            return "无法读取录音文件。"
        case .invalidResponse:
            return "服务器响应格式不正确。"
        case .healthNotOK:
            return "Hermes 代理健康检查未通过。"
        case .unauthorized:
            return RBRecordingLocalization.needsRelogin
        case .forbidden:
            return "没有权限访问录音代理，请重新登录 Hermes。"
        case let .proxyUnavailable(status, _):
            return "Hermes 代理暂不可用（\(status)）；\(RBRecordingLocalization.proxyUnavailable)"
        case let .http(status, message):
            return describeHTTPFailure(status: status, message: message)
        case .network:
            return RBRecordingLocalization.offline
        }
    }

    static func describeHTTPFailure(status: Int, message: String?) -> String {
        switch status {
        case 400:
            return "请求无效（400）" + suffix(message)
        case 401:
            return "会话已失效（401），请重新登录 Hermes。"
        case 403:
            return "没有权限（403），请重新登录 Hermes。"
        case 408:
            return "请求超时（408），稍后自动重试。"
        case 413:
            return "文件太大（413）。"
        case 415:
            return "不支持的媒体类型（415）。"
        case 429:
            return "请求过于频繁（429），稍后自动重试。"
        case 502, 503, 504:
            return "Hermes 代理暂不可用（\(status)），稍后自动重试。"
        default:
            if (500..<600).contains(status) {
                return "服务器暂时不可用（\(status)），稍后自动重试。"
            }
            return "服务器返回 \(status)" + suffix(message)
        }
    }

    private static func suffix(_ message: String?) -> String {
        guard let message, !message.isEmpty else { return "" }
        return "：\(message)"
    }
}

// MARK: - API

enum RecordingAPI {
    /// Hermes dashboard 插件通用代理前缀（只走这一个前缀）。
    static let proxyPathPrefix = "/api/plugins/recorderbean/v1"
    static let deviceName = "iPhone"

    static var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.1.0"
    }

    static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 300
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    /// ISO8601（带时区），例如 2026-11-17T11:40:14+08:00。
    static func iso8601String(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone.current
        return formatter.string(from: date)
    }

    /// 构造 {baseURL}/api/plugins/recorderbean/v1/{path}。拒绝绝对路径与路径穿越。
    static func pluginURL(baseURL: URL, path: String, queryItems: [URLQueryItem]? = nil) throws -> URL {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let segments = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !trimmed.isEmpty,
              !path.hasPrefix("/"),
              !path.contains("\\"),
              !path.contains("://"),
              !segments.contains(".."),
              !segments.contains(where: { $0.isEmpty }) else {
            throw RecordingAPIError.invalidBaseURL
        }
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw RecordingAPIError.invalidBaseURL
        }
        let basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let prefix = proxyPathPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.path = "/" + [basePath, prefix, trimmed].filter { !$0.isEmpty }.joined(separator: "/")
        components.queryItems = queryItems
        components.fragment = nil
        guard let url = components.url else { throw RecordingAPIError.invalidBaseURL }
        return url
    }

    // MARK: Health

    /// GET {baseURL}/api/plugins/recorderbean/v1/health，200 且 ok==true 视为通过。
    static func health(
        baseURL: URL,
        sessionToken: String,
        session: URLSession = defaultSession
    ) async throws -> HealthInfo {
        let token = sessionToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw RecordingAPIError.notSignedIn }
        let url = try pluginURL(baseURL: baseURL, path: "health")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(token, forHTTPHeaderField: NativeOAuthTokenSet.sessionTokenHeader)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw RecordingAPIError.network(message: error.localizedDescription)
        } catch {
            throw RecordingAPIError.network(message: error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw RecordingAPIError.invalidResponse
        }
        let message = serverMessage(from: data)
        switch http.statusCode {
        case 200..<300:
            guard let decoded = try? JSONDecoder().decode(HealthResponse.self, from: data) else {
                throw RecordingAPIError.invalidResponse
            }
            guard decoded.ok == true else { throw RecordingAPIError.healthNotOK }
            return HealthInfo(ok: true, version: decoded.version)
        case 401:
            throw RecordingAPIError.unauthorized(message: message)
        case 403:
            throw RecordingAPIError.forbidden(message: message)
        case 502, 503, 504:
            throw RecordingAPIError.proxyUnavailable(status: http.statusCode, message: message)
        default:
            throw RecordingAPIError.http(status: http.statusCode, message: message)
        }
    }

    // MARK: Upload

    /// 为后台上传准备请求：multipart 文件体写成临时文件（后台会话只支持文件体），
    /// 头带 X-Hermes-Session-Token，并显式保留与请求体字节数一致的 Content-Length。
    static func makeBackgroundUploadRequest(
        fileURL: URL,
        fileName: String,
        meta: UploadMeta,
        baseURL: URL,
        sessionToken: String,
        bodyFileURL: URL
    ) throws -> URLRequest {
        let token = sessionToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw RecordingAPIError.notSignedIn }
        let metaData: Data
        do {
            metaData = try JSONEncoder().encode(meta)
        } catch {
            throw RecordingAPIError.invalidResponse
        }

        let boundary = "----RecorderBeanBoundary\(UUID().uuidString)"
        do {
            try writeMultipartFile(
                boundary: boundary,
                fileURL: fileURL,
                fileName: fileName,
                metaData: metaData,
                destination: bodyFileURL
            )
        } catch {
            throw RecordingAPIError.cannotReadFile
        }
        let bodySize: Int? = {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: bodyFileURL.path),
                  let number = attributes[.size] as? NSNumber else { return nil }
            return number.intValue
        }()

        let url = try pluginURL(baseURL: baseURL, path: "recordings")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(
            "multipart/form-data; boundary=\(boundary)",
            forHTTPHeaderField: "Content-Type"
        )
        request.setValue(token, forHTTPHeaderField: NativeOAuthTokenSet.sessionTokenHeader)
        if let bodySize, bodySize > 0 {
            request.setValue(String(bodySize), forHTTPHeaderField: "Content-Length")
        }
        return request
    }

    /// 分块写 multipart 请求体：file 段 + meta 段，字段与顺序保持不变。
    static func writeMultipartFile(
        boundary: String,
        fileURL: URL,
        fileName: String,
        metaData: Data,
        destination: URL
    ) throws {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: destination)
        guard fileManager.createFile(atPath: destination.path, contents: nil) else {
            throw RecordingAPIError.cannotReadFile
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }

        let crlf = "\r\n"
        let uploadName = (fileName as NSString).lastPathComponent
        let contentType = audioContentType(for: fileURL)
        func write(_ string: String) throws {
            try output.write(contentsOf: Data(string.utf8))
        }
        try write("--\(boundary)\(crlf)")
        try write("Content-Disposition: form-data; name=\"file\"; filename=\"\(uploadName)\"\(crlf)")
        try write("Content-Type: \(contentType)\(crlf)")
        try write(crlf)

        let input = try FileHandle(forReadingFrom: fileURL)
        defer { try? input.close() }
        while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
            try output.write(contentsOf: chunk)
        }

        try write(crlf)
        try write("--\(boundary)\(crlf)")
        try write("Content-Disposition: form-data; name=\"meta\"\(crlf)")
        try write("Content-Type: application/json\(crlf)")
        try write(crlf)
        try output.write(contentsOf: metaData)
        try write(crlf)
        try write("--\(boundary)--\(crlf)")
    }

    /// 上传文件按扩展名给 Content-Type。
    static func audioContentType(for fileURL: URL) -> String {
        switch fileURL.pathExtension.lowercased() {
        case "ogg", "opus": return "audio/ogg"
        case "wav": return "audio/wav"
        case "mp4", "m4a", "aac": return "audio/mp4"
        default: return "application/octet-stream"
        }
    }

    // MARK: Failure classification

    /// HTTP 状态码分类：401/403 需重新登录；网络/5xx/代理不可用等瞬时失败保留 pending；
    /// 400/413/415 等 4xx 永久失败只标失败、不删本地音频。
    static func classifyFailure(status: Int) -> UploadFailureKind {
        switch status {
        case 401, 403:
            return .needsLogin
        case 408, 425, 429, 500...599:
            return .transient
        case 400..<500:
            return .permanent
        default:
            return .transient
        }
    }

    static func isProxyUnavailable(status: Int) -> Bool {
        (502...504).contains(status)
    }

    static func classify(error: Error) -> UploadFailureKind {
        if let apiError = error as? RecordingAPIError {
            switch apiError {
            case .notSignedIn, .unauthorized, .forbidden:
                return .needsLogin
            case .proxyUnavailable, .network:
                return .transient
            case let .http(status, _):
                return classifyFailure(status: status)
            case .invalidBaseURL:
                return .needsLogin
            case .cannotReadFile, .invalidResponse, .healthNotOK:
                return .transient
            }
        }
        if error is URLError { return .transient }
        if error is CancellationError { return .transient }
        return .transient
    }

    static func serverMessage(from data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            for key in ["detail", "error", "message"] {
                if let value = object[key] as? String, !value.isEmpty {
                    return value
                }
            }
        }
        if let text = String(data: data, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && trimmed.count <= 200 {
                return trimmed
            }
        }
        return nil
    }
}
