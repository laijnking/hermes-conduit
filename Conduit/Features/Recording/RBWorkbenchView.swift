//
//  RBWorkbenchView.swift
//  Conduit
//
//  第 2 tab「工作台」（屏 06）+ 工作台/项目共享数据模型与 API。
//  所有数据读写经 RBAPIClient（Hermes dashboard 插件代理）；模型 RB 前缀、
//  字段可选/带默认，旧服务端缺字段时逐项回退。
//

import SwiftUI

// MARK: - 解码小工具（任一字段缺失/类型异常都不让整条解码失败）

private func rbProjectDate<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Date? {
    (try? c.decodeIfPresent(Date.self, forKey: key)) ?? nil
}

private func rbProjectString<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> String? {
    (try? c.decodeIfPresent(String.self, forKey: key)) ?? nil
}

private func rbProjectInt<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int? {
    (try? c.decodeIfPresent(Int.self, forKey: key)) ?? nil
}

private func rbProjectBool<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Bool? {
    (try? c.decodeIfPresent(Bool.self, forKey: key)) ?? nil
}

private func rbProjectDouble<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Double? {
    (try? c.decodeIfPresent(Double.self, forKey: key)) ?? nil
}

private func rbProjectStringArray<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> [String]? {
    (try? c.decodeIfPresent([String].self, forKey: key)) ?? nil
}

// MARK: - 模型

/// 轻量项目引用：录音/最近记录只带 id + name（兼容个别投影返回纯字符串）。
struct RBProjectRef: Decodable, Hashable, Identifiable {
    var id: String
    var name: String
    var category: String?
    var status: String?

    init(id: String, name: String, category: String? = nil, status: String? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.status = status
    }

    private enum CodingKeys: String, CodingKey { case id, name, category, status }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let text = try? single.decode(String.self) {
            id = text
            name = text
            category = nil
            status = nil
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = rbProjectString(c, .id) ?? ""
        name = rbProjectString(c, .name) ?? id
        category = rbProjectString(c, .category)
        status = rbProjectString(c, .status)
    }
}

/// 项目计数（ProjectView.counts）。
struct RBProjectCounts: Decodable, Hashable {
    var itemOpen: Int = 0
    /// 新服务端「真待办」数；旧服务端没有此字段时为 nil，由 itemOpen 回退。
    var itemTodo: Int?
    var itemDoing: Int = 0
    var itemDone: Int = 0
    var itemOverdue: Int = 0
    var records: Int = 0
    var lastDoneAt: Date?

    static let empty = RBProjectCounts()

    init() {}

    init(
        itemOpen: Int = 0,
        itemTodo: Int? = nil,
        itemDoing: Int = 0,
        itemDone: Int = 0,
        itemOverdue: Int = 0,
        records: Int = 0,
        lastDoneAt: Date? = nil
    ) {
        self.itemOpen = itemOpen
        self.itemTodo = itemTodo
        self.itemDoing = itemDoing
        self.itemDone = itemDone
        self.itemOverdue = itemOverdue
        self.records = records
        self.lastDoneAt = lastDoneAt
    }

    private enum CodingKeys: String, CodingKey {
        case itemOpen, itemTodo, itemDoing, itemDone, itemOverdue, records, lastDoneAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemOpen = rbProjectInt(c, .itemOpen) ?? 0
        itemTodo = rbProjectInt(c, .itemTodo)
        itemDoing = rbProjectInt(c, .itemDoing) ?? 0
        itemDone = rbProjectInt(c, .itemDone) ?? 0
        itemOverdue = rbProjectInt(c, .itemOverdue) ?? 0
        records = rbProjectInt(c, .records) ?? 0
        lastDoneAt = rbProjectDate(c, .lastDoneAt)
    }

    var todoCount: Int { itemTodo ?? itemOpen }
}

/// 项目行（workbench focus/others、项目列表、项目详情共用同一形状）。
struct RBProjectSummary: Decodable, Hashable, Identifiable {
    var id: String
    var name: String
    var category: String?
    var status: String
    var goal: String?
    var nextAction: String?
    var createdAt: Date?
    var updatedAt: Date?
    var closedAt: Date?
    var archivedAt: Date?
    var lastActivityAt: Date?
    var sourceRecId: String?
    var counts: RBProjectCounts

    init(
        id: String,
        name: String,
        category: String? = nil,
        status: String = "active",
        goal: String? = nil,
        nextAction: String? = nil,
        createdAt: Date? = nil,
        updatedAt: Date? = nil,
        closedAt: Date? = nil,
        archivedAt: Date? = nil,
        lastActivityAt: Date? = nil,
        sourceRecId: String? = nil,
        counts: RBProjectCounts = .empty
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.status = status
        self.goal = goal
        self.nextAction = nextAction
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.closedAt = closedAt
        self.archivedAt = archivedAt
        self.lastActivityAt = lastActivityAt
        self.sourceRecId = sourceRecId
        self.counts = counts
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, category, status, goal, nextAction
        case createdAt, updatedAt, closedAt, archivedAt, lastActivityAt, sourceRecId, counts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = rbProjectString(c, .id) ?? ""
        name = rbProjectString(c, .name) ?? ""
        category = rbProjectString(c, .category)
        status = rbProjectString(c, .status) ?? "active"
        goal = rbProjectString(c, .goal)
        nextAction = rbProjectString(c, .nextAction)
        createdAt = rbProjectDate(c, .createdAt)
        updatedAt = rbProjectDate(c, .updatedAt)
        closedAt = rbProjectDate(c, .closedAt)
        archivedAt = rbProjectDate(c, .archivedAt)
        lastActivityAt = rbProjectDate(c, .lastActivityAt)
        sourceRecId = rbProjectString(c, .sourceRecId)
        if let decoded = try? c.decodeIfPresent(RBProjectCounts.self, forKey: .counts) {
            counts = decoded
        } else {
            counts = .empty
        }
    }

