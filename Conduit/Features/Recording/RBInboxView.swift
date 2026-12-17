//
//  RBInboxView.swift
//  Conduit
//
//  屏 03 收件箱：GET notifications（since/limit/kind/channel/unread），
//  通道/已读/相关筛选、下拉刷新、按 since/nextSince/hasMore 翻页、
//  单条已读/未读、批量已读/全部已读、多选批量模式、故障通道醒目样式。
//

import Foundation
import SwiftUI

enum RBInboxStrings {
    static let screenTitle = "收件箱"
    static let filterAll = "全部"
    static let filterMessage = "消息"
    static let filterRecording = "录音"
    static let filterFault = "故障"
    static let readAll = "全部"
    static let readUnread = "未读"
    static let readRead = "已读"
    static let kindRelevant = "相关"
    static let kindAll = "全部"
    static let searchPrompt = "搜索标题、摘要或来源"
    static let refresh = "刷新"
    static let batchEnter = "多选"
    static let batchExit = "完成"
    static let batchSelectAll = "全选"
    static let batchMarkRead = "标为已读"
    static let batchMarkUnread = "标为未读"
    static let markAllRead = "全部已读"
    static let clearFault = "清除故障"
    static let retry = "重试"
    static let loadingTitle = "正在取收件箱…"
    static let loadingMessage = "从 Mac 上取最近的提醒。"
    static let errorTitle = "收件箱没取到"
    static let emptyTitle = "还没有消息"
    static let emptyHint = "第一段录音会创建会话，Hermes 的回复也会出现在这里。"
    static let emptyFilteredTitle = "当前筛选下没有消息"
    static let emptyFilteredHint = "换个类型或去掉「只看未读」。"
    static let emptyFaultTitle = "没有故障提醒"
    static let emptyFaultHint = "备份陈旧、重签失败这类运维告警会出现在这里。"
    static let emptySearchTitle = "没有匹配的消息"
    static let emptySearchHint = "搜索会检查标题、摘要与来源。"
    static let resetFilters = "重置筛选"
    static let clearSearch = "清除搜索"
    static let refreshInbox = "刷新收件箱"
    static let faultChannelNote = "故障通道固定显示全部"
    static let selectedPrefix = "已选"
    static let countSuffix = "条"
    static let unreadPrefix = "未读"
    static let unreadBadge = "未读"
    static let readBadge = "已读"
    static let faultBadge = "故障"
    static let recordingBadge = "录音整理"
    static let taskBadge = "任务"
    static let syncErrorPrefix = "已读状态没同步到 Mac："
    static let markRead = "标为已读"
    static let markUnread = "标为未读"
    static let privacySecretLabel = "机密"
    static let privacyPrivateLabel = "私密"
    static let untitledNotification = "无标题通知"
    static let fallbackNotification = "通知"
}

enum RBInboxChannel: String, CaseIterable, Identifiable, Hashable {
    case all
    case message
    case recording
    case fault

    var id: String { rawValue }

    var filterTitle: String {
        switch self {
        case .all: return RBInboxStrings.filterAll
        case .message: return RBInboxStrings.filterMessage
        case .recording: return RBInboxStrings.filterRecording
        case .fault: return RBInboxStrings.filterFault
        }
    }
}

enum RBInboxReadFilter: String, CaseIterable, Identifiable, Hashable {
    case all
    case unread
    case read

    var id: String { rawValue }

    var filterTitle: String {
        switch self {
        case .all: return RBInboxStrings.readAll
        case .unread: return RBInboxStrings.readUnread
        case .read: return RBInboxStrings.readRead
        }
    }
}

enum RBInboxKindFilter: String, CaseIterable, Identifiable, Hashable {
    case relevant
    case all

    var id: String { rawValue }

    var filterTitle: String {
        switch self {
        case .relevant: return RBInboxStrings.kindRelevant
        case .all: return RBInboxStrings.kindAll
        }
    }
}

// MARK: - 展示辅助

