//
//  RBSearchView.swift
//  Conduit
//
//  屏 16「搜索」：GET /search?q=&limit=&view=active&category=（q 空不请求，300ms 防抖），
//  解析 items[{recId,title,summary,recordedAt,category,tags,archivedAt,deletedAt,
//  noteFile,audioFile,snippet,score,privacy,status,statusView,lastError}]；
//  显示正文片段 snippet、标题/分类/时间/状态；点结果拉 RBRecordingLibraryAPI.detail(id:)
//  后进入 RBRecordingDetailView(recording:)。
//  范围分段：全部/录音/任务/项目；任务与项目来自 GET tasks?view=active 与
//  GET brain/projects 后本地过滤，失败时明确降级提示并只搜录音。
//

import SwiftUI

// MARK: - 固定文案

enum RBSearchStrings {
    static let title = "搜索"
    static let fieldPlaceholder = "搜人名、关键词，或直接搜原话"
    static let scopeAll = "全部"
    static let scopeRecordings = "录音"
    static let scopeTasks = "任务"
    static let scopeProjects = "项目"
    static let loading = "正在搜索…"
    static let loadingTasks = "正在读取任务与项目…"
    static let emptyPromptTitle = "想找哪一段？"
    static let emptyPromptMessage = "输入人名、关键词，或直接搜原话。"
    static let noHitTitlePrefix = "没找到「"
    static let noHitTitleSuffix = "」"
    static let noHitMessage = "换个词，或者去收件箱翻一翻。"
    static let noTasksHitMessage = "换个词，或者切回「全部」看录音结果。"
    static let noProjectsHitMessage = "换个词，或者切回「全部」看录音结果。"
    static let errorTitle = "搜索没成功"
    static let retry = "重试"
    static let clear = "清除"
    static let unsupportedSearch = "服务端还是旧版本，不支持全文搜索。"
    static let side404 = "服务端还是旧版本，不支持任务/项目搜索；当前只搜录音。"
    static let sideUnavailablePrefix = "任务/项目搜索暂不可用（"
    static let sideUnavailableSuffix = "），当前只搜录音。"
    static let sectionRecordings = "录音"
    static let sectionTasks = "任务"
    static let sectionProjects = "项目"
    static let summaryRecordingsPrefix = "录音 "
    static let summaryRecordingsSuffix = " 条"
    static let summaryTasksPrefix = "任务 "
    static let summaryTasksSuffix = " 个"
    static let summaryProjectsPrefix = "项目 "
    static let summaryProjectsSuffix = " 个"
    static let detailTitle = "录音详情"
    static let detailLoading = "正在打开录音…"
    static let detailErrorTitle = "打开录音失败"
    static let untitledTask = "未命名任务"
    static let taskTodo = "待办"
    static let taskDoing = "进行中"
    static let taskDone = "已完成"
    static let taskBlocked = "被阻塞"
    static let taskDropped = "已取消"
    static let untitledProject = "未命名项目"
    static let statusPrefix = "状态："
    static let taskSubtitleSeparator = " · "
    static let projectNextPrefix = "下一步："
    static let separator = " · "
}

// MARK: - 模型

struct RBSearchItem: Decodable, Identifiable, Equatable {
    let recId: String
    let title: String?
    let summary: String?
    let recordedAt: String?
    let category: String?
    let tags: [String]?
    let archivedAt: String?
    let deletedAt: String?
    let noteFile: String?
    let audioFile: String?
    let snippet: String?
    let score: Double?
    let privacy: String?
    let status: String?
    let statusView: RBRecordingStatusView?
    let lastError: String?

    var id: String { recId }

    var displayTitle: String {
        let trimmed = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? RBRecordingText.untitled : trimmed
    }

