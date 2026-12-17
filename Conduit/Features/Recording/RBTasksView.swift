//
//  RBTasksView.swift
//  Conduit
//
//  屏 05 任务：GET tasks?view=&status=&ideaId=&projectId= 解码任务；
//  状态/生命周期筛选与本地搜索、模板列表、新建入口、提醒入口；
//  任务详情/新建/编辑/审批/任务书见 RBTaskDetailView / RBTaskComposerView。
//

import Foundation
import SwiftUI

enum RBTasksStrings {
    static let screenTitle = "任务"
    static let untitledTask = "未命名任务"
    static let countSuffix = "条"
    static let openPrefix = "待办"
    static let reminders = "提醒"
    static let newTask = "新建"
    static let searchPrompt = "搜索标题、目标、交付物或结果"
    static let refresh = "刷新"
    static let retry = "重试"
    static let loadingTitle = "正在读取任务…"
    static let errorTitle = "任务没取到"
    static let emptyTitle = "还没有任务"
    static let emptyHint = "点右上角「新建」创建第一条任务，或从常用事项开始。"
    static let emptyLifecycleArchivedTitle = "没有已归档的任务"
    static let emptyLifecycleArchivedHint = "归档后的任务会出现在这里。"
    static let emptyLifecycleTrashTitle = "最近删除是空的"
    static let emptyLifecycleTrashHint = "删除的任务会先进入最近删除，可在这里恢复。"
    static let emptyFilteredTitle = "当前筛选下没有任务"
    static let emptyFilteredHint = "换个状态，或清除搜索与筛选。"
    static let emptySearchTitle = "没有匹配的任务"
    static let emptySearchHint = "搜索会检查已加载任务的标题、目标、交付物与结果。"
    static let resetFilters = "重置筛选"
    static let clearSearch = "清除搜索"
    static let createFirst = "新建任务"
    static let refreshTasks = "刷新任务"
    static let templatesTitle = "常用事项"
    static let templateFallback = "备用"
    static let templateUsedPrefix = "用过"
    static let templateUsedSuffix = "次"
    static let awaitingApproval = "待批准"
    static let overdue = "逾期"
    static let overdueDaysPrefix = "逾期 "
    static let overdueDaysSuffix = "天"
    static let waitingHermes = "等待 Hermes 领取"
    static let waitingApproval = "待你批准后执行"
    static let lifecycleTitle = "视图"
    static let statusAll = "全部"
    static let statusTodo = "待办"
    static let statusDoing = "进行中"
    static let statusBlocked = "阻塞"
    static let statusDone = "完成"
    static let statusCancelled = "取消"
    static let assigneePerson = "我自己"
    static let assigneeHermes = "Hermes"
    static let lifecycleActive = "活跃"
    static let lifecycleArchived = "已归档"
    static let lifecycleTrash = "最近删除"
    static let lifecycleAll = "全部"
    static let actionStart = "开始"
    static let actionReopen = "放回待办"
    static let actionCancel = "取消任务"
    static let actionComplete = "完成"
    static let actionArchive = "归档"
    static let actionUnarchive = "取消归档"
    static let actionDelete = "移到最近删除"
    static let actionRestore = "恢复"
    static let deleteConfirmTitle = "删除任务？"
    static let deleteConfirmMessage = "任务进入最近删除；进行中任务的服务端错误会原样显示。"
    static let deleteConfirmAction = "移到最近删除"
    static let cancelConfirmTitle = "取消任务？"
    static let cancelConfirmMessage = "取消后任务进入终态，不能再开始或完成。"
    static let cancelConfirmAction = "取消任务"
    static let dialogCancel = "取消"
    static let labelDue = "截止"
    static let labelsNotSet = "未定"
    static let templateLabel = "模板"
    static let labelProjectNone = "未挂项目"
    static let historyCreated = "创建"
    static let historyUpdated = "更新"
    static let historyClaimed = "领取"
    static let historyDone = "完成"
    static let historyBlocked = "阻塞"
    static let historyCancelled = "取消"
    static let historyReopened = "回到待办"
    static let historyApproved = "批准"
    static let historyReassigned = "改派"
    static let historyLifecycle = "生命周期变更"
    static let historyDefault = "记录"
    static let historyEmpty = "还没有历史记录。"
    static let sourceApp = "App"
    static let sourceTemplate = "模板"
    static let sourceIdea = "点子"
    static let sourceManual = "手动"
    static let sourceUnknown = "—"
}

// MARK: - 状态/枚举

enum RBTaskStatus: String, CaseIterable, Codable, Hashable {
    case todo
    case doing
    case blocked
    case done
    case cancelled

    var statusName: String {
        switch self {
        case .todo: return RBTasksStrings.statusTodo
        case .doing: return RBTasksStrings.statusDoing
        case .blocked: return RBTasksStrings.statusBlocked
        case .done: return RBTasksStrings.statusDone
        case .cancelled: return RBTasksStrings.statusCancelled
        }
    }

    var isTerminal: Bool { self == .done || self == .cancelled }
}

enum RBAssigneeType: String, CaseIterable, Codable, Hashable {
    case person
    case hermes

    var assigneeName: String {
        switch self {
        case .person: return RBTasksStrings.assigneePerson
        case .hermes: return RBTasksStrings.assigneeHermes
        }
    }
}

enum RBTaskLifecycle: String, CaseIterable, Identifiable, Hashable {
    case active
    case archived
    case trash
    case all

    var id: String { rawValue }