enum RBInboxTime {
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    static func relative(_ raw: String?) -> String {
        guard let date = RBDate.parse(raw) else { return "未知时间" }
        let delta = Date().timeIntervalSince(date)
        if delta < 60 { return "刚刚" }
        if delta < 3600 { return "\(max(1, Int(delta / 60))) 分钟前" }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return RBDate.clockFormatter.string(from: date) }
        if calendar.isDateInYesterday(date) { return "昨天 " + RBDate.clockFormatter.string(from: date) }
        return dayFormatter.string(from: date)
    }

    static func sourceName(_ raw: String?) -> String {
        switch (raw ?? "").lowercased() {
        case "recording": return "录音整理"
        case "hermes": return "Hermes"
        case "api": return "接口"
        case "ops": return "运维"
        case "": return "消息"
        default: return raw ?? "消息"
        }
    }

    static func kindName(_ raw: String?) -> String {
        switch (raw ?? "").lowercased() {
        case "recording": return "录音"
        case "fault": return "故障"
        case "message": return "消息"
        case "": return "消息"
        default: return raw ?? "消息"
        }
    }

    static func privacyName(_ raw: String?) -> String? {
        switch (raw ?? "").lowercased() {
        case "secret": return RBInboxStrings.privacySecretLabel
        case "private": return RBInboxStrings.privacyPrivateLabel
        case "normal": return nil
        default:
            let text = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
    }

    static func absolute(_ raw: String?) -> String {
        guard let date = RBDate.parse(raw) else { return raw ?? "—" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

// MARK: - 模型

struct RBInboxItem: Decodable, Identifiable, Equatable, Hashable {
    let seq: Int
    let title: String?
    let summary: String?
    let createdAt: String?
    let source: String?
    let kind: String?
    let channel: String?
    var read: Bool?
    var unread: Bool?
    let recId: String?
    let taskId: String?
    let ideaId: String?
    let dailyDate: String?
    let conversationId: String?
    let privacy: String?

    var id: Int { seq }

    init(
        seq: Int,
        title: String? = nil,
        summary: String? = nil,
        createdAt: String? = nil,
        source: String? = nil,
        kind: String? = nil,
        channel: String? = nil,
        read: Bool? = nil,
        unread: Bool? = nil,
        recId: String? = nil,
        taskId: String? = nil,
        ideaId: String? = nil,
        dailyDate: String? = nil,
        conversationId: String? = nil,
        privacy: String? = nil
    ) {
        self.seq = seq
        self.title = title
        self.summary = summary
        self.createdAt = createdAt
        self.source = source
        self.kind = kind
        self.channel = channel
        self.read = read
        self.unread = unread
        self.recId = recId
        self.taskId = taskId
        self.ideaId = ideaId
        self.dailyDate = dailyDate
        self.conversationId = conversationId
        self.privacy = privacy
    }

    private enum CodingKeys: String, CodingKey {
        case seq, title, summary, createdAt, source, kind, channel, read, unread
        case recId, taskId, ideaId, dailyDate, conversationId, privacy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try? c.decodeIfPresent(Int.self, forKey: .seq) {
            seq = value
        } else if let text = try? c.decodeIfPresent(String.self, forKey: .seq),
                  let value = Int(text) {
            seq = value
        } else {
            seq = 0
        }
        title = Self.string(c, .title)
        summary = Self.string(c, .summary)
        createdAt = Self.string(c, .createdAt)
        source = Self.string(c, .source)
        kind = Self.string(c, .kind)
        channel = Self.string(c, .channel)
        read = Self.bool(c, .read)
        unread = Self.bool(c, .unread)
        recId = Self.string(c, .recId)
        taskId = Self.string(c, .taskId)
        ideaId = Self.string(c, .ideaId)
        dailyDate = Self.string(c, .dailyDate)
        conversationId = Self.string(c, .conversationId)
        privacy = Self.string(c, .privacy)
    }

    private static func string(
        _ c: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> String? {
        if let value = try? c.decodeIfPresent(String.self, forKey: key) { return value }
        if let value = try? c.decodeIfPresent(Int.self, forKey: key) { return String(value) }
        if let value = try? c.decodeIfPresent(Double.self, forKey: key) { return String(value) }
        if let value = try? c.decodeIfPresent(Bool.self, forKey: key) { return value ? "true" : "false" }
        return nil
    }

    private static func bool(
        _ c: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> Bool? {
        if let value = try? c.decodeIfPresent(Bool.self, forKey: key) { return value }
        if let value = try? c.decodeIfPresent(Int.self, forKey: key) { return value != 0 }
        if let value = try? c.decodeIfPresent(String.self, forKey: key) {
            switch value.lowercased() {
            case "1", "true", "yes": return true
            case "0", "false", "no", "": return false
            default: return nil
            }
        }
        return nil
    }

    var isRead: Bool {
        if let read { return read }
        if let unread { return !unread }
        return false
    }

    var isUnread: Bool { !isRead }

    var isFaultChannel: Bool {
        if (kind ?? "").lowercased() == "fault" { return true }
        if (source ?? "").lowercased() == "ops" { return true }
        let text = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasPrefix("⚠️") || text.hasPrefix("⚠")
    }

    var taskTitle: String {
        let text = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return text }
        let summaryText = (summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return summaryText.isEmpty ? RBInboxStrings.fallbackNotification : RBInboxStrings.untitledNotification
    }

    var summaryText: String? {
        let text = (summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    var privacyText: String? { RBInboxTime.privacyName(privacy) }
    var sourceText: String { RBInboxTime.sourceName(source) }
    var kindText: String { RBInboxTime.kindName(kind) }
    var timeText: String { RBInboxTime.relative(createdAt) }
    var hasRecordingLink: Bool { (recId ?? "").isEmpty == false }
    var hasTaskLink: Bool { (taskId ?? "").isEmpty == false }

    func matchesChannel(_ raw: String) -> Bool {
        switch raw.lowercased() {
        case "all": return true
        case "fault": return isFaultChannel
        case "recording":
            if isFaultChannel { return false }
            if (kind ?? "").lowercased() == "recording" { return true }
            return (kind ?? "").isEmpty && hasRecordingLink
        case "message":
            if isFaultChannel { return false }
            let rawKind = (kind ?? "").lowercased()
            if !rawKind.isEmpty { return rawKind == "message" }
            return !hasRecordingLink
        default: return true
        }
    }
}

struct RBInboxDetail: Decodable, Equatable {
    let seq: Int?
    let title: String?
    let body: String?
    let source: String?
    let createdAt: String?
    let recId: String?
    let conversationId: String?
    let taskId: String?
    let ideaId: String?
    let dailyDate: String?
    let privacy: String?
    let kind: String?
    let channel: String?
    let read: Bool?
    let unread: Bool?

    init(
        seq: Int? = nil,
        title: String? = nil,
        body: String? = nil,
        source: String? = nil,
        createdAt: String? = nil,
        recId: String? = nil,
        conversationId: String? = nil,
        taskId: String? = nil,
        ideaId: String? = nil,
        dailyDate: String? = nil,
        privacy: String? = nil,
        kind: String? = nil,
        channel: String? = nil,
        read: Bool? = nil,
        unread: Bool? = nil
    ) {
        self.seq = seq
        self.title = title
        self.body = body
        self.source = source
        self.createdAt = createdAt
        self.recId = recId
        self.conversationId = conversationId
        self.taskId = taskId
        self.ideaId = ideaId
        self.dailyDate = dailyDate
        self.privacy = privacy
        self.kind = kind
        self.channel = channel
        self.read = read
        self.unread = unread
    }

    private enum CodingKeys: String, CodingKey {
        case seq, title, body, source, createdAt, recId, conversationId, taskId
        case ideaId, dailyDate, privacy, kind, channel, read, unread
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try? c.decodeIfPresent(Int.self, forKey: .seq) {
            seq = value
        } else if let text = try? c.decodeIfPresent(String.self, forKey: .seq),
                  let value = Int(text) {
            seq = value
        } else {
            seq = nil
        }
        title = Self.string(c, .title)
        body = Self.string(c, .body)
        source = Self.string(c, .source)
        createdAt = Self.string(c, .createdAt)
        recId = Self.string(c, .recId)
        conversationId = Self.string(c, .conversationId)
        taskId = Self.string(c, .taskId)
        ideaId = Self.string(c, .ideaId)
        dailyDate = Self.string(c, .dailyDate)
        privacy = Self.string(c, .privacy)
        kind = Self.string(c, .kind)
        channel = Self.string(c, .channel)
        read = Self.bool(c, .read)
        unread = Self.bool(c, .unread)
    }

    private static func string(
        _ c: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> String? {
        if let value = try? c.decodeIfPresent(String.self, forKey: key) { return value }
        if let value = try? c.decodeIfPresent(Int.self, forKey: key) { return String(value) }
        if let value = try? c.decodeIfPresent(Bool.self, forKey: key) { return value ? "true" : "false" }
        return nil
    }

    private static func bool(
        _ c: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> Bool? {
        if let value = try? c.decodeIfPresent(Bool.self, forKey: key) { return value }
        if let value = try? c.decodeIfPresent(Int.self, forKey: key) { return value != 0 }
        return nil
    }
}

struct RBInboxPage: Equatable {
    let items: [RBInboxItem]
    let lastSeq: Int?
    let nextSince: Int?
    let hasMore: Bool?
    let unread: Int?
    let kind: String?
    let channel: String?
}

struct RBInboxReadResult: Decodable, Equatable {
    let ok: Bool?
    let updated: Int?
    let read: Bool?
    let total: Int?
    let seq: Int?
}

private struct RBInboxListResponse: Decodable {
    let ok: Bool?
    let items: [RBInboxItem]?
    let lastSeq: Int?
    let nextSince: Int?
    let hasMore: Bool?
    let unread: Int?
    let kind: String?
    let channel: String?
}

// MARK: - API

enum RBInboxAPI {
    static func page(
        since: Int,
        limit: Int = 100,
        kind: String = "all",
        channel: String = "all",
        unreadOnly: Bool = false
    ) async throws -> RBInboxPage {
        let query = RBAPIClient.query([
            ("since", String(max(0, since))),
            ("limit", String(max(1, min(limit, 200)))),
            ("kind", kind),
            ("channel", channel),
            ("unread", unreadOnly ? "1" : "0"),
        ])
        let response = try await RBAPIClient.get(
            RBInboxListResponse.self,
            path: "notifications",
            queryItems: query
        )
        return RBInboxPage(
            items: response.items ?? [],
            lastSeq: response.lastSeq,
            nextSince: response.nextSince,
            hasMore: response.hasMore,
            unread: response.unread,
            kind: response.kind,
            channel: response.channel
        )
    }

    /// 循环翻页直到 hasMore=false（每页 limit 100，按 nextSince 推进，不丢数据）。
    static func fetchAll(
        kind: String,
        channel: String,
        unreadOnly: Bool,
        pageSize: Int = 100
    ) async throws -> RBInboxPage {
        var cursor = 0
        var collected: [RBInboxItem] = []
        var lastSeq: Int?
        var unread: Int?
        var pageCount = 0
        while true {
            try Task.checkCancellation()
            let page = try await page(
                since: cursor,
                limit: pageSize,
                kind: kind,
                channel: channel,
                unreadOnly: unreadOnly
            )
            pageCount += 1
            if let value = page.unread { unread = value }
            if let value = page.lastSeq { lastSeq = value }
            collected.append(contentsOf: page.items)
            // 旧服务端没有 nextSince/hasMore：一次返回即完整列表。
            if page.nextSince == nil && page.hasMore == nil {
                lastSeq = page.lastSeq ?? collected.map(\.seq).max()
                break
            }
            if page.hasMore != true {
                if let next = page.nextSince, next > 0 { lastSeq = max(lastSeq ?? 0, next) }
                break
            }
            let next = page.nextSince ?? cursor
            guard next > cursor else { break }
            cursor = next
            // 当前服务端最多 500 行，100/页最多 5 页；上限做安全兜底。
            if pageCount >= 200 { break }
        }
        var seen = Set<Int>()
        var unique: [RBInboxItem] = []
        for item in collected where !seen.contains(item.seq) {
            seen.insert(item.seq)
            unique.append(item)
        }
        unique.sort { $0.seq > $1.seq }
        return RBInboxPage(
            items: unique,
            lastSeq: lastSeq ?? unique.map(\.seq).max(),
            nextSince: unique.map(\.seq).min(),
            hasMore: false,
            unread: unread,
            kind: kind,
            channel: channel
        )
    }

    static func detail(seq: Int) async throws -> RBInboxDetail {
        try await RBAPIClient.get(RBInboxDetail.self, path: "notifications/\(seq)")
    }

    /// PATCH /notifications/{seq} {"read": bool}
    static func setRead(seq: Int, read: Bool) async throws -> RBInboxReadResult {
        try await RBAPIClient.send(
            RBInboxReadResult.self,
            method: "PATCH",
            path: "notifications/\(seq)",
            json: ["read": read]
        )
    }

    /// POST /notifications/read {"seqs": [...], "read": bool}
    static func setRead(seqs: [Int], read: Bool) async throws -> RBInboxReadResult {
        try await RBAPIClient.send(
            RBInboxReadResult.self,
            method: "POST",
            path: "notifications/read",
            json: ["seqs": seqs, "read": read]
        )
    }

    /// POST /notifications/read {"channel": "...", "read": bool}
    static func setRead(channel: String, read: Bool) async throws -> RBInboxReadResult {
        try await RBAPIClient.send(
            RBInboxReadResult.self,
            method: "POST",
            path: "notifications/read",
            json: ["channel": channel, "read": read]
        )
    }
}

// MARK: - Store

@MainActor
final class RBInboxStore: ObservableObject {
    static let shared = RBInboxStore()

    @Published private(set) var items: [RBInboxItem] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorText: String?
    @Published private(set) var readSyncError: String?
    @Published private(set) var globalUnread: Int = 0
    @Published private(set) var serverUnread: Int?
    @Published private(set) var hasLoadedOnce = false
    @Published private(set) var lastSyncedAt: Date?

    private enum ReadOp {
        case single(seq: Int, read: Bool)
        case batch(seqs: [Int], read: Bool)
        case channel(channel: String, read: Bool)
    }

    private var activeRequest = UUID()
    private var pendingReadOps: [ReadOp] = []
    private var isSyncingRead = false
    private var needsFlush = false

    var unreadCount: Int {
        if let serverUnread { return max(0, serverUnread) }
        return items.filter { $0.isUnread }.count
    }

    func refresh(channel: String, kind: String, unreadOnly: Bool) async {
        let token = UUID()
        activeRequest = token
        isLoading = true
        do {
            let page = try await RBInboxAPI.fetchAll(
                kind: kind,
                channel: channel,
                unreadOnly: unreadOnly
            )
            guard activeRequest == token else { return }
            items = page.items
            if let value = page.unread {
                serverUnread = max(0, value)
                if channel == "all" { globalUnread = max(0, value) }
            }
            errorText = nil
            hasLoadedOnce = true
            lastSyncedAt = Date()
            isLoading = false
        } catch is CancellationError {
            if activeRequest == token { isLoading = false }
        } catch {
            guard activeRequest == token else { return }
            errorText = error.localizedDescription
            hasLoadedOnce = true
            isLoading = false
        }
    }

    /// 角标/未读数：轻量拉一页（limit=1）拿服务端全量 unread。
    func refreshUnread() async {
        do {
            let page = try await RBInboxAPI.page(
                since: 0,
                limit: 1,
                kind: "all",
                channel: "all",
                unreadOnly: false
            )
            if let value = page.unread {
                globalUnread = max(0, value)
            }
        } catch {
            // 角标刷新失败不打扰列表；保留上一次数值。
        }
    }

    private func applyLocalRead(seqs: Set<Int>, read: Bool, channel: String? = nil) -> Int {
        var cleared = 0
        var opened = 0
        items = items.map { item in
            let matches: Bool
            if let channel {
                matches = item.matchesChannel(channel)
            } else {
                matches = seqs.contains(item.seq)
            }
            guard matches else { return item }
            if item.isUnread && read { cleared += 1 }
            if item.isRead && !read { opened += 1 }
            var copy = item
            copy.read = read
            copy.unread = !read
            return copy
        }
        if let current = serverUnread {
            serverUnread = max(0, current - cleared + opened)
        }
        if read && channel?.lowercased() == "all" {
            globalUnread = 0
        } else {
            globalUnread = max(0, globalUnread - cleared + opened)
        }
        return cleared
    }

    /// 单条 PATCH notifications/{seq}。
    func setRead(seq: Int, read: Bool) async {
        _ = applyLocalRead(seqs: [seq], read: read)
        pendingReadOps.append(.single(seq: seq, read: read))
        await flushReadSync()
    }

    /// 批量 POST notifications/read {seqs}。
    func setRead(seqs: [Int], read: Bool) async {
        guard !seqs.isEmpty else { return }
        _ = applyLocalRead(seqs: Set(seqs), read: read)
        pendingReadOps.append(.batch(seqs: seqs, read: read))
        await flushReadSync()
    }

    /// 全部已读/按通道 POST notifications/read {channel}。
    func markAllRead(channel: String, read: Bool = true) async {
        _ = applyLocalRead(seqs: [], read: read, channel: channel)
        pendingReadOps.append(.channel(channel: channel, read: read))
        await flushReadSync()
    }

    func retryReadSync() async {
        guard readSyncError != nil || !pendingReadOps.isEmpty else { return }
        await flushReadSync()
    }

    private func flushReadSync() async {
        if isSyncingRead {
            needsFlush = true
            return
        }
        isSyncingRead = true
        defer { isSyncingRead = false }
        repeat {
            needsFlush = false
            while !pendingReadOps.isEmpty {
                let op = pendingReadOps.removeFirst()
                do {
                    switch op {
                    case let .single(seq, read):
                        _ = try await RBInboxAPI.setRead(seq: seq, read: read)
                    case let .batch(seqs, read):
                        _ = try await RBInboxAPI.setRead(seqs: seqs, read: read)
                    case let .channel(channel, read):
                        _ = try await RBInboxAPI.setRead(channel: channel, read: read)
                    }
                    readSyncError = nil
                    if case let .channel(channel, _) = op, channel != "all" {
                        await refreshUnread()
                    }
                } catch {
                    readSyncError = error.localizedDescription
                    pendingReadOps.insert(op, at: 0)
                    return
                }
            }
        } while needsFlush
    }
}

// MARK: - 收件箱页面

struct RBInboxView: View {
    @ObservedObject private var store = RBInboxStore.shared

    @State private var channel: RBInboxChannel = .all
    @State private var readFilter: RBInboxReadFilter = .all
    @State private var kind: RBInboxKindFilter = .relevant
    @State private var query = ""
    @State private var selectionMode = false
    @State private var selectedSeqs: Set<Int> = []

    private var effectiveKind: String {
        channel == .fault ? "all" : kind.rawValue
    }

    private var filterKey: String {
        "\(channel.rawValue)|\(effectiveKind)|\(readFilter == .unread)"
    }

    private var visibleItems: [RBInboxItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.items.filter { item in
            guard item.matchesChannel(channel.rawValue) else { return false }
            switch readFilter {
            case .all:
                break
            case .unread:
                if !item.isUnread { return false }
            case .read:
                if item.isRead { return false }
            }
            if !needle.isEmpty {
                let haystack = [item.title ?? "", item.summary ?? "", item.source ?? ""]
                    .joined(separator: " ")
                    .lowercased()
                if !haystack.contains(needle) { return false }
            }
            return true
        }
    }

    private var selectedVisibleSeqs: [Int] {
        Array(selectedSeqs.intersection(Set(visibleItems.map(\.seq)))).sorted()
    }

    private var hasActiveFilters: Bool {
        channel != .all || readFilter != .all || kind != .relevant
    }

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var markAllDisabled: Bool {
        if channel == .fault {
            return store.items.filter { $0.isFaultChannel && $0.isUnread }.isEmpty && store.unreadCount == 0
        }
        return store.unreadCount == 0
    }

    private var summaryText: String {
        "\(visibleItems.count) \(RBInboxStrings.countSuffix) · \(RBInboxStrings.unreadPrefix) \(store.unreadCount)"
    }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            VStack(spacing: 8) {
                headerRow
                if selectionMode {
                    batchBar
                }
                channelSegment
                searchRow
                readAndKindRow
                if let syncError = store.readSyncError {
                    RBErrorBanner(
                        message: RBInboxStrings.syncErrorPrefix + syncError,
                        retryTitle: RBInboxStrings.retry,
                        onRetry: { Task { await store.retryReadSync() } },
                        identifier: "rb.inbox.syncError"
                    )
                    .padding(.horizontal, RBUI.pagePadding)
                }
                content
            }
            .padding(.top, 4)
        }
        .task(id: filterKey) {
            await reload()
        }
        .onChange(of: filterKey) { _, _ in
            selectedSeqs = []
            selectionMode = false
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.03")
    }

    // MARK: - 头部

    private var headerRow: some View {
        HStack(spacing: 8) {
            Text(verbatim: RBInboxStrings.screenTitle)
                .scaledFont(.headline.weight(.semibold))
            Text(verbatim: summaryText)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .accessibilityIdentifier("rb.inbox.summary")
            Spacer(minLength: 4)
            if selectionMode {
                RBQuietButton(
                    title: RBInboxStrings.batchExit,
                    systemImage: "checkmark",
                    identifier: "rb.inbox.batchExit"
                ) {
                    selectionMode = false
                    selectedSeqs = []
                }
            } else {
                RBQuietButton(
                    title: RBInboxStrings.batchEnter,
                    systemImage: "checklist",
                    identifier: "rb.inbox.batchToggle"
                ) {
                    selectionMode = true
                    selectedSeqs = []
                }
                RBQuietButton(
                    title: channel == .fault ? RBInboxStrings.clearFault : RBInboxStrings.markAllRead,
                    systemImage: "envelope.open",
                    isDisabled: markAllDisabled,
                    identifier: "rb.inbox.markAllRead"
                ) {
                    Task { await store.markAllRead(channel: channel.rawValue, read: true) }
                }
            }
        }
        .padding(.horizontal, RBUI.pagePadding)
    }

    private var batchBar: some View {
        HStack(spacing: 8) {
            Text(verbatim: "\(RBInboxStrings.selectedPrefix) \(selectedVisibleSeqs.count)")
                .scaledFont(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            RBQuietButton(
                title: RBInboxStrings.batchSelectAll,
                systemImage: "checkmark.circle",
                identifier: "rb.inbox.batchSelectAll"
            ) {
                selectedSeqs = Set(visibleItems.map(\.seq))
            }
            RBQuietButton(
                title: RBInboxStrings.batchMarkRead,
                systemImage: "envelope.open",
                isDisabled: selectedVisibleSeqs.isEmpty,
                identifier: "rb.inbox.batchMarkRead"
            ) {
                Task { await applyBatch(read: true) }
            }
            RBQuietButton(
                title: RBInboxStrings.batchMarkUnread,
                systemImage: "envelope.badge",
                isDisabled: selectedVisibleSeqs.isEmpty,
                identifier: "rb.inbox.batchMarkUnread"
            ) {
                Task { await applyBatch(read: false) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, RBUI.pagePadding)
    }

    // MARK: - 筛选

    private var channelSegment: some View {
        RBSegmentedChoice(
            items: RBInboxChannel.allCases.map { ($0, $0.filterTitle) },
            selection: $channel,
            identifier: "rb.inbox.channel"
        )
        .padding(.horizontal, RBUI.pagePadding)
    }

    private var searchRow: some View {
        HStack(spacing: 8) {
            RBInputField(
                placeholder: RBInboxStrings.searchPrompt,
                text: $query,
                identifier: "rb.inbox.searchField"
            )
            RBQuietButton(
                title: RBInboxStrings.refresh,
                systemImage: "arrow.clockwise",
                identifier: "rb.inbox.refresh"
            ) {
                Task {
                    await reload()
                    await store.refreshUnread()
                }
            }
        }
        .padding(.horizontal, RBUI.pagePadding)
    }

    private var readAndKindRow: some View {
        HStack(spacing: 8) {
            RBSegmentedChoice(
                items: RBInboxReadFilter.allCases.map { ($0, $0.filterTitle) },
                selection: $readFilter,
                identifier: "rb.inbox.readFilter"
            )
            if channel == .fault {
                Text(verbatim: RBInboxStrings.faultChannelNote)
                    .scaledFont(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                RBSegmentedChoice(
                    items: RBInboxKindFilter.allCases.map { ($0, $0.filterTitle) },
                    selection: $kind,
                    identifier: "rb.inbox.kind"
                )
            }
        }
        .padding(.horizontal, RBUI.pagePadding)
    }

    // MARK: - 内容

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if !store.hasLoadedOnce {
                    RBStateView(
                        kind: .loading,
                        title: RBInboxStrings.loadingTitle,
                        message: RBInboxStrings.loadingMessage,
                        identifier: "rb.inbox.loading"
                    )
                } else if let errorText = store.errorText, store.items.isEmpty {
                    RBStateView(
                        kind: .error,
                        title: RBInboxStrings.errorTitle,
                        message: errorText,
                        actionTitle: RBInboxStrings.retry,
                        action: { Task { await reload() } },
                        identifier: "rb.inbox.error"
                    )
                } else {
                    if let errorText = store.errorText, !store.items.isEmpty {
                        RBErrorBanner(
                            message: errorText,
                            retryTitle: RBInboxStrings.retry,
                            onRetry: { Task { await reload() } },
                            identifier: "rb.inbox.errorBanner"
                        )
                    }
                    if visibleItems.isEmpty {
                        emptyState
                    } else {
                        ForEach(visibleItems) { item in
                            rowView(item)
                        }
                    }
                }
            }
            .padding(.horizontal, RBUI.pagePadding)
            .padding(.top, 4)
            .padding(.bottom, 88)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable {
            await reload()
            await store.refreshUnread()
        }
    }

    private var emptyState: some View {
        RBStateView(
            kind: .empty,
            title: emptyTitle,
            message: emptyHint,
            actionTitle: emptyActionTitle,
            action: { performEmptyAction() },
            identifier: "rb.inbox.empty"
        )
    }

    private var emptyTitle: String {
        if isSearching { return RBInboxStrings.emptySearchTitle }
        if channel == .fault { return RBInboxStrings.emptyFaultTitle }
        if hasActiveFilters { return RBInboxStrings.emptyFilteredTitle }
        return RBInboxStrings.emptyTitle
    }

    private var emptyHint: String {
        if isSearching { return RBInboxStrings.emptySearchHint }
        if channel == .fault { return RBInboxStrings.emptyFaultHint }
        if hasActiveFilters { return RBInboxStrings.emptyFilteredHint }
        return RBInboxStrings.emptyHint
    }

    private var emptyActionTitle: String {
        if isSearching { return RBInboxStrings.clearSearch }
        if hasActiveFilters { return RBInboxStrings.resetFilters }
        return RBInboxStrings.refreshInbox
    }

    private func performEmptyAction() {
        if isSearching {
            query = ""
        } else if hasActiveFilters {
            channel = .all
            readFilter = .all
            kind = .relevant
            selectedSeqs = []
            selectionMode = false
        } else {
            Task { await reload() }
        }
    }

    // MARK: - 行

    @ViewBuilder
    private func rowView(_ item: RBInboxItem) -> some View {
        if selectionMode {
            Button {
                toggleSelection(item.seq)
            } label: {
                rowContent(item, selection: selectedSeqs.contains(item.seq))
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityIdentifier("rb.inbox.row.\(item.seq)")
        } else {
            HStack(alignment: .center, spacing: 8) {
                NavigationLink {
                    RBInboxDetailView(item: item)
                } label: {
                    rowContent(item, selection: nil)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("rb.inbox.row.\(item.seq)")
                Button {
                    toggleRead(item)
                } label: {
                    Image(systemName: item.isRead ? "envelope" : "envelope.badge")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(item.isRead ? Color.secondary : Color.conduitAccent)
                        .frame(width: 36, height: 36)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel(
                    Text(verbatim: item.isRead ? RBInboxStrings.markUnread : RBInboxStrings.markRead)
                )
                .accessibilityIdentifier("rb.inbox.toggleRead.\(item.seq)")
            }
        }
    }

    private func rowContent(_ item: RBInboxItem, selection: Bool?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if let selection {
                Image(systemName: selection ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(selection ? Color.conduitAccent : Color.secondary)
                    .padding(.top, 1)
            } else {
                Circle()
                    .fill(item.isUnread ? Color.conduitAccent : Color.clear)
                    .frame(width: 7, height: 7)
                    .padding(.top, 6)
            }
            if item.isFaultChannel {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.orange)
                    .padding(.top, 1)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: item.taskTitle)
                        .scaledFont(.callout.weight(item.isUnread ? .semibold : .regular))
                        .foregroundStyle(item.isRead ? Color.secondary : Color.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Text(verbatim: item.timeText)
                        .scaledFont(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let summary = item.summaryText, item.privacyText != RBInboxStrings.privacySecretLabel {
                    Text(verbatim: summary)
                        .scaledFont(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                HStack(spacing: 6) {
                    if item.isFaultChannel {
                        RBBadgeView(text: RBInboxStrings.faultBadge, tint: .orange)
                    }
                    if let privacy = item.privacyText {
                        RBBadgeView(text: privacy, tint: .secondary)
                    }
                    if item.hasRecordingLink {
                        RBBadgeView(text: RBInboxStrings.recordingBadge)
                    }
                    if item.hasTaskLink {
                        RBBadgeView(text: RBInboxStrings.taskBadge, tint: .orange)
                    }
                    RBBadgeView(text: item.kindText, tint: .secondary)
                    Spacer(minLength: 0)
                    Text(verbatim: item.isRead ? RBInboxStrings.readBadge : RBInboxStrings.unreadBadge)
                        .scaledFont(.caption2.weight(.medium))
                        .foregroundStyle(item.isRead ? Color.secondary : Color.conduitAccent)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 18, interactive: false)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(item.isFaultChannel ? Color.orange.opacity(0.10) : Color.clear)
                .allowsHitTesting(false)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    item.isFaultChannel ? Color.orange.opacity(0.75) : Color.clear,
                    lineWidth: 1.5
                )
                .allowsHitTesting(false)
        )
    }

    // MARK: - 动作

    private func toggleSelection(_ seq: Int) {
        if selectedSeqs.contains(seq) {
            selectedSeqs.remove(seq)
        } else {
            selectedSeqs.insert(seq)
        }
    }

    private func toggleRead(_ item: RBInboxItem) {
        let target = !item.isRead
        Task { await store.setRead(seq: item.seq, read: target) }
    }

    private func applyBatch(read: Bool) async {
        let seqs = selectedVisibleSeqs
        guard !seqs.isEmpty else { return }
        await store.setRead(seqs: seqs, read: read)
        selectedSeqs = []
        selectionMode = false
    }

    private func reload() async {
        await store.refresh(
            channel: channel.rawValue,
            kind: effectiveKind,
            unreadOnly: readFilter == .unread
        )
    }
}