    var statusName: String {
        let fromView = (statusView?.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !fromView.isEmpty { return fromView }
        return RBRecordingText.statusName(status)
    }

    var privacyLabel: String? {
        let level = (privacy ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if level == "secret" || level == "private" { return RBRecordingText.privacyName(level) }
        return nil
    }

    private enum CodingKeys: String, CodingKey {
        case recId, id, title, summary, recordedAt, category, tags, archivedAt, deletedAt
        case noteFile, audioFile, snippet, score, privacy, status, statusView, lastError
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primary = (try? c.decodeIfPresent(String.self, forKey: .recId)) ?? nil
        let fallback = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? nil
        recId = (primary?.isEmpty == false ? primary : fallback) ?? ""
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? nil
        summary = (try? c.decodeIfPresent(String.self, forKey: .summary)) ?? nil
        recordedAt = (try? c.decodeIfPresent(String.self, forKey: .recordedAt)) ?? nil
        category = (try? c.decodeIfPresent(String.self, forKey: .category)) ?? nil
        tags = (try? c.decodeIfPresent([String].self, forKey: .tags)) ?? nil
        archivedAt = (try? c.decodeIfPresent(String.self, forKey: .archivedAt)) ?? nil
        deletedAt = (try? c.decodeIfPresent(String.self, forKey: .deletedAt)) ?? nil
        noteFile = (try? c.decodeIfPresent(String.self, forKey: .noteFile)) ?? nil
        audioFile = (try? c.decodeIfPresent(String.self, forKey: .audioFile)) ?? nil
        snippet = (try? c.decodeIfPresent(String.self, forKey: .snippet)) ?? nil
        score = (try? c.decodeIfPresent(Double.self, forKey: .score)) ?? nil
        privacy = (try? c.decodeIfPresent(String.self, forKey: .privacy)) ?? nil
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? nil
        statusView = (try? c.decodeIfPresent(RBRecordingStatusView.self, forKey: .statusView)) ?? nil
        lastError = (try? c.decodeIfPresent(String.self, forKey: .lastError)) ?? nil
    }
}

struct RBSearchResponse: Decodable {
    let ok: Bool?
    let query: String?
    let items: [RBSearchItem]?

    private enum CodingKeys: String, CodingKey { case ok, query, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? nil
        query = (try? c.decodeIfPresent(String.self, forKey: .query)) ?? nil
        items = (try? c.decodeIfPresent([RBSearchItem].self, forKey: .items)) ?? nil
    }
}

struct RBSearchTask: Decodable, Identifiable, Equatable {
    let id: String
    let title: String?
    let goal: String?
    let deliverable: String?
    let result: String?
    let status: String?
    let due: String?
    let dueAt: String?

    var displayTitle: String {
        let trimmed = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? RBSearchStrings.untitledTask : trimmed
    }

    var subtitle: String {
        var parts: [String] = []
        if let goal = goal?.trimmingCharacters(in: .whitespacesAndNewlines), !goal.isEmpty {
            parts.append(goal)
        } else if let deliverable = deliverable?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !deliverable.isEmpty {
            parts.append(deliverable)
        }
        return parts.joined(separator: RBSearchStrings.taskSubtitleSeparator)
    }

    var statusName: String {
        let raw = (status ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch raw.lowercased() {
        case "todo", "open", "pending": return RBSearchStrings.taskTodo
        case "doing", "running", "claimed": return RBSearchStrings.taskDoing
        case "done", "completed": return RBSearchStrings.taskDone
        case "blocked": return RBSearchStrings.taskBlocked
        case "dropped", "canceled", "cancelled": return RBSearchStrings.taskDropped
        case "": return ""
        default: return raw
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, goal, deliverable, result, status, due, dueAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? nil
        goal = (try? c.decodeIfPresent(String.self, forKey: .goal)) ?? nil
        deliverable = (try? c.decodeIfPresent(String.self, forKey: .deliverable)) ?? nil
        result = (try? c.decodeIfPresent(String.self, forKey: .result)) ?? nil
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? nil
        due = (try? c.decodeIfPresent(String.self, forKey: .due)) ?? nil
        dueAt = (try? c.decodeIfPresent(String.self, forKey: .dueAt)) ?? nil
    }
}

struct RBSearchTaskListResponse: Decodable {
    let ok: Bool?
    let items: [RBSearchTask]?

    private enum CodingKeys: String, CodingKey { case ok, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? nil
        items = (try? c.decodeIfPresent([RBSearchTask].self, forKey: .items)) ?? nil
    }
}

struct RBSearchProject: Decodable, Identifiable, Equatable {
    let id: String
    let name: String?
    let category: String?
    let status: String?
    let goal: String?
    let nextAction: String?

    var displayTitle: String {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? RBSearchStrings.untitledProject : trimmed
    }

    var subtitle: String {
        var parts: [String] = []
        if let goal = goal?.trimmingCharacters(in: .whitespacesAndNewlines), !goal.isEmpty {
            parts.append(goal)
        } else if let next = nextAction?.trimmingCharacters(in: .whitespacesAndNewlines), !next.isEmpty {
            parts.append(RBSearchStrings.projectNextPrefix + next)
        }
        return parts.joined(separator: RBSearchStrings.taskSubtitleSeparator)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, category, status, goal, nextAction
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil
        category = (try? c.decodeIfPresent(String.self, forKey: .category)) ?? nil
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? nil
        goal = (try? c.decodeIfPresent(String.self, forKey: .goal)) ?? nil
        nextAction = (try? c.decodeIfPresent(String.self, forKey: .nextAction)) ?? nil
    }
}

struct RBSearchProjectListResponse: Decodable {
    let ok: Bool?
    let projects: [RBSearchProject]?

    private enum CodingKeys: String, CodingKey { case ok, projects }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? nil
        projects = (try? c.decodeIfPresent([RBSearchProject].self, forKey: .projects)) ?? nil
    }
}

// MARK: - API（全部经 RBAPIClient 代理）

enum RBSearchAPI {
    static func search(
        query: String,
        limit: Int = 50,
        view: String = "active",
        category: String? = nil
    ) async throws -> [RBSearchItem] {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: String(max(1, min(limit, 50)))),
            URLQueryItem(name: "view", value: view)
        ]
        if let category, !category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "category", value: category))
        }
        let response = try await RBAPIClient.get(
            RBSearchResponse.self,
            path: "search",
            queryItems: items
        )
        return (response.items ?? []).filter { !$0.recId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// GET tasks?view=active：任务与项目在本地过滤。
    static func tasks() async throws -> [RBSearchTask] {
        let response = try await RBAPIClient.get(
            RBSearchTaskListResponse.self,
            path: "tasks",
            queryItems: [URLQueryItem(name: "view", value: "active")]
        )
        return (response.items ?? []).filter { !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// GET brain/projects?status=active。
    static func projects() async throws -> [RBSearchProject] {
        let response = try await RBAPIClient.get(
            RBSearchProjectListResponse.self,
            path: "brain/projects",
            queryItems: [URLQueryItem(name: "status", value: "active")]
        )
        return (response.projects ?? []).filter { !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

// MARK: - 范围 / 阶段

enum RBSearchScope: String, Hashable, CaseIterable {
    case all
    case recordings
    case tasks
    case projects

    var title: String {
        switch self {
        case .all: return RBSearchStrings.scopeAll
        case .recordings: return RBSearchStrings.scopeRecordings
        case .tasks: return RBSearchStrings.scopeTasks
        case .projects: return RBSearchStrings.scopeProjects
        }
    }
}

private enum RBSearchPhase: Equatable {
    case idle
    case loading
    case results
    case failed(String)
}

// MARK: - 屏 16

struct RBSearchView: View {
    var initialQuery: String = ""

    @State private var query: String
    @State private var scope: RBSearchScope = .all
    @State private var phase: RBSearchPhase = .idle
    @State private var results: [RBSearchItem] = []
    @State private var tasks: [RBSearchTask] = []
    @State private var projects: [RBSearchProject] = []
    @State private var sideLoaded = false
    @State private var sideLoading = false
    @State private var sideError: String?
    @State private var tasksUnavailable = false
    @State private var projectsUnavailable = false
    @State private var searchTask: Task<Void, Never>?
    @State private var didInitialSearch = false
    @FocusState private var fieldFocused: Bool

    init(initialQuery: String = "") {
        self.initialQuery = initialQuery
        _query = State(initialValue: initialQuery)
    }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            VStack(spacing: 0) {
                header
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        content
                    }
                    .padding(.horizontal, RBUI.pagePadding)
                    .padding(.top, 8)
                    .padding(.bottom, 56)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .navigationTitle(Text(verbatim: RBSearchStrings.title))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.16")
        .task {
            if !trimmedQuery.isEmpty && !didInitialSearch {
                didInitialSearch = true
                scheduleSearch(immediate: true)
            }
            await loadSideData()
        }
        .onChange(of: query) { _, _ in
            scheduleSearch()
        }
        .onDisappear {
            searchTask?.cancel()
        }
    }

    // MARK: - 顶部

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField(RBSearchStrings.fieldPlaceholder, text: $query)
                    .focused($fieldFocused)
                    .submitLabel(.search)
                    .onSubmit { searchNow() }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .scaledFont(.subheadline)
                    .accessibilityIdentifier("searchField")
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityLabel(Text(verbatim: RBSearchStrings.clear))
                    .accessibilityIdentifier("searchClear")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(
                Color.primary.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )

            RBSegmentedChoice(
                items: RBSearchScope.allCases.map { (value: $0, title: $0.title) },
                selection: $scope,
                identifier: "searchScopeSegment"
            )

            if let sideError, !sideError.isEmpty {
                RBErrorBanner(
                    message: sideError,
                    onRetry: { retrySideData() },
                    identifier: "searchDegradedHint"
                )
            }

            if let summary = summaryText, !summary.isEmpty {
                Text(verbatim: summary)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("searchResultsSummary")
            }
        }
        .padding(.horizontal, RBUI.pagePadding)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if trimmedQuery.isEmpty {
            RBStateView(
                kind: .empty,
                title: RBSearchStrings.emptyPromptTitle,
                message: RBSearchStrings.emptyPromptMessage,
                identifier: "searchEmptyPrompt"
            )
        } else {
            switch scope {
            case .all:
                recordingsSection
                tasksSection
                projectsSection
            case .recordings:
                recordingsSection
            case .tasks:
                if tasksUnavailable {
                    recordingsSection
                } else {
                    tasksSection
                }
            case .projects:
                if projectsUnavailable {
                    recordingsSection
                } else {
                    projectsSection
                }
            }
        }
    }

    @ViewBuilder
    private var recordingsSection: some View {
        if case .loading = phase, results.isEmpty {
            RBStateView(
                kind: .loading,
                title: RBSearchStrings.loading,
                identifier: "searchLoading"
            )
        } else if case let .failed(message) = phase, results.isEmpty {
            RBStateView(
                kind: .error,
                title: RBSearchStrings.errorTitle,
                message: message,
                actionTitle: RBSearchStrings.retry,
                action: { searchNow() },
                identifier: "searchError"
            )
        } else if results.isEmpty {
            if shouldShowNoHit {
                RBStateView(
                    kind: .empty,
                    title: noHitTitle,
                    message: RBSearchStrings.noHitMessage,
                    identifier: "searchEmptyResult"
                )
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                RBSectionHeader(
                    title: sectionTitle(RBSearchStrings.sectionRecordings, results.count),
                    identifier: "searchSectionRecordings"
                )
                ForEach(results) { item in
                    recordingRow(item)
                }
            }
        }
    }

    private var shouldShowNoHit: Bool {
        if scope == .recordings || scope == .all { return true }
        if scope == .tasks && tasksUnavailable { return true }
        if scope == .projects && projectsUnavailable { return true }
        return false
    }

    @ViewBuilder
    private var tasksSection: some View {
        if tasksUnavailable {
            if scope == .tasks {
                RBStateView(
                    kind: .empty,
                    title: RBSearchStrings.noHitTitlePrefix + trimmedQuery + RBSearchStrings.noHitTitleSuffix,
                    message: RBSearchStrings.sideUnavailablePrefix + RBSearchStrings.sideUnavailableSuffix,
                    actionTitle: RBSearchStrings.retry,
                    action: { retrySideData() },
                    identifier: "searchTasksUnavailable"
                )
            }
        } else if sideLoading && !sideLoaded {
            if scope == .tasks {
                RBStateView(
                    kind: .loading,
                    title: RBSearchStrings.loadingTasks,
                    identifier: "searchTasksLoading"
                )
            }
        } else if taskHits.isEmpty {
            if scope == .tasks {
                RBStateView(
                    kind: .empty,
                    title: noHitTitle,
                    message: RBSearchStrings.noTasksHitMessage,
                    identifier: "searchEmptyResult"
                )
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                RBSectionHeader(
                    title: sectionTitle(RBSearchStrings.sectionTasks, taskHits.count),
                    identifier: "searchSectionTasks"
                )
                ForEach(taskHits) { task in
                    taskRow(task)
                }
            }
        }
    }

    @ViewBuilder
    private var projectsSection: some View {
        if projectsUnavailable {
            if scope == .projects {
                RBStateView(
                    kind: .empty,
                    title: noHitTitle,
                    message: RBSearchStrings.sideUnavailablePrefix + RBSearchStrings.sideUnavailableSuffix,
                    actionTitle: RBSearchStrings.retry,
                    action: { retrySideData() },
                    identifier: "searchProjectsUnavailable"
                )
            }
        } else if sideLoading && !sideLoaded {
            if scope == .projects {
                RBStateView(
                    kind: .loading,
                    title: RBSearchStrings.loadingTasks,
                    identifier: "searchProjectsLoading"
                )
            }
        } else if projectHits.isEmpty {
            if scope == .projects {
                RBStateView(
                    kind: .empty,
                    title: noHitTitle,
                    message: RBSearchStrings.noProjectsHitMessage,
                    identifier: "searchEmptyResult"
                )
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                RBSectionHeader(
                    title: sectionTitle(RBSearchStrings.sectionProjects, projectHits.count),
                    identifier: "searchSectionProjects"
                )
                ForEach(projectHits) { project in
                    projectRow(project)
                }
            }
        }
    }

    // MARK: - 行

    private func recordingRow(_ item: RBSearchItem) -> some View {
        NavigationLink {
            RBSearchDetailLoader(recordingId: item.recId)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    highlightedText(
                        item.displayTitle,
                        weight: .semibold,
                        color: .primary
                    )
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    let snippet = (item.snippet ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !snippet.isEmpty {
                        highlightedText(snippet, weight: .regular, color: .secondary)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("searchResultSnippet")
                    }

                    HStack(spacing: 6) {
                        let category = (item.category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !category.isEmpty {
                            RBBadgeView(text: category, tint: Color.conduitAccent)
                        }
                        RBBadgeView(text: item.statusName, tint: statusTint(item.status))
                        if let privacy = item.privacyLabel {
                            RBBadgeView(text: privacy, tint: .purple)
                        }
                        Spacer(minLength: 4)
                        Text(verbatim: RBUI.dateText(item.recordedAt))
                            .scaledFont(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    if let tags = item.tags, !tags.isEmpty {
                        Text(verbatim: tags.map { "#" + $0 }.joined(separator: " "))
                            .scaledFont(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .conduitGlassControl(cornerRadius: 16, interactive: false)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier("searchResultRow")
        .accessibilityValue(Text(verbatim: item.displayTitle))
    }

    private func taskRow(_ task: RBSearchTask) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            highlightedText(task.displayTitle, weight: .semibold, color: .primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !task.subtitle.isEmpty {
                highlightedText(task.subtitle, weight: .regular, color: .secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 6) {
                if !task.statusName.isEmpty {
                    RBBadgeView(text: task.statusName, tint: Color.conduitAccent)
                }
                if let due = task.due ?? task.dueAt, !due.isEmpty {
                    Text(verbatim: due)
                        .scaledFont(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 4)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("searchTaskRow")
    }

    private func projectRow(_ project: RBSearchProject) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            highlightedText(project.displayTitle, weight: .semibold, color: .primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !project.subtitle.isEmpty {
                highlightedText(project.subtitle, weight: .regular, color: .secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 6) {
                if let category = project.category?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !category.isEmpty {
                    RBBadgeView(text: category, tint: Color.conduitAccent)
                }
                Spacer(minLength: 4)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("searchProjectRow")
    }

    private func statusTint(_ status: String?) -> Color {
        switch (status ?? "").lowercased() {
        case "failed", "transcribe_failed", "summarize_failed":
            return .orange
        case "summarized":
            return .green
        default:
            return Color.conduitAccent
        }
    }

    private func highlightedText(_ text: String, weight: Font.Weight, color: Color) -> Text {
        let keyword = trimmedQuery
        let baseFont = Font.footnote.weight(weight)
        guard !keyword.isEmpty else {
            return Text(verbatim: text)
                .font(baseFont)
                .foregroundColor(color)
        }
        var output = Text(verbatim: "")
        var rest = text[...]
        while let range = rest.range(of: keyword, options: [.caseInsensitive, .diacriticInsensitive]) {
            if range.lowerBound > rest.startIndex {
                output = output
                    + Text(verbatim: String(rest[rest.startIndex..<range.lowerBound]))
                        .font(baseFont)
                        .foregroundColor(color)
            }
            output = output
                + Text(verbatim: String(rest[range]))
                    // Text style: 高亮片段与正文拼在同一条 AttributedString 流里，保留同一字号层级
                    .font(Font.footnote.weight(.semibold))
                    .foregroundColor(Color.conduitAccent)
            rest = rest[range.upperBound...]
            if rest.isEmpty { break }
        }
        if !rest.isEmpty {
            output = output
                + Text(verbatim: String(rest))
                    .font(baseFont)
                    .foregroundColor(color)
        }
        return output
    }

    // MARK: - 派生数据

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var noHitTitle: String {
        RBSearchStrings.noHitTitlePrefix + trimmedQuery + RBSearchStrings.noHitTitleSuffix
    }

    private func sectionTitle(_ title: String, _ count: Int) -> String {
        title + " · \(count)"
    }

    private var taskHits: [RBSearchTask] {
        let keyword = trimmedQuery
        guard !keyword.isEmpty else { return [] }
        return tasks.filter { task in
            [task.title, task.goal, task.deliverable, task.result]
                .compactMap { $0 }
                .contains { $0.localizedCaseInsensitiveContains(keyword) }
        }
    }

    private var projectHits: [RBSearchProject] {
        let keyword = trimmedQuery
        guard !keyword.isEmpty else { return [] }
        return projects.filter { project in
            [project.name, project.category, project.goal, project.nextAction]
                .compactMap { $0 }
                .contains { $0.localizedCaseInsensitiveContains(keyword) }
        }
    }

    private var summaryText: String? {
        guard !trimmedQuery.isEmpty else { return nil }
        if case .loading = phase, results.isEmpty { return nil }
        if case .failed = phase, results.isEmpty, taskHits.isEmpty, projectHits.isEmpty { return nil }
        var parts: [String] = []
        if scope == .all || scope == .recordings {
            parts.append(
                RBSearchStrings.summaryRecordingsPrefix + "\(results.count)"
                    + RBSearchStrings.summaryRecordingsSuffix
            )
        }
        if (scope == .all || scope == .tasks), !tasksUnavailable {
            parts.append(
                RBSearchStrings.summaryTasksPrefix + "\(taskHits.count)"
                    + RBSearchStrings.summaryTasksSuffix
            )
        }
        if (scope == .all || scope == .projects), !projectsUnavailable {
            parts.append(
                RBSearchStrings.summaryProjectsPrefix + "\(projectHits.count)"
                    + RBSearchStrings.summaryProjectsSuffix
            )
        }
        return parts.isEmpty ? nil : parts.joined(separator: RBSearchStrings.separator)
    }

    // MARK: - 数据加载

    private func retrySideData() {
        Task { @MainActor in
            await loadSideData(force: true)
        }
    }

    @MainActor
    private func loadSideData(force: Bool = false) async {
        guard !sideLoading else { return }
        if sideLoaded && !force { return }
        sideLoading = true
        if force {
            sideError = nil
            tasksUnavailable = false
            projectsUnavailable = false
        }
        async let tasksResult = fetchTasks()
        async let projectsResult = fetchProjects()
        let (loadedTasks, loadedProjects) = await (tasksResult, projectsResult)
        tasks = loadedTasks.value ?? []
        projects = loadedProjects.value ?? []
        tasksUnavailable = loadedTasks.error != nil
        projectsUnavailable = loadedProjects.error != nil
        var messages: [String] = []
        if let error = loadedTasks.error { messages.append(error) }
        if let error = loadedProjects.error, error != loadedTasks.error {
            messages.append(error)
        }
        sideError = messages.isEmpty ? nil : messages.joined(separator: "；")
        sideLoaded = true
        sideLoading = false
    }

    private func fetchTasks() async -> (value: [RBSearchTask]?, error: String?) {
        do {
            return (try await RBSearchAPI.tasks(), nil)
        } catch is CancellationError {
            return (nil, nil)
        } catch {
            return (nil, sideErrorMessage(error))
        }
    }

    private func fetchProjects() async -> (value: [RBSearchProject]?, error: String?) {
        do {
            return (try await RBSearchAPI.projects(), nil)
        } catch is CancellationError {
            return (nil, nil)
        } catch {
            return (nil, sideErrorMessage(error))
        }
    }

    private func sideErrorMessage(_ error: Error) -> String {
        if let api = error as? RBAPIError {
            if api.isNotFound { return RBSearchStrings.side404 }
            return RBSearchStrings.sideUnavailablePrefix
                + api.localizedDescription
                + RBSearchStrings.sideUnavailableSuffix
        }
        return RBSearchStrings.sideUnavailablePrefix
            + error.localizedDescription
            + RBSearchStrings.sideUnavailableSuffix
    }

    private func searchErrorMessage(_ error: Error) -> String {
        if let api = error as? RBAPIError {
            if api.isNotFound { return RBSearchStrings.unsupportedSearch }
            return api.localizedDescription
        }
        return error.localizedDescription
    }

    private func scheduleSearch(immediate: Bool = false) {
        searchTask?.cancel()
        let keyword = trimmedQuery
        guard !keyword.isEmpty else {
            resetSearch()
            return
        }
        if results.isEmpty { phase = .loading }
        searchTask = Task { @MainActor in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard !Task.isCancelled else { return }
            await runSearch(keyword)
        }
    }

    private func searchNow() {
        searchTask?.cancel()
        let keyword = trimmedQuery
        guard !keyword.isEmpty else {
            resetSearch()
            return
        }
        phase = .loading
        searchTask = Task { @MainActor in
            await runSearch(keyword)
        }
    }

    private func resetSearch() {
        searchTask?.cancel()
        searchTask = nil
        results = []
        phase = .idle
    }

    @MainActor
    private func runSearch(_ keyword: String) async {
        do {
            let items = try await RBSearchAPI.search(query: keyword, limit: 50, view: "active")
            guard !Task.isCancelled else { return }
            results = items
            phase = .results
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            phase = .failed(searchErrorMessage(error))
        }
    }
}

// MARK: - 点结果后拉详情再进详情页

private struct RBSearchDetailLoader: View {
    let recordingId: String

    @State private var recording: RBLibraryRecording?
    @State private var errorText: String?

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            if let recording {
                RBRecordingDetailView(recording: recording)
            } else if let errorText, !errorText.isEmpty {
                ScrollView {
                    RBStateView(
                        kind: .error,
                        title: RBSearchStrings.detailErrorTitle,
                        message: errorText,
                        actionTitle: RBSearchStrings.retry,
                        action: { retryLoad() },
                        identifier: "searchDetailError"
                    )
                    .padding(RBUI.pagePadding)
                }
            } else {
                ScrollView {
                    RBStateView(
                        kind: .loading,
                        title: RBSearchStrings.detailLoading,
                        identifier: "searchDetailLoading"
                    )
                    .padding(RBUI.pagePadding)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("searchDetailLoader")
        .task {
            if recording == nil && errorText == nil {
                await load()
            }
        }
    }

    private func retryLoad() {
        Task { @MainActor in
            await load()
        }
    }

    @MainActor
    private func load() async {
        errorText = nil
        do {
            recording = try await RBRecordingLibraryAPI.detail(id: recordingId)
        } catch is CancellationError {
            return
        } catch {
            errorText = error.localizedDescription
        }
    }
}