    var rbIsPaused: Bool { status == "paused" }
    /// 服务端 archive 会同时写 archivedAt 与 status=closed；两个都认。
    var rbIsArchived: Bool { archivedAt != nil || status == "archived" }
    var rbIsClosed: Bool { status == "closed" && !rbIsArchived }
    var rbRef: RBProjectRef { RBProjectRef(id: id, name: name, category: category, status: status) }

    var rbStatusText: String {
        if rbIsArchived { return "已归档" }
        switch status {
        case "active": return "进行中"
        case "paused": return "已暂停"
        case "closed": return "已关闭"
        default: return status.isEmpty ? "进行中" : status
        }
    }

    var rbRecentActivityAt: Date? { lastActivityAt ?? updatedAt ?? createdAt }

    var rbGoalText: String? {
        let text = (goal ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    var rbNextActionText: String? {
        let text = (nextAction ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

/// workbench 顶部指标。
struct RBWorkbenchCounts: Decodable, Hashable {
    var todayNewRecords: Int = 0
    var todayDoneItems: Int = 0
    var todayDueItems: Int = 0
    var weekNewRecords: Int = 0
    var weekDoneItems: Int = 0
    var overdueItems: Int = 0
    var inboxItems: Int = 0
    var inboxRecords: Int = 0

    static let empty = RBWorkbenchCounts()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case todayNewRecords, todayDoneItems, todayDueItems
        case weekNewRecords, weekDoneItems, overdueItems, inboxItems, inboxRecords
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        todayNewRecords = rbProjectInt(c, .todayNewRecords) ?? 0
        todayDoneItems = rbProjectInt(c, .todayDoneItems) ?? 0
        todayDueItems = rbProjectInt(c, .todayDueItems) ?? 0
        weekNewRecords = rbProjectInt(c, .weekNewRecords) ?? 0
        weekDoneItems = rbProjectInt(c, .weekDoneItems) ?? 0
        overdueItems = rbProjectInt(c, .overdueItems) ?? 0
        inboxItems = rbProjectInt(c, .inboxItems) ?? 0
        inboxRecords = rbProjectInt(c, .inboxRecords) ?? 0
    }
}

/// 分类聚合。
struct RBCategorySummary: Decodable, Hashable, Identifiable {
    var name: String
    var projectCount: Int = 0
    var itemOpen: Int = 0
    var itemTodo: Int?
    var lastActivityAt: Date?
    var count: Int?

    var id: String { name }

    init(name: String, projectCount: Int = 0, itemOpen: Int = 0, itemTodo: Int? = nil, lastActivityAt: Date? = nil) {
        self.name = name
        self.projectCount = projectCount
        self.itemOpen = itemOpen
        self.itemTodo = itemTodo
        self.lastActivityAt = lastActivityAt
    }

    private enum CodingKeys: String, CodingKey {
        case name, projectCount, itemOpen, itemTodo, lastActivityAt, count
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = rbProjectString(c, .name) ?? ""
        projectCount = rbProjectInt(c, .projectCount) ?? 0
        itemOpen = rbProjectInt(c, .itemOpen) ?? 0
        itemTodo = rbProjectInt(c, .itemTodo)
        lastActivityAt = rbProjectDate(c, .lastActivityAt)
        count = rbProjectInt(c, .count)
    }

    var todoCount: Int { itemTodo ?? itemOpen }
}

/// 工作台最近记录 / 项目详情里的录音摘要。
struct RBProjectRecordBrief: Decodable, Hashable, Identifiable {
    var recId: String
    var title: String?
    var recordedAt: Date?
    var durationMs: Int = 0
    var category: String?
    var hasConversation: Bool = false
    var conversationId: String?
    var hasNote: Bool = false
    var itemIds: [String] = []
    var projects: [RBProjectRef] = []

    var id: String { recId }

    init(recId: String, title: String? = nil, recordedAt: Date? = nil, durationMs: Int = 0) {
        self.recId = recId
        self.title = title
        self.recordedAt = recordedAt
        self.durationMs = durationMs
    }

    private enum CodingKeys: String, CodingKey {
        case recId, title, recordedAt, durationMs, category, hasConversation
        case conversationId, hasNote, itemIds, projects
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        recId = rbProjectString(c, .recId) ?? ""
        title = rbProjectString(c, .title)
        recordedAt = rbProjectDate(c, .recordedAt)
        durationMs = rbProjectInt(c, .durationMs) ?? 0
        category = rbProjectString(c, .category)
        hasConversation = rbProjectBool(c, .hasConversation) ?? false
        conversationId = rbProjectString(c, .conversationId)
        hasNote = rbProjectBool(c, .hasNote) ?? false
        itemIds = rbProjectStringArray(c, .itemIds) ?? []
        if let decoded = try? c.decodeIfPresent([RBProjectRef].self, forKey: .projects) {
            projects = decoded
        } else {
            projects = []
        }
    }

    var rbTitleText: String {
        let text = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? recId : text
    }

    var durationText: String { RBUI.durationText(ms: durationMs) }
}

/// 项目详情里的深聊摘要。
struct RBProjectConversation: Decodable, Hashable, Identifiable {
    var recId: String
    var conversationId: String?
    var title: String?
    var messageCount: Int = 0
    var lastMessageAt: Date?
    var pending: Bool = false
    var turns: Int = 0

    var id: String { recId.isEmpty ? (conversationId ?? "") : recId }

    init(recId: String, conversationId: String? = nil, title: String? = nil, messageCount: Int = 0) {
        self.recId = recId
        self.conversationId = conversationId
        self.title = title
        self.messageCount = messageCount
    }

    private enum CodingKeys: String, CodingKey {
        case recId, conversationId, title, messageCount, lastMessageAt, pending, turns
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        recId = rbProjectString(c, .recId) ?? ""
        conversationId = rbProjectString(c, .conversationId)
        title = rbProjectString(c, .title)
        messageCount = rbProjectInt(c, .messageCount) ?? 0
        lastMessageAt = rbProjectDate(c, .lastMessageAt)
        pending = rbProjectBool(c, .pending) ?? false
        turns = rbProjectInt(c, .turns) ?? 0
    }

    var rbTitleText: String {
        let text = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "对话" : text
    }
}

/// 大脑事项（brain_state item + recTitle）。
struct RBBrainItem: Decodable, Hashable, Identifiable {
    var id: String
    var recId: String = ""
    var title: String = ""
    var detail: String = ""
    var type: String = "fact"
    var status: String = "open"
    var due: String?
    var dueAt: Date?
    var projectIds: [String] = []
    var order: Int?
    var createdAt: Date?
    var updatedAt: Date?
    var completedAt: Date?
    var sourceQuote: String = ""
    var privacy: String = "private"
    var origin: String = "live"
    var confidence: Double = 0
    var recTitle: String?
    var todo: Bool?
    var duplicateOf: String?
    var supersededAt: String?
    /// 旧服务端兼容：没有 judgeVersion 的事项按 legacy 判据（execute/remind）。
    var action: String = "none"
    var judgeVersion: Int?

    init(id: String, recId: String = "", title: String = "", status: String = "open") {
        self.id = id
        self.recId = recId
        self.title = title
        self.status = status
    }

    private enum CodingKeys: String, CodingKey {
        case id, recId, title, detail, type, status, due, dueAt, projectIds, order
        case createdAt, updatedAt, completedAt, sourceQuote, privacy, origin, confidence, recTitle
        case todo, duplicateOf, supersededAt, action, judgeVersion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = rbProjectString(c, .id) ?? ""
        recId = rbProjectString(c, .recId) ?? ""
        title = rbProjectString(c, .title) ?? ""
        detail = rbProjectString(c, .detail) ?? ""
        type = rbProjectString(c, .type) ?? "fact"
        status = rbProjectString(c, .status) ?? "open"
        due = rbProjectString(c, .due)
        dueAt = rbProjectDate(c, .dueAt)
        projectIds = rbProjectStringArray(c, .projectIds) ?? []
        order = rbProjectInt(c, .order)
        createdAt = rbProjectDate(c, .createdAt)
        updatedAt = rbProjectDate(c, .updatedAt)
        completedAt = rbProjectDate(c, .completedAt)
        sourceQuote = rbProjectString(c, .sourceQuote) ?? ""
        privacy = rbProjectString(c, .privacy) ?? "private"
        origin = rbProjectString(c, .origin) ?? "live"
        confidence = rbProjectDouble(c, .confidence) ?? 0
        recTitle = rbProjectString(c, .recTitle)
        todo = rbProjectBool(c, .todo)
        duplicateOf = rbProjectString(c, .duplicateOf)
        supersededAt = rbProjectString(c, .supersededAt)
        action = rbProjectString(c, .action) ?? "none"
        judgeVersion = rbProjectInt(c, .judgeVersion)
    }

    var isActive: Bool { status == "open" || status == "doing" }
    var isDone: Bool { status == "done" }
    var isDropped: Bool { status == "dropped" }
    var isDuplicate: Bool { !(duplicateOf ?? "").isEmpty }
    var isSuperseded: Bool { !(supersededAt ?? "").isEmpty }

    /// 与服务端「真待办」/可派活判据一致：新判据看 todo；
    /// 没有 judgeVersion 的旧事项沿用 execute/remind。
    var isActionable: Bool {
        guard status == "open", !isDuplicate, !isSuperseded else { return false }
        if todo == true { return true }
        let judged = (judgeVersion ?? 0) > 0
        if !judged { return action == "execute" || action == "remind" }
        return false
    }

    func rbIsOverdue(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard isActive else { return false }
        if let dueAt { return dueAt < now }
        if let due, let day = RBDate.dayOnly.date(from: due) {
            return day < calendar.startOfDay(for: now)
        }
        return false
    }

    var rbStatusName: String {
        switch status {
        case "open": return "待办"
        case "doing": return "进行中"
        case "done": return "已完成"
        case "dropped": return "已放弃"
        default: return status
        }
    }

    var rbTypeName: String {
        switch type {
        case "task": return "任务"
        case "decision": return "决定"
        case "idea": return "点子"
        case "emotion": return "情绪"
        case "fact": return "事实"
        case "material": return "素材"
        case "meeting": return "会议"
        default: return type
        }
    }

    var rbDueText: String? {
        if let dueAt { return RBDate.shortDayTime(dueAt) }
        if let due, let day = RBDate.dayOnly.date(from: due) {
            return RBDate.monthDayFormatter.string(from: day)
        }
        if let due, !due.isEmpty { return due }
        return nil
    }
}

/// 项目详情 counts（items/itemOpen/itemTodo/records/conversations）。
struct RBProjectDetailCounts: Decodable, Hashable {
    var items: Int = 0
    var itemOpen: Int?
    var itemTodo: Int?
    var itemDoing: Int?
    var itemDone: Int?
    var itemOverdue: Int?
    var records: Int = 0
    var conversations: Int = 0
    var lastDoneAt: Date?

    init() {}

    private enum CodingKeys: String, CodingKey {
        case items, itemOpen, itemTodo, itemDoing, itemDone, itemOverdue
        case records, conversations, lastDoneAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = rbProjectInt(c, .items) ?? 0
        itemOpen = rbProjectInt(c, .itemOpen)
        itemTodo = rbProjectInt(c, .itemTodo)
        itemDoing = rbProjectInt(c, .itemDoing)
        itemDone = rbProjectInt(c, .itemDone)
        itemOverdue = rbProjectInt(c, .itemOverdue)
        records = rbProjectInt(c, .records) ?? 0
        conversations = rbProjectInt(c, .conversations) ?? 0
        lastDoneAt = rbProjectDate(c, .lastDoneAt)
    }

    var todoCount: Int { itemTodo ?? itemOpen ?? items }
}

/// GET brain/projects/{id}?include=all。
struct RBProjectDetail: Decodable, Hashable {
    var project: RBProjectSummary
    var items: [RBBrainItem] = []
    var records: [RBProjectRecordBrief] = []
    var conversations: [RBProjectConversation] = []
    var counts: RBProjectDetailCounts = RBProjectDetailCounts()

    init(project: RBProjectSummary) {
        self.project = project
    }

    private enum CodingKeys: String, CodingKey {
        case project, items, records, conversations, counts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        project = try c.decode(RBProjectSummary.self, forKey: .project)
        if let decoded = try? c.decodeIfPresent([RBBrainItem].self, forKey: .items) {
            items = decoded
        } else {
            items = []
        }
        if let decoded = try? c.decodeIfPresent([RBProjectRecordBrief].self, forKey: .records) {
            records = decoded
        } else {
            records = []
        }
        if let decoded = try? c.decodeIfPresent([RBProjectConversation].self, forKey: .conversations) {
            conversations = decoded
        } else {
            conversations = []
        }
        if let decoded = try? c.decodeIfPresent(RBProjectDetailCounts.self, forKey: .counts) {
            counts = decoded
        } else {
            counts = RBProjectDetailCounts()
        }
    }

    var todoCount: Int {
        counts.itemTodo ?? counts.itemOpen ?? project.counts.todoCount
    }

    var recordsCount: Int {
        max(records.count, max(counts.records, project.counts.records))
    }

    /// open/doing 在前，done/dropped 在后；段内 order 升序（nil 在后），再按 createdAt。
    var sortedItems: [RBBrainItem] {
        items.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive { return lhs.isActive }
            let lo = lhs.order ?? Int.max
            let ro = rhs.order ?? Int.max
            if lo != ro { return lo < ro }
            let lc = lhs.createdAt ?? .distantPast
            let rc = rhs.createdAt ?? .distantPast
            if lc != rc { return lc < rc }
            return lhs.id < rhs.id
        }
    }
}

/// GET brain/workbench 的完整投影。
struct RBWorkbenchPayload: Decodable, Hashable {
    var generatedAt: Date?
    var focus: [RBProjectSummary] = []
    var others: [RBProjectSummary] = []
    var categories: [RBCategorySummary] = []
    var counts: RBWorkbenchCounts = .empty
    var recentRecords: [RBProjectRecordBrief] = []
    var recordingCategories: [RBCategorySummary]?

    init() {}

    private enum CodingKeys: String, CodingKey {
        case generatedAt, focus, others, categories, counts, recentRecords, recordingCategories
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        generatedAt = rbProjectDate(c, .generatedAt)
        if let decoded = try? c.decodeIfPresent([RBProjectSummary].self, forKey: .focus) {
            focus = decoded
        } else {
            focus = []
        }
        if let decoded = try? c.decodeIfPresent([RBProjectSummary].self, forKey: .others) {
            others = decoded
        } else {
            others = []
        }
        if let decoded = try? c.decodeIfPresent([RBCategorySummary].self, forKey: .categories) {
            categories = decoded
        } else {
            categories = []
        }
        if let decoded = try? c.decodeIfPresent(RBWorkbenchCounts.self, forKey: .counts) {
            counts = decoded
        } else {
            counts = .empty
        }
        if let decoded = try? c.decodeIfPresent([RBProjectRecordBrief].self, forKey: .recentRecords) {
            recentRecords = decoded
        } else {
            recentRecords = []
        }
        if let decoded = try? c.decodeIfPresent([RBCategorySummary].self, forKey: .recordingCategories) {
            recordingCategories = decoded
        } else {
            recordingCategories = nil
        }
    }

    /// 其余项目：去掉已经出现在 focus 里的，避免同一项目出现两次。
    var otherProjects: [RBProjectSummary] {
        let focusIds = Set(focus.map(\.id))
        return others.filter { !focusIds.contains($0.id) }
    }

    var isEmpty: Bool {
        focus.isEmpty && others.isEmpty && categories.isEmpty && recentRecords.isEmpty
    }
}

// MARK: - 响应壳/结果

private struct RBWorkbenchProjectListResponse: Decodable {
    let ok: Bool?
    let projects: [RBProjectSummary]?
    let count: Int?
}

private struct RBWorkbenchProjectEnvelope: Decodable {
    let ok: Bool?
    let project: RBProjectSummary?
    let existed: Bool?
}

private struct RBWorkbenchItemEnvelope: Decodable {
    let ok: Bool?
    let item: RBBrainItem?
}

struct RBProjectDeleteResult: Decodable, Equatable {
    let ok: Bool?
    let deleted: Bool?
    let projectId: String?
    let unmounted: Int?

    private enum CodingKeys: String, CodingKey {
        case ok, deleted, projectId, unmounted
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? nil
        deleted = (try? c.decodeIfPresent(Bool.self, forKey: .deleted)) ?? nil
        projectId = (try? c.decodeIfPresent(String.self, forKey: .projectId)) ?? nil
        unmounted = (try? c.decodeIfPresent(Int.self, forKey: .unmounted)) ?? nil
    }
}

private struct RBWorkbenchMountResult: Decodable {
    let ok: Bool?
    let projectId: String?
    let recordingId: String?
    let mounted: Bool?
}

private struct RBWorkbenchUnmountResult: Decodable {
    let ok: Bool?
    let projectId: String?
    let recordingId: String?
    let unmounted: Bool?
}

// MARK: - API（全部经 RBAPIClient 代理前缀）

enum RBProjectAPI {
    static func workbench() async throws -> RBWorkbenchPayload {
        try await RBAPIClient.get(RBWorkbenchPayload.self, path: "brain/workbench")
    }

    static func projects(status: String = "all", category: String? = nil) async throws -> [RBProjectSummary] {
        var query: [URLQueryItem] = [URLQueryItem(name: "status", value: status)]
        if let category {
            let trimmed = category.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                query.append(URLQueryItem(name: "category", value: trimmed))
            }
        }
        let response = try await RBAPIClient.get(
            RBWorkbenchProjectListResponse.self,
            path: "brain/projects",
            queryItems: query
        )
        return response.projects ?? []
    }

    static func projectDetail(id: String, includeAll: Bool = true) async throws -> RBProjectDetail {
        var query: [URLQueryItem]?
        if includeAll {
            query = [URLQueryItem(name: "include", value: "all")]
        }
        let detail = try await RBAPIClient.get(
            RBProjectDetail.self,
            path: "brain/projects/\(id)",
            queryItems: query
        )
        guard !detail.project.id.isEmpty else { throw RBAPIError.invalidResponse }
        return detail
    }

    @discardableResult
    static func createProject(name: String, category: String, goal: String? = nil) async throws -> RBProjectSummary {
        var payload: [String: Any] = ["name": name, "category": category]
        if let goal {
            payload["goal"] = goal
        }
        let response = try await RBAPIClient.send(
            RBWorkbenchProjectEnvelope.self,
            method: "POST",
            path: "brain/projects",
            json: payload
        )
        guard let project = response.project, !project.id.isEmpty else {
            throw RBAPIError.invalidResponse
        }
        return project
    }

    @discardableResult
    static func patchProject(
        id: String,
        category: String? = nil,
        status: String? = nil,
        goal: String? = nil,
        nextAction: String? = nil
    ) async throws -> RBProjectSummary {
        var payload: [String: Any] = [:]
        if let category { payload["category"] = category }
        if let status { payload["status"] = status }
        if let goal { payload["goal"] = goal }
        if let nextAction { payload["nextAction"] = nextAction }
        guard !payload.isEmpty else {
            throw RBAPIError.http(status: 400, message: "没有需要保存的修改", code: "empty_patch")
        }
        let response = try await RBAPIClient.send(
            RBWorkbenchProjectEnvelope.self,
            method: "PATCH",
            path: "brain/projects/\(id)",
            json: payload
        )
        guard let project = response.project, !project.id.isEmpty else {
            throw RBAPIError.invalidResponse
        }
        return project
    }

    @discardableResult
    static func archiveProject(id: String) async throws -> RBProjectSummary {
        let response = try await RBAPIClient.send(
            RBWorkbenchProjectEnvelope.self,
            method: "POST",
            path: "brain/projects/\(id)/archive",
            json: nil
        )
        guard let project = response.project, !project.id.isEmpty else {
            throw RBAPIError.invalidResponse
        }
        return project
    }

    @discardableResult
    static func restoreProject(id: String) async throws -> RBProjectSummary {
        let response = try await RBAPIClient.send(
            RBWorkbenchProjectEnvelope.self,
            method: "POST",
            path: "brain/projects/\(id)/restore",
            json: nil
        )
        guard let project = response.project, !project.id.isEmpty else {
            throw RBAPIError.invalidResponse
        }
        return project
    }

    /// 改名只走 PATCH projects/{id} {"name"}；项目 id 保持不变。
    @discardableResult
    static func renameProject(id: String, name: String) async throws -> RBProjectSummary {
        let response = try await RBAPIClient.send(
            RBWorkbenchProjectEnvelope.self,
            method: "PATCH",
            path: "projects/\(id)",
            json: ["name": name]
        )
        guard let project = response.project, !project.id.isEmpty else {
            throw RBAPIError.invalidResponse
        }
        return project
    }

    static func deleteProject(id: String, force: Bool = false) async throws -> RBProjectDeleteResult {
        let query = [URLQueryItem(name: "force", value: force ? "1" : "0")]
        return try await RBAPIClient.send(
            RBProjectDeleteResult.self,
            method: "DELETE",
            path: "projects/\(id)",
            queryItems: query,
            json: nil
        )
    }

    static func mountRecording(projectId: String, recordingId: String) async throws {
        let result = try await RBAPIClient.send(
            RBWorkbenchMountResult.self,
            method: "POST",
            path: "projects/\(projectId)/recordings",
            json: ["recordingId": recordingId]
        )
        if result.mounted == false {
            throw RBAPIError.invalidResponse
        }
    }

    static func unmountRecording(projectId: String, recordingId: String) async throws {
        let result = try await RBAPIClient.send(
            RBWorkbenchUnmountResult.self,
            method: "DELETE",
            path: "projects/\(projectId)/recordings/\(recordingId)",
            json: nil
        )
        if result.unmounted == false {
            throw RBAPIError.invalidResponse
        }
    }

    /// PATCH brain/items/{id}：完成/恢复/改期/改标题/改归属/排序。
    @discardableResult
    static func patchItem(
        id: String,
        status: String? = nil,
        type: String? = nil,
        due: String? = nil,
        dueAt: Date? = nil,
        title: String? = nil,
        projectIds: [String]? = nil,
        order: Int? = nil,
        clearDue: Bool = false,
        clearDueAt: Bool = false
    ) async throws -> RBBrainItem {
        var payload: [String: Any] = [:]
        if let status { payload["status"] = status }
        if let type { payload["type"] = type }
        if clearDue {
            payload["due"] = NSNull()
            payload["dueAt"] = NSNull()
        } else {
            if let due { payload["due"] = due }
            if let dueAt {
                payload["dueAt"] = RBDate.iso(dueAt)
            } else if clearDueAt {
                payload["dueAt"] = NSNull()
            }
        }
        if let title { payload["title"] = title }
        if let projectIds { payload["projectIds"] = projectIds }
        if let order { payload["order"] = order }
        guard !payload.isEmpty else {
            throw RBAPIError.http(status: 400, message: "没有需要保存的修改", code: "empty_patch")
        }
        let response = try await RBAPIClient.send(
            RBWorkbenchItemEnvelope.self,
            method: "PATCH",
            path: "brain/items/\(id)",
            json: payload
        )
        guard let item = response.item else { throw RBAPIError.invalidResponse }
        return item
    }
}

// MARK: - 错误文案/格式化

enum RBProjectErrorText {
    static func message(for error: Error) -> String {
        if let api = error as? RBAPIError {
            if let code = api.serverCode, !code.isEmpty {
                switch code {
                case "project_exists":
                    return "已有同名项目，请换一个名字。"
                case "project_not_empty":
                    return "项目里还有挂载录音，请先卸载，或改用强制删除 / 归档。"
                case "no_items_to_assign":
                    return "这条录音还没有可挂载的事项；先在录音里拆出事项，再挂到项目下。"
                case "project_limit_reached":
                    return "项目数量已达上限，先归档或删除不再用的项目。"
                case "rename_not_supported":
                    return "当前服务端不支持改名。"
                case "project_not_found":
                    return "项目不存在或已被删除。"
                case "project_not_archived":
                    return "项目还没有归档，不需要恢复。"
                case "invalid_project_id":
                    return "项目 id 无效。"
                case "recording_not_found":
                    return "录音不存在或已被永久删除。"
                case "recording_required":
                    return "请选择一条录音。"
                case "project_invalid":
                    return "项目信息不合法，请检查名称、分类和状态。"
                case "project_category_required":
                    return "分类不能为空。"
                case "goal_too_long":
                    return "目标太长了，最多 120 字。"
                case "invalid_order":
                    return "排序值无效。"
                case "empty_patch":
                    return "没有需要保存的修改。"
                default:
                    break
                }
            }
            if api.isNotFound {
                return "没有找到对应的项目或录音，可能已被删除。"
            }
            if let description = api.errorDescription, !description.isEmpty {
                return description
            }
        }
        let text = error.localizedDescription
        return text.isEmpty ? "操作失败，请稍后再试。" : text
    }
}

enum RBProjectFormat {
    static func activityDay(_ date: Date?) -> String? {
        guard let date else { return nil }
        return RBDate.monthDayFormatter.string(from: date)
    }

    static func dayKey(_ date: Date) -> String {
        RBDate.dayKey(date)
    }

    static func tomorrowKey(now: Date = Date()) -> String {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        return RBDate.dayKey(tomorrow)
    }
}

// MARK: - 共享：录音详情弹层（项目/工作台里点录音）

struct RBProjectRecordingTarget: Identifiable, Hashable {
    let recId: String
    var title: String?

    var id: String { recId }

    init(recId: String, title: String? = nil) {
        self.recId = recId
        self.title = title
    }

    init(brief: RBProjectRecordBrief) {
        self.recId = brief.recId
        self.title = brief.title
    }

    init(conversation: RBProjectConversation) {
        self.recId = conversation.recId
        self.title = conversation.title
    }
}

/// 先经 RBRecordingLibraryAPI.detail 拉取完整录音，再展示 RBRecordingDetailView。
struct RBProjectRecordingDetailSheet: View {
    let recId: String
    var title: String? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var recording: RBLibraryRecording?
    @State private var errorText: String?
    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            ZStack {
                RBScreenBackdrop()
                if let recording {
                    RBRecordingDetailView(recording: recording)
                } else if let errorText {
                    RBStateView(
                        kind: .error,
                        title: "没能打开录音",
                        message: errorText,
                        actionTitle: "重试",
                        action: { Task { @MainActor in await load() } },
                        identifier: "rb.project.recordDetail.error"
                    )
                    .padding(.horizontal, RBUI.pagePadding)
                } else {
                    RBStateView(
                        kind: .loading,
                        title: "正在加载录音…",
                        identifier: "rb.project.recordDetail.loading"
                    )
                    .padding(.horizontal, RBUI.pagePadding)
                }
            }
            .navigationTitle(Text(verbatim: title?.isEmpty == false ? (title ?? "录音详情") : "录音详情"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Text(verbatim: "关闭")
                    }
                    .accessibilityIdentifier("rb.project.recordDetail.close")
                }
            }
        }
        .task { await load() }
    }

    @MainActor
    private func load() async {
        if isLoading { return }
        isLoading = true
        defer { isLoading = false }
        do {
            recording = try await RBRecordingLibraryAPI.detail(id: recId)
            errorText = nil
        } catch is CancellationError {
        } catch {
            errorText = RBProjectErrorText.message(for: error)
        }
    }
}