    var filterTitle: String {
        switch self {
        case .active: return RBTasksStrings.lifecycleActive
        case .archived: return RBTasksStrings.lifecycleArchived
        case .trash: return RBTasksStrings.lifecycleTrash
        case .all: return RBTasksStrings.lifecycleAll
        }
    }
}

enum RBTaskStatusFilter: String, CaseIterable, Identifiable, Hashable {
    case all
    case todo
    case doing
    case blocked
    case done
    case cancelled

    var id: String { rawValue }

    var status: RBTaskStatus? {
        self == .all ? nil : RBTaskStatus(rawValue: rawValue)
    }

    var filterTitle: String {
        status?.statusName ?? RBTasksStrings.statusAll
    }
}

enum RBTasksText {
    static func historyAction(_ raw: String?) -> String {
        switch (raw ?? "").lowercased() {
        case "created": return RBTasksStrings.historyCreated
        case "updated": return RBTasksStrings.historyUpdated
        case "claimed": return RBTasksStrings.historyClaimed
        case "done": return RBTasksStrings.historyDone
        case "blocked": return RBTasksStrings.historyBlocked
        case "cancelled": return RBTasksStrings.historyCancelled
        case "reopened": return RBTasksStrings.historyReopened
        case "approved": return RBTasksStrings.historyApproved
        case "reassigned": return RBTasksStrings.historyReassigned
        case "lifecycle": return RBTasksStrings.historyLifecycle
        case "": return RBTasksStrings.historyDefault
        default: return raw ?? RBTasksStrings.historyDefault
        }
    }

    static func sourceName(_ raw: String?) -> String {
        switch (raw ?? "").lowercased() {
        case "app": return RBTasksStrings.sourceApp
        case "template": return RBTasksStrings.sourceTemplate
        case "idea": return RBTasksStrings.sourceIdea
        case "manual": return RBTasksStrings.sourceManual
        case "": return RBTasksStrings.sourceUnknown
        default: return raw ?? RBTasksStrings.sourceUnknown
        }
    }

