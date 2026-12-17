//
//  RBRecordingLibrary.swift
//  Conduit
//
//  Phase 1 录音豆录音库：服务端列表/详情/原文/整理稿/分段/编辑/重转写/推送/
//  永久删除，全部经 Hermes dashboard 插件代理前缀；不直连 receiver。
//  所有字段可选，旧/缺字段时不崩，界面逐项回退。
//

import Foundation
import SwiftUI

// MARK: - 服务端状态/发布投影

struct RBRecordingStatusView: Decodable, Equatable {
    let stage: String?
    let label: String?
    let detail: String?
    let technical: String?
    let degraded: Bool?
    let suppressedReason: String?
    let suppressedLabel: String?
    let queued: Bool?
    let queuePosition: Int?
    let retryable: Bool?
    let repairable: Bool?
    let archived: Bool?
}

struct RBRecordingPublishView: Decodable, Equatable {
    let status: String?
    let label: String?
    let detail: String?
    let hint: String?
    let at: String?
    let nextRetryAt: String?
    let privacy: String?
    let scope: String?
}

// MARK: - 列表/详情复用模型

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
    let chars: Int?
    let summaryFile: String?
    let failureReason: String?
    let failureDetail: String?
    let repairable: Bool?
    let hasSegments: Bool?
    let hasSummary: Bool?
    let template: String?
    let templateName: String?
    let speakerCount: Int?
    let provisional: Bool?
    let privacy: String?
    let statusView: RBRecordingStatusView?
    let publishView: RBRecordingPublishView?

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
        chars = try c.decodeIfPresent(Int.self, forKey: .chars)
        summaryFile = try c.decodeIfPresent(String.self, forKey: .summaryFile)
        failureReason = try c.decodeIfPresent(String.self, forKey: .failureReason)
        failureDetail = try c.decodeIfPresent(String.self, forKey: .failureDetail)
        repairable = try c.decodeIfPresent(Bool.self, forKey: .repairable)
        hasSegments = try c.decodeIfPresent(Bool.self, forKey: .hasSegments)
        hasSummary = try c.decodeIfPresent(Bool.self, forKey: .hasSummary)
        template = try c.decodeIfPresent(String.self, forKey: .template)
        templateName = try c.decodeIfPresent(String.self, forKey: .templateName)
        speakerCount = try c.decodeIfPresent(Int.self, forKey: .speakerCount)
        provisional = try c.decodeIfPresent(Bool.self, forKey: .provisional)
        privacy = try c.decodeIfPresent(String.self, forKey: .privacy)
        statusView = try c.decodeIfPresent(RBRecordingStatusView.self, forKey: .statusView)
        publishView = try c.decodeIfPresent(RBRecordingPublishView.self, forKey: .publishView)
    }

    private enum CodingKeys: String, CodingKey {
        case id, localId, fileName, recordedAt, durationMs, durationSeconds, status
        case lastError, summaryError, title, summary, category, tags, hasNote, archivedAt, deletedAt
        case chars, summaryFile, failureReason, failureDetail, repairable
        case hasSegments, hasSummary, template, templateName, speakerCount, provisional, privacy
        case statusView, publishView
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
        deletedAt: String? = nil,
        chars: Int? = nil,
        summaryFile: String? = nil,
        failureReason: String? = nil,
        failureDetail: String? = nil,
        repairable: Bool? = nil,
        hasSegments: Bool? = nil,
        hasSummary: Bool? = nil,
        template: String? = nil,
        templateName: String? = nil,
        speakerCount: Int? = nil,
        provisional: Bool? = nil,
        privacy: String? = nil,
        statusView: RBRecordingStatusView? = nil,
        publishView: RBRecordingPublishView? = nil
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
        self.chars = chars
        self.summaryFile = summaryFile
        self.failureReason = failureReason
        self.failureDetail = failureDetail
        self.repairable = repairable
        self.hasSegments = hasSegments
        self.hasSummary = hasSummary
        self.template = template
        self.templateName = templateName
        self.speakerCount = speakerCount
        self.provisional = provisional
        self.privacy = privacy
        self.statusView = statusView
        self.publishView = publishView
    }

    var displayTitle: String {
        let trimmed = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? RBRecordingText.untitled : trimmed
    }

    var date: Date {
        RBDate.parse(recordedAt) ?? Date(timeIntervalSince1970: 0)
    }

    var durationText: String {
        let ms = durationMs ?? Int((durationSeconds ?? 0) * 1000)
        let total = max(0, ms) / 1000
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// 状态文案（不命名 statusText/statusLabel/displayName，避免本地化扫描要求目录键）。
    var statusName: String {
        RBRecordingText.statusName(status)
    }

    var isProcessing: Bool {
        let s = (status ?? "").lowercased()
        return s == "uploaded" || s == "transcribing" || s == "transcribed" || s == "summarizing"
    }

    var isArchived: Bool { archivedAt?.isEmpty == false }
    var isDeleted: Bool { deletedAt?.isEmpty == false }

    var errorText: String? {
        let text = (failureDetail ?? summaryError ?? lastError ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    var isSummarized: Bool {
        let s = (status ?? "").lowercased()
        return s == "summarized" && hasNote == true
    }

    var statusStage: String {
        if let stage = statusView?.stage, !stage.isEmpty { return stage }
        return (status ?? "").lowercased()
    }
}

/// 集中文案（固定中文，走 verbatim/String 显示，不触发 String Catalog 扫描）。
enum RBRecordingText {
    static let untitled = "未命名录音"
    static let unknownStatus = "未知状态"

    static func statusName(_ raw: String?) -> String {
        switch (raw ?? "").lowercased() {
        case "uploaded": return "已上传"
        case "transcribing": return "转写中…"
        case "transcribed": return "已转写，整理中…"
        case "summarizing": return "整理中…"
        case "summarized": return "已整理"
        case "failed": return "处理失败"
        default: return (raw ?? "").isEmpty ? unknownStatus : (raw ?? unknownStatus)
        }
    }

    static func privacyName(_ raw: String?) -> String {
        switch (raw ?? "").lowercased() {
        case "normal": return "普通"
        case "secret": return "机密"
        case "private": return "私密"
        default: return raw ?? "私密"
        }
    }
}

struct RBRecordingListResponse: Decodable {
    let ok: Bool?
    let items: [RBLibraryRecording]?
}

struct RBRecordingDetailResponse: Decodable {
    let ok: Bool?
    let recording: RBLibraryRecording?
}

struct RBCategoryItem: Decodable, Identifiable, Equatable {
    let name: String
    let count: Int?
    var id: String { name }
}

struct RBCategoriesResponse: Decodable {
    let ok: Bool?
    let items: [RBCategoryItem]?
    let classified: Int?
    let unclassified: Int?
}

struct RBRepairOutcome: Decodable, Equatable {
    let ok: Bool?
    let repaired: Bool?
    let jobId: String?
    let error: String?
    let failureReason: String?
}

struct RBJobStartResponse: Decodable {
    let ok: Bool?
    let jobId: String?
}

struct RBJobStatusResponse: Decodable {
    let ok: Bool?
    let jobId: String?
    let state: String?
    let error: String?
}

// MARK: - API

/// 录音豆服务端数据面（经 Hermes 插件代理）。写请求由插件自动注入写令牌。
enum RBRecordingLibraryAPI {
    static func list(view: String = "active") async throws -> [RBLibraryRecording] {
        let response = try await RBAPIClient.get(
            RBRecordingListResponse.self,
            path: "recordings",
            queryItems: [URLQueryItem(name: "view", value: view)]
        )
        return response.items ?? []
    }

    static func detail(id: String) async throws -> RBLibraryRecording {
        let response = try await RBAPIClient.get(RBRecordingDetailResponse.self, path: "recordings/\(id)")
        guard let recording = response.recording else { throw RBAPIError.invalidResponse }
        return recording
    }

    /// GET /recordings/{id}/{transcript|note}；404 表示还没产出，返回 nil。
    static func text(id: String, kind: String) async throws -> String? {
        guard let data = try await RBAPIClient.dataIfExists(
            path: "recordings/\(id)/\(kind)",
            accept: "text/plain; charset=utf-8"
        ) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// GET /recordings/{id}/segments；404 返回 nil。
    static func segmentsData(id: String) async throws -> Data? {
        try await RBAPIClient.dataIfExists(path: "recordings/\(id)/segments")
    }

    /// GET /recordings/{id}/summary；404 返回 nil。
    static func summaryData(id: String) async throws -> Data? {
        try await RBAPIClient.dataIfExists(path: "recordings/\(id)/summary")
    }

    /// PATCH /recordings/{id}，字段按服务端白名单与语义：带 tags 时同时发 category；
    /// 只改 title/privacy/archived/deleted/reclassify 时不发 category。
    static func update(
        id: String,
        title: String? = nil,
        category: String? = nil,
        tags: [String]? = nil,
        privacy: String? = nil,
        archived: Bool? = nil,
        deleted: Bool? = nil,
        reclassify: Bool? = nil
    ) async throws -> RBLibraryRecording {
        var payload: [String: Any] = [:]
        if let title {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw RBAPIError.http(status: 400, message: "title required", code: "title_required")
            }
            payload["title"] = trimmed
        }
        if let category {
            payload["category"] = category
            if let tags { payload["tags"] = tags }
        } else if tags != nil {
            // 服务端要求：只带 tags 不带 category 回 400 category required。
            throw RBAPIError.http(status: 400, message: "category required", code: "category_required")
        }
        if let privacy { payload["privacy"] = privacy }
        if let archived { payload["archived"] = archived }
        if let deleted { payload["deleted"] = deleted }
        if let reclassify { payload["reclassify"] = reclassify }
        if payload.isEmpty {
            throw RBAPIError.http(status: 400, message: "category required", code: "category_required")
        }
        let response = try await RBAPIClient.send(
            RBRecordingDetailResponse.self,
            method: "PATCH",
            path: "recordings/\(id)",
            json: payload
        )
        guard let recording = response.recording else { throw RBAPIError.invalidResponse }
        return recording
    }

    /// PATCH /recordings/{id} {"title": ...} -> 更新后的详情。
    static func updateTitle(id: String, title: String) async throws -> RBLibraryRecording {
        try await update(id: id, title: title)
    }

    /// 分类+标签编辑：始终同时发送 category 与 tags。
    static func updateCategoryAndTags(id: String, category: String, tags: [String]) async throws -> RBLibraryRecording {
        try await update(id: id, category: category, tags: tags)
    }

    static func updatePrivacy(id: String, privacy: String) async throws -> RBLibraryRecording {
        try await update(id: id, privacy: privacy)
    }

    static func setArchived(id: String, archived: Bool) async throws -> RBLibraryRecording {
        try await update(id: id, archived: archived)
    }

    static func softDelete(id: String) async throws -> RBLibraryRecording {
        try await update(id: id, deleted: true)
    }

    static func restore(id: String) async throws -> RBLibraryRecording {
        try await update(id: id, deleted: false)
    }

    /// PATCH /recordings/{id} {"reclassify":true}：服务端成功体是 `{ok,reclassify:true}`
    /// （不含 recording），所以不等同于普通 PATCH；需要新数据时再拉 detail。
    static func reclassify(id: String) async throws {
        try await RBAPIClient.sendNoReply(
            method: "PATCH",
            path: "recordings/\(id)",
            json: ["reclassify": true]
        )
    }

    static func categories(view: String = "active") async throws -> RBCategoriesResponse {
        try await RBAPIClient.get(
            RBCategoriesResponse.self,
            path: "categories",
            queryItems: [URLQueryItem(name: "view", value: view)]
        )
    }

    static func transcribe(id: String, engine: String? = nil) async throws -> String? {
        let payload: [String: Any]? = engine.map { ["engine": $0] }
        let response = try await RBAPIClient.send(
            RBJobStartResponse.self,
            method: "POST",
            path: "recordings/\(id)/transcribe",
            json: payload
        )
        return response.jobId
    }

    static func summarize(id: String, template: String? = nil) async throws -> String? {
        let payload: [String: Any]? = template.map { ["template": $0] }
        let response = try await RBAPIClient.send(
            RBJobStartResponse.self,
            method: "POST",
            path: "recordings/\(id)/summarize",
            json: payload
        )
        return response.jobId
    }

    static func repair(id: String) async throws -> RBRepairOutcome {
        try await RBAPIClient.send(RBRepairOutcome.self, method: "POST", path: "recordings/\(id)/repair", json: nil)
    }

    /// POST /recordings/{id}/publish；返回更新后的 publishView（可能为 nil）。
    static func publish(id: String) async throws -> RBRecordingPublishView? {
        let response = try await RBAPIClient.send(
            RBRecordingPublishResponse.self,
            method: "POST",
            path: "recordings/\(id)/publish",
            json: nil
        )
        return response.publishView
    }

    /// DELETE /recordings/{id}?permanent=1（永久删除 meta/out/audio）。
    static func delete(id: String, permanent: Bool) async throws {
        var items: [URLQueryItem] = []
        if permanent { items.append(URLQueryItem(name: "permanent", value: "1")) }
        _ = try await RBAPIClient.data(
            path: "recordings/\(id)",
            method: "DELETE",
            queryItems: items.isEmpty ? nil : items
        )
    }

    /// 经代理播放音频所需的 URL 与请求头（AVURLAssetHTTPHeaderFieldsKey）。
    static func audioRequest(id: String) throws -> (url: URL, headers: [String: String]) {
        let (baseURL, token) = try RBAPIClient.credentials()
        let url = try RBAPIClient.url(path: "recordings/\(id)/audio")
        return (url, [NativeOAuthTokenSet.sessionTokenHeader: token])
    }
}

private struct RBRecordingPublishResponse: Decodable {
    let ok: Bool?
    let queued: Bool?
    let publishView: RBRecordingPublishView?
}

/// 录音库的共享刷新状态：录音 tab 最近录音入口、全部录音列表与详情共用。
@MainActor
final class RBRecordingLibraryStore: ObservableObject {
    static let shared = RBRecordingLibraryStore()
    @Published private(set) var recordings: [RBLibraryRecording] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    func refresh(view: String = "active") async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            recordings = try await RBRecordingLibraryAPI.list(view: view)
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

    func recording(id: String) -> RBLibraryRecording? {
        recordings.first { $0.id == id }
    }
}
