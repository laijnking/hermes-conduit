//
//  RBRecordingLibrary.swift
//  Conduit
//
//  Phase 1 第一片：录音豆录音库（服务端列表/详情/原文/整理稿/改名/永久删除），
//  全部走 Hermes dashboard 插件代理前缀；不直连 receiver。
//

import Foundation
import SwiftUI

/// GET /recordings 列表与 GET /recordings/{id} 详情共用的服务端录音模型。
/// 所有字段可选，旧/缺字段时不崩，界面逐项回退。
struct RBLibraryRecording: Decodable, Identifiable, Equatable {
    let id: String
    let localId: String?
    let fileName: String?
    let recordedAt: String?
    let durationMs: Int?
    let durationSeconds: Double?
    let status: String?
    let lastError: String?
    let summaryError: String?
    let title: String?
    let summary: String?
    let category: String?
    let tags: [String]?
    let hasNote: Bool?
    let archivedAt: String?
    let deletedAt: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let value = try c.decodeIfPresent(String.self, forKey: .id), !value.isEmpty else {
            throw DecodingError.keyNotFound(CodingKeys.id, DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "recording id missing"))
        }
        id = value
        localId = try c.decodeIfPresent(String.self, forKey: .localId)
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName)
        recordedAt = try c.decodeIfPresent(String.self, forKey: .recordedAt)
        durationMs = try c.decodeIfPresent(Int.self, forKey: .durationMs)
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        summaryError = try c.decodeIfPresent(String.self, forKey: .summaryError)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        category = try c.decodeIfPresent(String.self, forKey: .category)
        tags = try c.decodeIfPresent([String].self, forKey: .tags)
        hasNote = try c.decodeIfPresent(Bool.self, forKey: .hasNote)
        archivedAt = try c.decodeIfPresent(String.self, forKey: .archivedAt)
        deletedAt = try c.decodeIfPresent(String.self, forKey: .deletedAt)
    }

    private enum CodingKeys: String, CodingKey {
        case id, localId, fileName, recordedAt, durationMs, durationSeconds, status
        case lastError, summaryError, title, summary, category, tags, hasNote, archivedAt, deletedAt
    }

    init(
        id: String,
        localId: String? = nil,
        fileName: String? = nil,
        recordedAt: String? = nil,
        durationMs: Int? = nil,
        durationSeconds: Double? = nil,
        status: String? = nil,
        lastError: String? = nil,
        summaryError: String? = nil,
        title: String? = nil,
        summary: String? = nil,
        category: String? = nil,
        tags: [String]? = nil,
        hasNote: Bool? = nil,
        archivedAt: String? = nil,
        deletedAt: String? = nil
    ) {
        self.id = id
        self.localId = localId
        self.fileName = fileName
        self.recordedAt = recordedAt
        self.durationMs = durationMs
        self.durationSeconds = durationSeconds
        self.status = status
        self.lastError = lastError
        self.summaryError = summaryError
        self.title = title
        self.summary = summary
        self.category = category
        self.tags = tags
        self.hasNote = hasNote
        self.archivedAt = archivedAt
        self.deletedAt = deletedAt
    }

    var displayTitle: String {
        let trimmed = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名录音" : trimmed
    }

    var date: Date {
        guard let recordedAt else { return Date(timeIntervalSince1970: 0) }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: recordedAt) { return date }
        return ISO8601DateFormatter().date(from: recordedAt) ?? Date(timeIntervalSince1970: 0)
    }

    var durationText: String {
        let ms = durationMs ?? Int((durationSeconds ?? 0) * 1000)
        let total = max(0, ms) / 1000
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    var statusText: String {
        switch (status ?? "").lowercased() {
        case "uploaded": return "已上传"
        case "transcribing": return "转写中…"
        case "transcribed": return "已转写，整理中…"
        case "summarizing": return "整理中…"
        case "summarized": return "已整理"
        case "failed": return "处理失败"
        default: return status ?? "未知状态"
        }
    }

    var isProcessing: Bool {
        let s = (status ?? "").lowercased()
        return s == "uploaded" || s == "transcribing" || s == "transcribed" || s == "summarizing"
    }

    var errorText: String? {
        let text = (summaryError ?? lastError ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

struct RBRecordingListResponse: Decodable {
    let ok: Bool?
    let items: [RBLibraryRecording]?
}

private struct RBRecordingDetailResponse: Decodable {
    let ok: Bool?
    let recording: RBLibraryRecording?
}

/// 录音豆服务端数据面（经 Hermes 插件代理）。写请求由插件自动注入写令牌。
enum RBRecordingLibraryAPI {
    private static func credentials() throws -> (baseURL: URL, token: String) {
        guard let credentials = RBRecordingCredentialStore.loadUploadCredentials() else {
            throw RecordingAPIError.notSignedIn
        }
        return (credentials.baseURL, credentials.sessionToken)
    }

    private static func request(
        path: String,
        method: String = "GET",
        queryItems: [URLQueryItem]? = nil,
        body: Data? = nil,
        accept: String = "application/json",
        timeout: TimeInterval = 20
    ) async throws -> (Data, HTTPURLResponse) {
        let (baseURL, token) = try credentials()
        let url = try RecordingAPI.pluginURL(baseURL: baseURL, path: path, queryItems: queryItems)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue(token, forHTTPHeaderField: NativeOAuthTokenSet.sessionTokenHeader)
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await RecordingAPI.defaultSession.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw RecordingAPIError.network(message: error.localizedDescription)
        } catch {
            throw RecordingAPIError.network(message: error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw RecordingAPIError.invalidResponse
        }
        let message = RecordingAPI.serverMessage(from: data)
        switch http.statusCode {
        case 200..<300:
            return (data, http)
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

    /// GET /recordings?view=active|archived|trash|all
    static func list(view: String = "active") async throws -> [RBLibraryRecording] {
        let (data, _) = try await request(path: "recordings", queryItems: [URLQueryItem(name: "view", value: view)])
        guard let decoded = try? JSONDecoder().decode(RBRecordingListResponse.self, from: data) else {
            throw RecordingAPIError.invalidResponse
        }
        return decoded.items ?? []
    }

    /// GET /recordings/{id}
    static func detail(id: String) async throws -> RBLibraryRecording {
        let (data, _) = try await request(path: "recordings/\(id)")
        guard let decoded = try? JSONDecoder().decode(RBRecordingDetailResponse.self, from: data),
              let recording = decoded.recording else {
            throw RecordingAPIError.invalidResponse
        }
        return recording
    }

    /// GET /recordings/{id}/{transcript|note}；404 表示还没产出，返回 nil。
    static func text(id: String, kind: String) async throws -> String? {
        let (baseURL, token) = try credentials()
        let url = try RecordingAPI.pluginURL(baseURL: baseURL, path: "recordings/\(id)/\(kind)")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Accept")
        request.setValue(token, forHTTPHeaderField: NativeOAuthTokenSet.sessionTokenHeader)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await RecordingAPI.defaultSession.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw RecordingAPIError.network(message: error.localizedDescription)
        } catch {
            throw RecordingAPIError.network(message: error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw RecordingAPIError.invalidResponse
        }
        if http.statusCode == 404 { return nil }
        let message = RecordingAPI.serverMessage(from: data)
        switch http.statusCode {
        case 200..<300:
            return String(data: data, encoding: .utf8)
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

    /// PATCH /recordings/{id} {"title": ...} -> 更新后的详情。
    static func updateTitle(id: String, title: String) async throws -> RBLibraryRecording {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw RecordingAPIError.http(status: 400, message: "title required")
        }
        let body = try JSONSerialization.data(withJSONObject: ["title": trimmed])
        let (data, _) = try await request(path: "recordings/\(id)", method: "PATCH", body: body)
        guard let decoded = try? JSONDecoder().decode(RBRecordingDetailResponse.self, from: data),
              let recording = decoded.recording else {
            throw RecordingAPIError.invalidResponse
        }
        return recording
    }

    /// DELETE /recordings/{id}?permanent=1（永久删除 meta/out/audio）。
    static func delete(id: String, permanent: Bool) async throws {
        var items: [URLQueryItem] = []
        if permanent { items.append(URLQueryItem(name: "permanent", value: "1")) }
        _ = try await request(path: "recordings/\(id)", method: "DELETE", queryItems: items.isEmpty ? nil : items)
    }

    /// 经代理播放音频所需的 URL 与请求头（AVURLAssetHTTPHeaderFieldsKey）。
    static func audioRequest(id: String) throws -> (url: URL, headers: [String: String]) {
        let (baseURL, token) = try credentials()
        let url = try RecordingAPI.pluginURL(baseURL: baseURL, path: "recordings/\(id)/audio")
        return (url, [NativeOAuthTokenSet.sessionTokenHeader: token])
    }
}

/// 录音库的共享刷新状态：录音 tab 最近录音入口、全部录音列表与详情共用。
@MainActor
final class RBRecordingLibraryStore: ObservableObject {
    static let shared = RBRecordingLibraryStore()
    @Published private(set) var recordings: [RBLibraryRecording] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            recordings = try await RBRecordingLibraryAPI.list(view: "active")
            errorMessage = nil
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func replace(_ recording: RBLibraryRecording) {
        if let index = recordings.firstIndex(where: { $0.id == recording.id }) {
            recordings[index] = recording
        } else {
            recordings.insert(recording, at: 0)
        }
    }

    func remove(id: String) {
        recordings.removeAll { $0.id == id }
    }
}