    static func errorMessage(_ error: Error) -> String {
        guard let api = error as? RBAPIError else { return error.localizedDescription }
        if case let .http(status, message, code) = api {
            let reason = (message ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let codeText = (code ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if status == 409 || status == 400 {
                if !reason.isEmpty {
                    return codeText.isEmpty
                        ? "请求失败（\(status)）：\(reason)"
                        : "请求失败（\(status)）：\(reason)（\(codeText)）"
                }
            }
        }
        return api.localizedDescription
    }
}

// MARK: - 模型

struct RBTaskApproval: Decodable, Equatable, Hashable {
    let required: Bool
    let approvedAt: String?
    let approvedBy: String?

    init(required: Bool = false, approvedAt: String? = nil, approvedBy: String? = nil) {
        self.required = required
        self.approvedAt = approvedAt
        self.approvedBy = approvedBy
    }

    private enum CodingKeys: String, CodingKey {
        case required, approvedAt, approvedBy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        required = (try? c.decodeIfPresent(Bool.self, forKey: .required)) ?? false
        approvedAt = try? c.decodeIfPresent(String.self, forKey: .approvedAt)
        approvedBy = try? c.decodeIfPresent(String.self, forKey: .approvedBy)
    }

    var isApproved: Bool {
        (approvedAt ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    var isPending: Bool { required && !isApproved }
}

struct RBTaskHistoryEntry: Decodable, Equatable, Hashable {
    let at: String?
    let action: String?
    let by: String?
    let note: String?

    init(at: String? = nil, action: String? = nil, by: String? = nil, note: String? = nil) {
        self.at = at
        self.action = action
        self.by = by
        self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case at, action, by, note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = Self.string(c, .at)
        action = Self.string(c, .action)
        by = Self.string(c, .by)
        note = Self.string(c, .note)
    }

    private static func string(
        _ c: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> String? {
        if let value = try? c.decodeIfPresent(String.self, forKey: key) { return value }
        if let value = try? c.decodeIfPresent(Int.self, forKey: key) { return String(value) }
        return nil
    }

    var actionText: String { RBTasksText.historyAction(action) }
}

struct RBTask: Decodable, Identifiable, Equatable, Hashable {
    let id: String
    let title: String?
    let goal: String?
    let deliverable: String?
    let assigneeType: String?
    let assignee: String?
    let due: String?
    let dueAt: String?
    let status: String?
    let result: String?
    let brief: String?
    let source: String?
    let templateId: String?
    let ideaId: String?
    let projectId: String?
    let createdAt: String?
    let updatedAt: String?
    let claimedAt: String?
    let claimedBy: String?
    let completedAt: String?
    let archivedAt: String?
    let deletedAt: String?
    let privacy: String?
    let doneCriteria: String?
    let approval: RBTaskApproval?
    let history: [RBTaskHistoryEntry]?

    private enum CodingKeys: String, CodingKey {
        case id, title, goal, deliverable, assigneeType, assignee, due, dueAt, status
        case result, brief, source, templateId, ideaId, projectId, createdAt, updatedAt
        case claimedAt, claimedBy, completedAt, archivedAt, deletedAt, privacy
        case doneCriteria, approval, history
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = Self.string(c, .id) ?? ""
        id = rawId
        title = Self.string(c, .title)
        goal = Self.string(c, .goal)
        deliverable = Self.string(c, .deliverable)
        assigneeType = Self.string(c, .assigneeType)
        assignee = Self.string(c, .assignee)
        due = Self.string(c, .due)
        dueAt = Self.string(c, .dueAt)
        status = Self.string(c, .status)
        result = Self.string(c, .result)
        brief = Self.string(c, .brief)
        source = Self.string(c, .source)
        templateId = Self.string(c, .templateId)
        ideaId = Self.string(c, .ideaId)
        projectId = Self.string(c, .projectId)
        createdAt = Self.string(c, .createdAt)
        updatedAt = Self.string(c, .updatedAt)
        claimedAt = Self.string(c, .claimedAt)
        claimedBy = Self.string(c, .claimedBy)
        completedAt = Self.string(c, .completedAt)
        archivedAt = Self.string(c, .archivedAt)
        deletedAt = Self.string(c, .deletedAt)
        privacy = Self.string(c, .privacy)
        doneCriteria = Self.string(c, .doneCriteria)
        approval = (try? c.decodeIfPresent(RBTaskApproval.self, forKey: .approval)) ?? nil
        history = (try? c.decodeIfPresent([RBTaskHistoryEntry].self, forKey: .history)) ?? nil
    }

    init(
        id: String,
        title: String? = nil,
        goal: String? = nil,
        deliverable: String? = nil,
        assigneeType: String? = nil,
        assignee: String? = nil,
        due: String? = nil,
        dueAt: String? = nil,
        status: String? = nil,
        result: String? = nil,
        brief: String? = nil,
        source: String? = nil,
        templateId: String? = nil,
        ideaId: String? = nil,
        projectId: String? = nil,
        createdAt: String? = nil,
        updatedAt: String? = nil,
        claimedAt: String? = nil,
        claimedBy: String? = nil,
        completedAt: String? = nil,
        archivedAt: String? = nil,
        deletedAt: String? = nil,
        privacy: String? = nil,
        doneCriteria: String? = nil,
        approval: RBTaskApproval? = nil,
        history: [RBTaskHistoryEntry]? = nil
    ) {
        self.id = id
        self.title = title
        self.goal = goal
        self.deliverable = deliverable
        self.assigneeType = assigneeType
        self.assignee = assignee
        self.due = due
        self.dueAt = dueAt
        self.status = status
        self.result = result
        self.brief = brief
        self.source = source
        self.templateId = templateId
        self.ideaId = ideaId
        self.projectId = projectId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.claimedAt = claimedAt
        self.claimedBy = claimedBy
        self.completedAt = completedAt
        self.archivedAt = archivedAt
        self.deletedAt = deletedAt
        self.privacy = privacy
        self.doneCriteria = doneCriteria
        self.approval = approval
        self.history = history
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

    var taskTitle: String {
        let text = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? RBTasksStrings.untitledTask : text
    }

    var statusValue: RBTaskStatus {
        RBTaskStatus(rawValue: (status ?? "").lowercased()) ?? .todo
    }

    var assigneeTypeValue: RBAssigneeType {
        RBAssigneeType(rawValue: (assigneeType ?? "").lowercased()) ?? .hermes
    }

    var assigneeLabel: String {
        let text = (assignee ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? assigneeTypeValue.assigneeName : text
    }

    var isArchived: Bool {
        (archivedAt ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    var isDeleted: Bool {
        (deletedAt ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    var isOpen: Bool { !statusValue.isTerminal }

    var countsAsOpen: Bool { isOpen && !isArchived && !isDeleted }

    var isAwaitingApproval: Bool { isOpen && approval?.isPending == true }

    var dueAtDate: Date? {
        let text = (dueAt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return RBDate.parse(text)
    }

    var dueDayDate: Date? {
        let text = (due ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return RBDate.parse(text)
    }

    var dueText: String? {
        if let dueAtDate {
            return RBDate.shortDayTimeFormatter.string(from: dueAtDate)
        }
        let text = (due ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    func isOverdue(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard isOpen, !isArchived, !isDeleted else { return false }
        if let dueAtDate { return dueAtDate < now }
        if let dueDayDate { return dueDayDate < calendar.startOfDay(for: now) }
        return false
    }

    var approvalText: String? {
        guard let approval else { return nil }
        if approval.isApproved {
            let by = (approval.approvedBy ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !by.isEmpty { return "已批准 · \(by)" }
            return "已批准"
        }
        guard approval.required else { return nil }
        return isOpen ? RBTasksStrings.awaitingApproval : "未批准（已终结）"
    }

    var approvalDetailText: String? {
        guard let approval, approval.isApproved else { return nil }
        var parts = ["已批准"]
        if let by = approval.approvedBy, !by.isEmpty { parts.append(by) }
        if let at = approval.approvedAt, !at.isEmpty { parts.append(at) }
        return parts.joined(separator: " · ")
    }

    var resultText: String? {
        let text = (result ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    var privacyText: String? { RBInboxTime.privacyName(privacy) }

    var sourceLabel: String { RBTasksText.sourceName(source) }

    var historyEntries: [RBTaskHistoryEntry] { history ?? [] }
}

struct RBTemplate: Decodable, Identifiable, Equatable, Hashable {
    let id: String
    let name: String?
    let title: String?
    let goal: String?
    let deliverable: String?
    let assigneeType: String?
    let assignee: String?
    let instructions: String?
    let createdAt: String?
    let updatedAt: String?
    let useCount: Int?

    private enum CodingKeys: String, CodingKey {
        case id, name, title, goal, deliverable, assigneeType, assignee
        case instructions, createdAt, updatedAt, useCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = Self.string(c, .id) ?? ""
        name = Self.string(c, .name)
        title = Self.string(c, .title)
        goal = Self.string(c, .goal)
        deliverable = Self.string(c, .deliverable)
        assigneeType = Self.string(c, .assigneeType)
        assignee = Self.string(c, .assignee)
        instructions = Self.string(c, .instructions)
        createdAt = Self.string(c, .createdAt)
        updatedAt = Self.string(c, .updatedAt)
        if let value = try? c.decodeIfPresent(Int.self, forKey: .useCount) {
            useCount = value
        } else if let text = Self.string(c, .useCount), let value = Int(text) {
            useCount = value
        } else {
            useCount = nil
        }
    }

    init(
        id: String,
        name: String? = nil,
        title: String? = nil,
        goal: String? = nil,
        deliverable: String? = nil,
        assigneeType: String? = nil,
        assignee: String? = nil,
        instructions: String? = nil,
        createdAt: String? = nil,
        updatedAt: String? = nil,
        useCount: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.title = title
        self.goal = goal
        self.deliverable = deliverable
        self.assigneeType = assigneeType
        self.assignee = assignee
        self.instructions = instructions
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.useCount = useCount
    }

    private static func string(
        _ c: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> String? {
        if let value = try? c.decodeIfPresent(String.self, forKey: key) { return value }
        if let value = try? c.decodeIfPresent(Int.self, forKey: key) { return String(value) }
        return nil
    }

    var templateName: String {
        let nameText = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !nameText.isEmpty { return nameText }
        let titleText = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return titleText.isEmpty ? RBTasksStrings.untitledTask : titleText
    }

    var assigneeTypeValue: RBAssigneeType {
        RBAssigneeType(rawValue: (assigneeType ?? "").lowercased()) ?? .hermes
    }
}

struct RBProjectOption: Decodable, Identifiable, Equatable, Hashable {
    let id: String
    let name: String?
    let category: String?
    let status: String?

    private enum CodingKeys: String, CodingKey {
        case id, name, category, status
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = Self.string(c, .id) ?? ""
        name = Self.string(c, .name)
        category = Self.string(c, .category)
        status = Self.string(c, .status)
    }

    init(id: String, name: String? = nil, category: String? = nil, status: String? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.status = status
    }

    private static func string(
        _ c: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> String? {
        if let value = try? c.decodeIfPresent(String.self, forKey: key) { return value }
        if let value = try? c.decodeIfPresent(Int.self, forKey: key) { return String(value) }
        return nil
    }

    var projectName: String {
        let text = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? id : text
    }
}

private struct RBTaskResponse: Decodable {
    let ok: Bool?
    let task: RBTask?
}

private struct RBTaskListResponse: Decodable {
    let ok: Bool?
    let items: [RBTask]?
    let version: Int?
}

private struct RBTemplateResponse: Decodable {
    let ok: Bool?
    let template: RBTemplate?
}

private struct RBTemplateListResponse: Decodable {
    let ok: Bool?
    let items: [RBTemplate]?
}

private struct RBProjectListResponse: Decodable {
    let ok: Bool?
    let projects: [RBProjectOption]?
    let count: Int?
}

// MARK: - API

enum RBTasksAPI {
    static func list(
        view: String = "active",
        status: String? = nil,
        ideaId: String? = nil,
        projectId: String? = nil
    ) async throws -> [RBTask] {
        var items: [URLQueryItem] = [URLQueryItem(name: "view", value: view)]
        if let status, !status.isEmpty {
            items.append(URLQueryItem(name: "status", value: status))
        }
        if let ideaId, !ideaId.isEmpty {
            items.append(URLQueryItem(name: "ideaId", value: ideaId))
        }
        if let projectId, !projectId.isEmpty {
            items.append(URLQueryItem(name: "projectId", value: projectId))
        }
        let response = try await RBAPIClient.get(
            RBTaskListResponse.self,
            path: "tasks",
            queryItems: items
        )
        return response.items ?? []
    }

    static func detail(id: String) async throws -> RBTask {
        let response = try await RBAPIClient.get(RBTaskResponse.self, path: "tasks/\(id)")
        guard let task = response.task else { throw RBAPIError.invalidResponse }
        return task
    }

    static func create(payload: [String: Any]) async throws -> RBTask {
        let response = try await RBAPIClient.send(
            RBTaskResponse.self,
            method: "POST",
            path: "tasks",
            json: payload
        )
        guard let task = response.task else { throw RBAPIError.invalidResponse }
        return task
    }

    static func patch(id: String, payload: [String: Any]) async throws -> RBTask {
        let response = try await RBAPIClient.send(
            RBTaskResponse.self,
            method: "PATCH",
            path: "tasks/\(id)",
            json: payload
        )
        guard let task = response.task else { throw RBAPIError.invalidResponse }
        return task
    }

    static func approve(id: String, by: String? = nil) async throws -> RBTask {
        var payload: [String: Any] = [:]
        if let by, !by.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["by"] = by.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let response = try await RBAPIClient.send(
            RBTaskResponse.self,
            method: "POST",
            path: "tasks/\(id)/approve",
            json: payload
        )
        guard let task = response.task else { throw RBAPIError.invalidResponse }
        return task
    }

    static func brief(id: String) async throws -> String {
        let data = try await RBAPIClient.data(
            path: "tasks/\(id)/brief",
            accept: "text/markdown; charset=utf-8"
        )
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func templates() async throws -> [RBTemplate] {
        let response = try await RBAPIClient.get(RBTemplateListResponse.self, path: "task-templates")
        return response.items ?? []
    }

    static func saveTemplate(taskId: String) async throws -> RBTemplate {
        let response = try await RBAPIClient.send(
            RBTemplateResponse.self,
            method: "POST",
            path: "tasks/\(taskId)/template",
            json: [String: Any]()
        )
        guard let template = response.template else { throw RBAPIError.invalidResponse }
        return template
    }

    static func deleteTemplate(id: String) async throws {
        _ = try await RBAPIClient.data(path: "task-templates/\(id)", method: "DELETE")
    }

    static func projects() async throws -> [RBProjectOption] {
        let response = try await RBAPIClient.get(
            RBProjectListResponse.self,
            path: "brain/projects",
            queryItems: [URLQueryItem(name: "status", value: "active")]
        )
        return response.projects ?? []
    }
}

// MARK: - Store

@MainActor
final class RBTasksStore: ObservableObject {
    static let shared = RBTasksStore()

    @Published private(set) var tasks: [RBTask] = []
    @Published private(set) var templates: [RBTemplate] = []
    @Published private(set) var projects: [RBProjectOption] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorText: String?
    @Published private(set) var hasLoadedOnce = false
    @Published private(set) var openCount: Int = 0
    @Published private(set) var currentView: String = "active"

    private var known: [String: RBTask] = [:]
    private var templatesLoaded = false
    private var projectsLoaded = false
    private var activeRefresh = UUID()

    func refresh(view: String = "active") async {
        let token = UUID()
        activeRefresh = token
        isLoading = true
        do {
            let items = try await RBTasksAPI.list(view: view)
            guard activeRefresh == token else { return }
            tasks = items.sorted { ($0.updatedAt ?? "") > ($1.updatedAt ?? "") }
            currentView = view
            for task in items { known[task.id] = task }
            if view == "active" {
                openCount = items.filter { $0.countsAsOpen }.count
            }
            errorText = nil
            hasLoadedOnce = true
            isLoading = false
        } catch is CancellationError {
            if activeRefresh == token { isLoading = false }
        } catch {
            guard activeRefresh == token else { return }
            errorText = RBTasksText.errorMessage(error)
            hasLoadedOnce = true
            isLoading = false
        }
    }

    func refreshOpenCount() async {
        do {
            let items = try await RBTasksAPI.list(view: "active")
            for task in items { known[task.id] = task }
            openCount = items.filter { $0.countsAsOpen }.count
        } catch {
            // 角标刷新失败不打扰列表；保留上一次数值。
        }
    }

    func loadTemplates(force: Bool = false) async {
        if templatesLoaded && !force { return }
        do {
            templates = try await RBTasksAPI.templates()
            templatesLoaded = true
        } catch {
            // 模板是可选入口：失败不阻塞任务列表。
        }
    }

    func loadProjects(force: Bool = false) async {
        if projectsLoaded && !force { return }
        do {
            projects = try await RBTasksAPI.projects()
            projectsLoaded = true
        } catch {
            // 项目选择是可选能力：失败不阻塞任务列表。
        }
    }

    func refreshAll() async {
        await refresh(view: currentView)
        await loadTemplates(force: true)
        await loadProjects(force: true)
    }

    func create(payload: [String: Any]) async throws -> RBTask {
        let task = try await RBTasksAPI.create(payload: payload)
        replace(task)
        return task
    }

    func patch(id: String, payload: [String: Any]) async throws -> RBTask {
        let task = try await RBTasksAPI.patch(id: id, payload: payload)
        replace(task)
        return task
    }

    func setArchived(id: String, _ archived: Bool) async throws -> RBTask {
        try await patch(id: id, payload: ["archived": archived])
    }

    func setDeleted(id: String, _ deleted: Bool) async throws -> RBTask {
        try await patch(id: id, payload: ["deleted": deleted])
    }

    func approve(id: String, by: String? = nil) async throws -> RBTask {
        let task = try await RBTasksAPI.approve(id: id, by: by)
        replace(task)
        return task
    }

    func brief(id: String) async throws -> String {
        try await RBTasksAPI.brief(id: id)
    }

    func saveTemplate(taskId: String) async throws -> RBTemplate {
        let template = try await RBTasksAPI.saveTemplate(taskId: taskId)
        templates.removeAll { $0.id == template.id }
        templates.insert(template, at: 0)
        return template
    }

    func deleteTemplate(id: String) async throws {
        try await RBTasksAPI.deleteTemplate(id: id)
        templates.removeAll { $0.id == id }
    }

    func task(id: String) -> RBTask? {
        known[id] ?? tasks.first { $0.id == id }
    }

    func template(id: String) -> RBTemplate? {
        templates.first { $0.id == id }
    }

    func projectName(for id: String?) -> String? {
        guard let id, !id.isEmpty else { return nil }
        return projects.first { $0.id == id }?.projectName
    }

    func replace(_ task: RBTask) {
        let old = known[task.id] ?? tasks.first { $0.id == task.id }
        if old?.countsAsOpen == true {
            openCount = max(0, openCount - 1)
        }
        if task.countsAsOpen {
            openCount += 1
        }
        known[task.id] = task
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index] = task
        } else {
            tasks.insert(task, at: 0)
        }
        tasks.sort { ($0.updatedAt ?? "") > ($1.updatedAt ?? "") }
    }
}

// MARK: - 任务列表

struct RBComposerRequest: Identifiable {
    let id = UUID()
    let template: RBTemplate?
}

struct RBTasksView: View {
    @ObservedObject private var store = RBTasksStore.shared

    @State private var lifecycle: RBTaskLifecycle = .active
    @State private var statusFilter: RBTaskStatusFilter = .all
    @State private var query = ""
    @State private var composerRequest: RBComposerRequest?
    @State private var listError: String?
    @State private var pendingDelete: RBTask?
    @State private var pendingCancel: RBTask?

    private var visibleTasks: [RBTask] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.tasks.filter { task in
            guard matchesLifecycle(task) else { return false }
            if let status = statusFilter.status, task.statusValue != status { return false }
            guard !needle.isEmpty else { return true }
            let fields = [task.title, task.goal, task.deliverable, task.result, task.assignee]
            return fields.compactMap { $0?.lowercased() }.contains { $0.contains(needle) }
        }
    }

    private var hasActiveFilters: Bool {
        lifecycle != .active || statusFilter != .all || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var headerSummary: String {
        "\(visibleTasks.count) \(RBTasksStrings.countSuffix) · \(RBTasksStrings.openPrefix) \(store.openCount)"
    }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            VStack(spacing: 8) {
                headerRow
                searchRow
                statusChips
                if let message = bannerMessage {
                    RBErrorBanner(
                        message: message,
                        retryTitle: RBTasksStrings.retry,
                        onRetry: { Task { await reload(); listError = nil } },
                        identifier: "rb.tasks.errorBanner"
                    )
                    .padding(.horizontal, RBUI.pagePadding)
                }
                content
            }
            .padding(.top, 4)
        }
        .task(id: lifecycle.rawValue) {
            await store.refresh(view: lifecycle.rawValue)
        }
        .task {
            await store.loadTemplates()
            await store.loadProjects()
        }
        .sheet(item: $composerRequest) { request in
            NavigationStack {
                RBTaskComposerView(
                    ideaId: nil,
                    template: request.template,
                    onCreated: {
                        lifecycle = .active
                        statusFilter = .all
                        query = ""
                        Task {
                            await store.refresh(view: "active")
                            await store.refreshOpenCount()
                        }
                    }
                )
            }
        }
        .confirmationDialog(
            RBTasksStrings.deleteConfirmTitle,
            isPresented: deleteConfirmBinding
        ) {
            Button(role: .destructive) {
                if let task = pendingDelete {
                    pendingDelete = nil
                    mutate { _ = try await store.setDeleted(id: task.id, true) }
                }
            } label: {
                Text(verbatim: RBTasksStrings.deleteConfirmAction)
            }
            Button(role: .cancel) {} label: {
                Text(verbatim: RBTasksStrings.dialogCancel)
            }
        } message: {
            Text(verbatim: RBTasksStrings.deleteConfirmMessage)
        }
        .confirmationDialog(
            RBTasksStrings.cancelConfirmTitle,
            isPresented: cancelConfirmBinding
        ) {
            Button(role: .destructive) {
                if let task = pendingCancel {
                    pendingCancel = nil
                    mutate {
                        _ = try await store.patch(
                            id: task.id,
                            payload: ["status": RBTaskStatus.cancelled.rawValue]
                        )
                    }
                }
            } label: {
                Text(verbatim: RBTasksStrings.cancelConfirmAction)
            }
            Button(role: .cancel) {} label: {
                Text(verbatim: RBTasksStrings.dialogCancel)
            }
        } message: {
            Text(verbatim: RBTasksStrings.cancelConfirmMessage)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.05")
    }

    private var deleteConfirmBinding: Binding<Bool> {
        Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )
    }

    private var cancelConfirmBinding: Binding<Bool> {
        Binding(
            get: { pendingCancel != nil },
            set: { if !$0 { pendingCancel = nil } }
        )
    }

    private var bannerMessage: String? {
        listError ?? store.errorText
    }

    // MARK: - 头部/筛选

    private var headerRow: some View {
        HStack(spacing: 8) {
            Text(verbatim: RBTasksStrings.screenTitle)
                .scaledFont(.headline.weight(.semibold))
            Text(verbatim: headerSummary)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .accessibilityIdentifier("rb.tasks.summary")
            Spacer(minLength: 4)
            remindersLink
            RBQuietButton(
                title: RBTasksStrings.newTask,
                systemImage: "plus",
                identifier: "rb.entry.taskComposer"
            ) {
                composerRequest = RBComposerRequest(template: nil)
            }
        }
        .padding(.horizontal, RBUI.pagePadding)
    }

    private var remindersLink: some View {
        NavigationLink {
            RBRemindersView()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "bell")
                    .font(.system(size: 13, weight: .semibold))
                Text(verbatim: RBTasksStrings.reminders)
                    .scaledFont(.footnote.weight(.semibold))
            }
            .foregroundStyle(Color.conduitAccent)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .conduitGlassControl(cornerRadius: 17, tint: Color.conduitAccent.opacity(0.10))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier("rb.entry.reminders")
    }

    private var searchRow: some View {
        HStack(spacing: 8) {
            RBInputField(
                placeholder: RBTasksStrings.searchPrompt,
                text: $query,
                identifier: "rb.tasks.searchField"
            )
            Menu {
                ForEach(RBTaskLifecycle.allCases) { option in
                    Button {
                        lifecycle = option
                    } label: {
                        Text(verbatim: option.filterTitle)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 13, weight: .semibold))
                    Text(verbatim: lifecycle.filterTitle)
                        .scaledFont(.footnote.weight(.semibold))
                }
                .foregroundStyle(Color.conduitAccent)
                .padding(.horizontal, 10)
                .frame(minHeight: 34)
                .conduitGlassControl(cornerRadius: 17, tint: Color.conduitAccent.opacity(0.10))
            }
            .accessibilityIdentifier("rb.tasks.lifecycleMenu")
            RBQuietButton(
                title: RBTasksStrings.refresh,
                systemImage: "arrow.clockwise",
                identifier: "rb.tasks.refresh"
            ) {
                Task { await reload() }
            }
        }
        .padding(.horizontal, RBUI.pagePadding)
    }

    private var statusChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(RBTaskStatusFilter.allCases) { option in
                    statusChip(option)
                }
            }
            .padding(.horizontal, RBUI.pagePadding)
        }
    }

    private func statusChip(_ option: RBTaskStatusFilter) -> some View {
        let selected = statusFilter == option
        return Button {
            statusFilter = option
        } label: {
            Text(verbatim: option.filterTitle)
                .scaledFont(.caption.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .padding(.horizontal, 11)
                .frame(minHeight: 30)
                .background(
                    Capsule().fill(
                        selected ? Color.conduitAccent.opacity(0.18) : Color.primary.opacity(0.05)
                    )
                )
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier("rb.tasks.status.\(option.rawValue)")
    }

    // MARK: - 内容

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if !store.hasLoadedOnce {
                    RBStateView(
                        kind: .loading,
                        title: RBTasksStrings.loadingTitle,
                        identifier: "rb.tasks.loading"
                    )
                } else if let errorText = store.errorText, store.tasks.isEmpty {
                    RBStateView(
                        kind: .error,
                        title: RBTasksStrings.errorTitle,
                        message: errorText,
                        actionTitle: RBTasksStrings.retry,
                        action: { Task { await reload() } },
                        identifier: "rb.tasks.error"
                    )
                } else {
                    templateStrip
                    if visibleTasks.isEmpty {
                        emptyState
                    } else {
                        ForEach(visibleTasks) { task in
                            row(task)
                        }
                    }
                }
            }
            .padding(.horizontal, RBUI.pagePadding)
            .padding(.top, 4)
            .padding(.bottom, 92)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable {
            await store.refresh(view: lifecycle.rawValue)
            await store.loadTemplates(force: true)
            await store.loadProjects(force: true)
        }
    }

    @ViewBuilder
    private var templateStrip: some View {
        if !store.templates.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                RBSectionHeader(
                    title: RBTasksStrings.templatesTitle,
                    trailing: "\(store.templates.count) \(RBTasksStrings.countSuffix)"
                )
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(store.templates) { template in
                            templateCard(template)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func templateCard(_ template: RBTemplate) -> some View {
        Button {
            composerRequest = RBComposerRequest(template: template)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: template.assigneeTypeValue == .hermes ? "sparkles" : "person")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.conduitAccent)
                Text(verbatim: template.templateName)
                    .scaledFont(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(verbatim: templateUseText(template))
                    .scaledFont(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 132, alignment: .leading)
            .frame(minHeight: 92, alignment: .topLeading)
            .padding(12)
            .conduitGlassControl(cornerRadius: 16, interactive: false)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier("rb.tasks.template.\(template.id)")
    }

    private func templateUseText(_ template: RBTemplate) -> String {
        guard let count = template.useCount else { return RBTasksStrings.templateFallback }
        return "\(RBTasksStrings.templateUsedPrefix) \(count) \(RBTasksStrings.templateUsedSuffix)"
    }

    private var emptyState: some View {
        RBStateView(
            kind: .empty,
            title: emptyTitle,
            message: emptyHint,
            actionTitle: emptyActionTitle,
            action: { performEmptyAction() },
            identifier: "rb.tasks.empty"
        )
    }

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var emptyTitle: String {
        if isSearching { return RBTasksStrings.emptySearchTitle }
        if lifecycle == .archived { return RBTasksStrings.emptyLifecycleArchivedTitle }
        if lifecycle == .trash { return RBTasksStrings.emptyLifecycleTrashTitle }
        if statusFilter != .all || lifecycle != .active { return RBTasksStrings.emptyFilteredTitle }
        return RBTasksStrings.emptyTitle
    }

    private var emptyHint: String {
        if isSearching { return RBTasksStrings.emptySearchHint }
        if lifecycle == .archived { return RBTasksStrings.emptyLifecycleArchivedHint }
        if lifecycle == .trash { return RBTasksStrings.emptyLifecycleTrashHint }
        if statusFilter != .all || lifecycle != .active { return RBTasksStrings.emptyFilteredHint }
        return RBTasksStrings.emptyHint
    }

    private var emptyActionTitle: String {
        if isSearching { return RBTasksStrings.clearSearch }
        if hasActiveFilters { return RBTasksStrings.resetFilters }
        return RBTasksStrings.createFirst
    }

    private func performEmptyAction() {
        if isSearching {
            query = ""
        } else if hasActiveFilters {
            lifecycle = .active
            statusFilter = .all
            query = ""
        } else {
            composerRequest = RBComposerRequest(template: nil)
        }
    }

    // MARK: - 行

    private func row(_ task: RBTask) -> some View {
        NavigationLink {
            RBTaskDetailView(taskId: task.id)
        } label: {
            RBTasksRowView(
                task: task,
                projectName: store.projectName(for: task.projectId),
                subtitle: rowSubtitle(task),
                overdueLabel: overdueLabel(task)
            )
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier("rb.tasks.row.\(task.id)")
        .contextMenu { rowMenu(task) }
    }

    @ViewBuilder
    private func rowMenu(_ task: RBTask) -> some View {
        if task.isDeleted {
            Button {
                mutate { _ = try await store.setDeleted(id: task.id, false) }
            } label: {
                Text(verbatim: RBTasksStrings.actionRestore)
            }
        } else if task.isArchived {
            Button {
                mutate { _ = try await store.setArchived(id: task.id, false) }
            } label: {
                Text(verbatim: RBTasksStrings.actionUnarchive)
            }
            Button(role: .destructive) {
                pendingDelete = task
            } label: {
                Text(verbatim: RBTasksStrings.actionDelete)
            }
        } else if task.statusValue == .doing {
            Button(role: .destructive) {
                pendingCancel = task
            } label: {
                Text(verbatim: RBTasksStrings.actionCancel)
            }
        } else {
            if task.assigneeTypeValue == .person && task.statusValue == .todo {
                Button {
                    mutate {
                        _ = try await store.patch(
                            id: task.id,
                            payload: ["status": RBTaskStatus.doing.rawValue]
                        )
                    }
                } label: {
                    Text(verbatim: RBTasksStrings.actionStart)
                }
            }
            if task.assigneeTypeValue == .person && task.statusValue == .blocked {
                Button {
                    mutate {
                        _ = try await store.patch(
                            id: task.id,
                            payload: ["status": RBTaskStatus.todo.rawValue]
                        )
                    }
                } label: {
                    Text(verbatim: RBTasksStrings.actionReopen)
                }
            }
            Button {
                mutate { _ = try await store.setArchived(id: task.id, true) }
            } label: {
                Text(verbatim: RBTasksStrings.actionArchive)
            }
            Button(role: .destructive) {
                pendingDelete = task
            } label: {
                Text(verbatim: RBTasksStrings.actionDelete)
            }
        }
    }

    private func rowSubtitle(_ task: RBTask) -> String? {
        guard task.isOpen, !task.isArchived, !task.isDeleted else { return nil }
        guard task.assigneeTypeValue == .hermes, task.statusValue == .todo else { return nil }
        return task.isAwaitingApproval ? RBTasksStrings.waitingApproval : RBTasksStrings.waitingHermes
    }

    private func overdueLabel(_ task: RBTask) -> String? {
        guard task.isOverdue() else { return nil }
        guard let anchor = task.dueAtDate ?? task.dueDayDate else { return RBTasksStrings.overdue }
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: anchor),
            to: calendar.startOfDay(for: Date())
        ).day ?? 0
        return days > 0
            ? RBTasksStrings.overdueDaysPrefix + "\(days)" + RBTasksStrings.overdueDaysSuffix
            : RBTasksStrings.overdue
    }

    private func matchesLifecycle(_ task: RBTask) -> Bool {
        switch lifecycle {
        case .active:
            return !task.isArchived && !task.isDeleted
        case .archived:
            return task.isArchived && !task.isDeleted
        case .trash:
            return task.isDeleted
        case .all:
            return !task.isDeleted
        }
    }

    private func reload() async {
        listError = nil
        await store.refresh(view: lifecycle.rawValue)
    }

    private func mutate(_ operation: @escaping () async throws -> Void) {
        Task {
            do {
                try await operation()
                listError = nil
            } catch {
                listError = RBTasksText.errorMessage(error)
            }
        }
    }
}

private struct RBTasksRowView: View {
    let task: RBTask
    let projectName: String?
    let subtitle: String?
    let overdueLabel: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            statusBox
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: task.taskTitle)
                    .scaledFont(.callout.weight(task.statusValue == .cancelled ? .regular : .semibold))
                    .foregroundStyle(task.statusValue == .cancelled ? Color.secondary : Color.primary)
                    .strikethrough(task.statusValue == .cancelled)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                metaLine
                if let subtitle, !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .scaledFont(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if task.isAwaitingApproval || task.privacyText != nil {
                    HStack(spacing: 6) {
                        if task.isAwaitingApproval {
                            RBBadgeView(text: RBTasksStrings.awaitingApproval, tint: .orange)
                        }
                        if let privacy = task.privacyText {
                            RBBadgeView(text: privacy, tint: .secondary)
                        }
                    }
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 6) {
                if let overdueLabel, !overdueLabel.isEmpty {
                    RBBadgeView(text: overdueLabel, tint: .orange)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 18, interactive: false)
    }

    private var metaLine: some View {
        HStack(spacing: 8) {
            if let projectName, !projectName.isEmpty {
                Text(verbatim: projectName)
            }
            Text(verbatim: task.assigneeLabel)
            Text(verbatim: task.statusValue.statusName)
            if let due = task.dueText {
                Text(verbatim: due)
                    .foregroundStyle(task.isOverdue() ? Color.orange : Color.secondary)
            }
        }
        .scaledFont(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private var statusBox: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return ZStack {
            switch task.statusValue {
            case .done:
                shape.fill(Color.conduitAccent)
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
            case .cancelled:
                shape.fill(Color.secondary.opacity(0.18))
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            case .doing:
                shape.strokeBorder(Color.conduitAccent, lineWidth: 1.5)
                Circle()
                    .fill(Color.conduitAccent)
                    .frame(width: 6, height: 6)
            case .blocked:
                shape.strokeBorder(Color.orange, lineWidth: 1.5)
                Image(systemName: "exclamationmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.orange)
            case .todo:
                shape.strokeBorder(Color.primary.opacity(0.25), lineWidth: 1.5)
            }
        }
        .frame(width: 22, height: 22)
    }
}