// MARK: - 屏 06：工作台

struct RBWorkbenchView: View {
    @State private var payload: RBWorkbenchPayload?
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var hasLoadedOnce = false
    @State private var recordTarget: RBProjectRecordingTarget?

    private static let entryColumns: [GridItem] = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        RBPageScaffold {
            VStack(alignment: .leading, spacing: 12) {
                RBPageHeader(title: RBRecordingStrings.workbenchTabTitle, subtitle: dateLine) {
                    RBQuietButton(
                        title: "刷新",
                        systemImage: "arrow.clockwise",
                        isDisabled: isLoading,
                        identifier: "rb.entry.refresh"
                    ) {
                        Task { @MainActor in await load() }
                    }
                }
                content
            }
        }
        .navigationTitle(Text(verbatim: RBRecordingStrings.workbenchTabTitle))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.06")
        .task { await load() }
        .onAppear {
            guard hasLoadedOnce else { return }
            Task { @MainActor in await load(quiet: true) }
        }
        .sheet(item: $recordTarget) { target in
            RBProjectRecordingDetailSheet(recId: target.recId, title: target.title)
        }
    }

    private var dateLine: String? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter.string(from: Date())
    }

    @ViewBuilder
    private var content: some View {
        if let payload {
            if let errorText {
                RBErrorBanner(message: errorText, onRetry: { Task { @MainActor in await load() } }, identifier: "rb.workbench.error")
            }
            metricsCard(payload.counts)
            if payload.focus.isEmpty && payload.others.isEmpty && payload.categories.isEmpty {
                RBStateView(
                    kind: .empty,
                    title: "还没有项目",
                    message: "录一条新录音，大脑会自动拆出项目；也可以进「全部项目」手动新建。",
                    identifier: "rb.workbench.empty"
                )
            }
            focusSection(payload.focus)
            othersSection(payload.otherProjects)
            categoriesSection(payload.categories)
            entriesSection(payload)
            recentSection(payload.recentRecords)
        } else if let errorText, !isLoading {
            RBStateView(
                kind: .error,
                title: "工作台没读出来",
                message: errorText,
                actionTitle: "重试",
                action: { Task { @MainActor in await load() } },
                identifier: "rb.workbench.error"
            )
        } else {
            RBStateView(
                kind: .loading,
                title: "正在载入工作台…",
                message: "正在读取项目、指标和最近录音。",
                identifier: "rb.workbench.loading"
            )
        }
    }

    // MARK: 指标

    private func metricsCard(_ counts: RBWorkbenchCounts) -> some View {
        let metrics: [(String, String)] = [
            ("\(counts.todayNewRecords)", "今日新增"),
            ("\(counts.todayDoneItems)", "今日完成"),
            ("\(counts.todayDueItems)", "今日待办"),
            ("\(counts.overdueItems)", "逾期"),
            ("\(counts.weekNewRecords)", "本周新增"),
            ("\(counts.weekDoneItems)", "本周完成"),
            ("\(counts.inboxItems)", "收件箱事项"),
            ("\(counts.inboxRecords)", "收件箱录音")
        ]
        return RBCardBox(padding: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 12) {
                ForEach(Array(metrics.enumerated()), id: \.offset) { _, metric in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: metric.0)
                            .scaledFont(.headline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(metric.0 == "0" ? Color.secondary : Color.primary)
                        Text(verbatim: metric.1)
                            .scaledFont(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.workbench.counts")
    }

    // MARK: 焦点项目

    @ViewBuilder
    private func focusSection(_ focus: [RBProjectSummary]) -> some View {
        if !focus.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                RBSectionHeader(title: "焦点", trailing: "\(focus.count) 个")
                ForEach(focus) { project in
                    NavigationLink {
                        RBProjectDetailView(projectId: project.id)
                    } label: {
                        RBFocusProjectCard(project: project)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityIdentifier("rb.workbench.focus.\(project.id)")
                }
            }
        }
    }

    // MARK: 其他项目

    @ViewBuilder
    private func othersSection(_ others: [RBProjectSummary]) -> some View {
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                RBSectionHeader(title: "其他项目", trailing: "\(others.count) 个")
                RBCardBox(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(others.enumerated()), id: \.element.id) { index, project in
                            if index > 0 {
                                Divider().padding(.leading, 16)
                            }
                            NavigationLink {
                                RBProjectDetailView(projectId: project.id)
                            } label: {
                                RBProjectCompactRow(project: project)
                            }
                            .buttonStyle(PressableButtonStyle())
                            .accessibilityIdentifier("rb.workbench.other.\(project.id)")
                        }
                    }
                }
            }
        }
    }

    // MARK: 分类聚合

    @ViewBuilder
    private func categoriesSection(_ categories: [RBCategorySummary]) -> some View {
        if !categories.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                RBSectionHeader(title: "分类", trailing: "\(categories.count) 类")
                RBCardBox(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(categories.enumerated()), id: \.element.id) { index, category in
                            if index > 0 {
                                Divider().padding(.leading, 16)
                            }
                            NavigationLink {
                                RBProjectsView(initialQuery: category.name)
                            } label: {
                                RBCategoryRow(category: category)
                            }
                            .buttonStyle(PressableButtonStyle())
                            .accessibilityIdentifier("rb.workbench.category.\(category.name)")
                        }
                    }
                }
            }
        }
    }

    // MARK: 一屏入口

    private func entriesSection(_ payload: RBWorkbenchPayload) -> some View {
        let firstRecent = payload.recentRecords.first
        return VStack(alignment: .leading, spacing: 8) {
            RBSectionHeader(title: "快捷入口")
            LazyVGrid(columns: Self.entryColumns, spacing: 10) {
                NavigationLink {
                    RBProjectsView()
                } label: {
                    RBWorkbenchEntryTile(systemImage: "folder", title: "全部项目", subtitle: "查看、新建与整理项目")
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("rb.entry.projects")

                if let firstRecent {
                    NavigationLink {
                        RBIdeaChatView(ideaId: firstRecent.recId, ideaTitle: firstRecent.title)
                    } label: {
                        RBWorkbenchEntryTile(
                            systemImage: "bubble.left.and.bubble.right",
                            title: "问",
                            subtitle: "对最近录音追问"
                        )
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityIdentifier("rb.entry.ask")
                } else {
                    Button {
                    } label: {
                        RBWorkbenchEntryTile(
                            systemImage: "bubble.left.and.bubble.right",
                            title: "问",
                            subtitle: "还没有录音可问"
                        )
                    }
                    .buttonStyle(PressableButtonStyle())
                    .disabled(true)
                    .opacity(0.5)
                    .accessibilityIdentifier("rb.entry.ask")
                }

                NavigationLink {
                    RBPeopleView()
                } label: {
                    RBWorkbenchEntryTile(systemImage: "person.2", title: "人", subtitle: "人名与提及")
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("rb.entry.people")

                NavigationLink {
                    RBMeetingView()
                } label: {
                    RBWorkbenchEntryTile(systemImage: "person.3", title: "会议", subtitle: "会议列表与纪要")
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("rb.entry.meeting")

                NavigationLink {
                    RBDailyReviewView()
                } label: {
                    RBWorkbenchEntryTile(systemImage: "sun.max", title: "昨日回顾", subtitle: "昨天的总结与统计")
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("rb.entry.dailyReview")

                NavigationLink {
                    RBResearchView()
                } label: {
                    RBWorkbenchEntryTile(systemImage: "magnifyingglass.circle", title: "查证", subtitle: "研究任务与结论")
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("rb.entry.research")

                NavigationLink {
                    RBRemindersView()
                } label: {
                    RBWorkbenchEntryTile(systemImage: "bell", title: "提醒", subtitle: "到点提醒与已响")
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("rb.entry.reminders")

                NavigationLink {
                    RBSearchView()
                } label: {
                    RBWorkbenchEntryTile(systemImage: "magnifyingglass", title: "搜索", subtitle: "搜录音、笔记与片段")
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("rb.entry.search")

                NavigationLink {
                    RBExportView()
                } label: {
                    RBWorkbenchEntryTile(systemImage: "square.and.arrow.up", title: "导出", subtitle: "打包 Markdown / JSON")
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("rb.entry.export")

                NavigationLink {
                    RBRecordingSettingsView()
                } label: {
                    RBWorkbenchEntryTile(systemImage: "gearshape", title: "设置", subtitle: "Hermes 连接与录音豆")
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("rb.entry.settings")
            }
        }
    }

    // MARK: 最近录音

    @ViewBuilder
    private func recentSection(_ records: [RBProjectRecordBrief]) -> some View {
        if !records.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    RBSectionHeader(title: "最近录音", trailing: "\(records.count) 条")
                    NavigationLink {
                        RBRecordingLibraryListView()
                    } label: {
                        Text(verbatim: "全部录音 ›")
                            .scaledFont(.caption.weight(.semibold))
                            .foregroundStyle(Color.conduitAccent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("rb.workbench.recent.all")
                }
                RBCardBox(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(records.enumerated()), id: \.element.id) { index, brief in
                            if index > 0 {
                                Divider().padding(.leading, 16)
                            }
                            Button {
                                recordTarget = RBProjectRecordingTarget(brief: brief)
                            } label: {
                                RBRecentRecordRow(brief: brief)
                            }
                            .buttonStyle(PressableButtonStyle())
                            .accessibilityIdentifier("rb.workbench.recent.\(brief.recId)")
                        }
                    }
                }
            }
        }
    }

    // MARK: 动作

    private func load(quiet: Bool = false) async {
        if isLoading { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let result = try await RBProjectAPI.workbench()
            payload = result
            errorText = nil
            hasLoadedOnce = true
        } catch is CancellationError {
            return
        } catch {
            hasLoadedOnce = true
            if payload == nil || !quiet {
                errorText = RBProjectErrorText.message(for: error)
            }
        }
    }
}

// MARK: - 工作台行/卡片

private struct RBFocusProjectCard: View {
    let project: RBProjectSummary

    var body: some View {
        RBCardBox(padding: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: project.name)
                    .scaledFont(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                RBProjectStatusBadge(project: project)
                if project.counts.itemOverdue > 0 {
                    RBBadgeView(text: "逾期 \(project.counts.itemOverdue)", tint: .orange)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Text(verbatim: subtitle)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let line = summaryLine {
                Text(verbatim: line)
                    .scaledFont(.footnote)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
            }
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let category = project.category, !category.isEmpty { parts.append(category) }
        parts.append("\(project.counts.records) 条录音")
        parts.append("\(project.counts.todoCount) 件待办")
        if project.counts.itemDone > 0 { parts.append("已完成 \(project.counts.itemDone)") }
        return parts.joined(separator: " · ")
    }

    private var summaryLine: String? {
        if let next = project.rbNextActionText { return "下一步：\(next)" }
        if let goal = project.rbGoalText { return "目标：\(goal)" }
        return nil
    }
}

private struct RBProjectCompactRow: View {
    let project: RBProjectSummary

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: project.name)
                    .scaledFont(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(verbatim: subtitle)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if project.counts.itemOverdue > 0 {
                RBBadgeView(text: "逾期 \(project.counts.itemOverdue)", tint: .orange)
            }
            RBProjectStatusBadge(project: project)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        var parts: [String] = []
        if let category = project.category, !category.isEmpty { parts.append(category) }
        parts.append("\(project.counts.records) 条录音")
        parts.append("\(project.counts.todoCount) 件待办")
        if let next = project.rbNextActionText { parts.append(next) }
        return parts.joined(separator: " · ")
    }
}

private struct RBCategoryRow: View {
    let category: RBCategorySummary

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: category.name.isEmpty ? "未分类" : category.name)
                    .scaledFont(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(verbatim: subtitle)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        var parts: [String] = []
        if category.projectCount > 0 { parts.append("\(category.projectCount) 个项目") }
        if category.todoCount > 0 { parts.append("\(category.todoCount) 件待办") }
        if let day = RBProjectFormat.activityDay(category.lastActivityAt) {
            parts.append("最近 \(day)")
        }
        return parts.isEmpty ? "暂无项目" : parts.joined(separator: " · ")
    }
}

private struct RBWorkbenchEntryTile: View {
    let systemImage: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.conduitAccent)
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .scaledFont(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(verbatim: subtitle)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
        .conduitGlassControl(cornerRadius: 16)
    }
}

private struct RBRecentRecordRow: View {
    let brief: RBProjectRecordBrief

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: brief.rbTitleText)
                    .scaledFont(.subheadline.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let recordedAt = brief.recordedAt {
                        Text(verbatim: RBUI.dateText(recordedAt))
                            .scaledFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let category = brief.category, !category.isEmpty {
                        RBBadgeView(text: category, tint: .secondary)
                    }
                    if let firstProject = brief.projects.first {
                        RBBadgeView(text: firstProject.name)
                    }
                }
            }
            Spacer(minLength: 8)
            Text(verbatim: brief.durationText)
                .scaledFont(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

/// 项目状态徽标（工作台、列表、详情共用）。
struct RBProjectStatusBadge: View {
    let project: RBProjectSummary

    var body: some View {
        RBBadgeView(text: project.rbStatusText, tint: tint)
    }

    private var tint: Color {
        if project.rbIsArchived { return .secondary }
        if project.rbIsPaused { return .orange }
        if project.rbIsClosed { return .secondary }
        if project.counts.itemOverdue > 0 { return .orange }
        return .conduitAccent
    }
}
