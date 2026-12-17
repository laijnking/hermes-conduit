//
//  RBRecordingLibraryViews.swift
//  Conduit
//
//  Phase 1 录音库：屏 01 的「最近录音」入口、屏 23「全部录音」
//  （active/archived/trash 切换、搜索、分类筛选、日期分组、下拉刷新、滑动操作）
//  与屏 02 详情增强（回放、原文、整理稿、改名、分类/标签、隐私、飞书推送、
//  重转写、重归类、追问条组件 27、问/分享/导出入口与永久删除）。
//

import AVFoundation
import SwiftUI

// MARK: - 固定文案

enum RBLibraryStrings {
    static let title = "全部录音"
    static let searchPrompt = "搜索标题、分类、摘要或正文"
    static let viewActive = "在用"
    static let viewArchived = "归档"
    static let viewTrash = "最近删除"
    static let refresh = "刷新"
    static let retry = "重试"
    static let ok = "好"
    static let cancel = "取消"
    static let loadingTitle = "正在加载录音列表…"
    static let emptyTitle = "还没有录音"
    static let emptyMessage = "录完音并上传成功后会显示在这里。"
    static let emptyFilteredTitle = "当前筛选下没有录音"
    static let emptyFilteredMessage = "换个生命周期或分类，或者清除搜索。"
    static let clearSearch = "清除搜索"
    static let resetFilters = "重置筛选"
    static let categoryAll = "全部"
    static let categoryUnclassified = "未分类"
    static let summaryPrefix = "共 "
    static let summarySuffix = " 条"
    static let statusSearchUnsupported = "服务端搜索不可用，已回退为本地筛选。"
    static let statusSearchFailedPrefix = "服务端搜索失败，已回退本地筛选："
    static let archive = "归档"
    static let unarchive = "取消归档"
    static let softDelete = "移到最近删除"
    static let permanentDelete = "永久删除"
    static let restore = "恢复"
    static let actionFailedTitle = "操作失败"
    static let softDeleteTitle = "移到最近删除？"
    static let softDeleteConfirm = "移除"
    static let softDeleteMessage = "记录会移到最近删除，可从最近删除中恢复；本机音频仍保留。"
    static let permanentDeleteTitle = "永久删除这条录音？"
    static let permanentDeleteConfirm = "永久删除"
    static let permanentDeleteMessage = "会同时删除 Mac 上的音频、转写、整理稿与录音记录，无法恢复。"
    static let softDeletedNotice = "已移到最近删除"
    static let restoredNotice = "已恢复"
    static let archivedNotice = "已归档"
    static let unarchivedNotice = "已取消归档"
    static let permanentDeletedNotice = "已永久删除"
    static let todayLabel = "今天"
    static let yesterdayLabel = "昨天"
    static let unknownDay = "日期未知"
    static let countSuffix = " 条"
    static let listHint = "下拉刷新同步服务端 · 左滑归档/移除，点开可编辑分类、标签、隐私与推送。"
    static let searchEmptyTitle = "没有匹配的录音"
    static let searchEmptyMessage = "换个关键词，或清除搜索看全部记录。"
    static let inaccessibleProxyDetailPrefix = "已关闭搜索："
}

enum RBDetailStrings {
    static let actionEntriesTitle = "去向与操作"
    static let ideaChat = "问这条"
    static let share = "分享"
    static let export = "导出"
    static let retranscribe = "重新转写"
    static let retranscribing = "重新转写中…"
    static let retranscribeTitle = "重新转写这条录音？"
    static let retranscribeConfirm = "重新转写"
    static let retranscribeMessage = "会按现有音频重跑一次转写并重出整理稿，当前笔记会被覆盖；音频本身不变。"
    static let retranscribeSubmitted = "已提交重新转写任务"
    static let categoriesTitle = "分类与标签"
    static let uncategorized = "未分类"
    static let currentCategoryPrefix = "当前分类："
    static let currentTagsPrefix = "当前标签："
    static let noTags = "无"
    static let categoryFieldLabel = "分类"
    static let categoryPickerLabel = "选择分类"
    static let tagsLabel = "标签（用逗号分隔）"
    static let tagsPrompt = "例如：周会, 排期"
    static let saveCategory = "保存分类与标签"
    static let savingCategory = "保存中…"
    static let reclassify = "重新归类"
    static let reclassifying = "重新归类中…"
    static let reclassifyTitle = "重新归类这条录音？"
    static let reclassifyConfirm = "重新归类"
    static let reclassifyMessage = "会清空手动分类与标签，让服务端按自动规则重新归类。"
    static let reclassifySubmitted = "已请求重新归类，稍后刷新查看结果"
    static let categoryRequired = "先选一个分类，标签会跟分类一起保存。"
    static let categorySaved = "已保存分类与标签"
    static let categoriesLoadErrorPrefix = "分类候选没读出来："
    static let privacyTitle = "隐私级别"
    static let privacyPrivate = "私密"
    static let privacyNormal = "普通"
    static let privacySecret = "机密"
    static let privacyHint = "私密内容不会推飞书；要发飞书先改成「普通」。"
    static let privacySavedPrefix = "隐私级别改为「"
    static let privacySavedSuffix = "」"
    static let publishTitle = "飞书推送"
    static let publishButton = "推送到飞书"
    static let publishNow = "立即推送"
    static let publishAgain = "再推一次"
    static let publishMakeNormal = "改成普通并推送"
    static let publishQueued = "已排队推送"
    static let publishing = "推送中…"
    static let publishUnknown = "这个服务端版本还不返回飞书推送状态。"
    static let publishUnknownShort = "状态未知"
    static let publishAtPrefix = "发布时间："
    static let publishDisabledMessage = "飞书推送未开启：请到设置里配置 webhook 后再推送。"
    static let publishNotReadyMessage = "整理稿还没生成，暂时不能推送。"
    static let publishPrivacyBlockedMessage = "当前隐私级别不允许推送飞书，先改成「普通」。"
    static let publishSettingsLink = "去设置 › 录音豆"
    static let publishLoading = "正在读取发布状态…"
    static let publishDisabledHint = "未配置飞书 webhook 时按钮保持不可用。"
    static let publishTitleFallback = "飞书推送"
    static let processingHint = "服务端仍在处理这条录音，页面会自动刷新。"
    static let transcriptTitle = "转写原文"
    static let noteTitle = "整理笔记"
    static let transcriptEmpty = "还没有转写原文。"
    static let noteEmpty = "还没有整理稿。"
    static let transcriptProcessing = "正在转写，稍后自动刷新…"
    static let noteProcessing = "正在整理，稍后自动刷新…"
    static let titleRequired = "标题不能为空。"
    static let titleTooLong = "标题最多 80 字，先删短一点。"
    static let unknownCategory = "这个分类服务端不认，换一个再试。"
    static let unknownPrivacy = "这个隐私级别服务端不认，重开这一页再试。"
    static let categoryAndTagsTogether = "分类和标签要一起保存，先选一个分类。"
    static let recordingNotFound = "这条录音在服务端已经找不到了，回列表刷新看看。"
    static let recordingPurged = "这条录音已被永久删除，回列表刷新看看。"
    static let categoryLoadFailedFallback = "分类候选暂时读不出来，可点刷新重试。"
    static let settingsHint = "去「设置 › 录音豆」检查连接与配置。"
    static let renameSaved = "已保存标题"
}

enum RBLibraryText {
    static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func dayKey(for date: Date) -> String {
        RBDate.dayKey(date)
    }

    static func dayLabel(for key: String) -> String {
        if key == "unknown" { return RBLibraryStrings.unknownDay }
        guard let date = RBDate.dayOnly.date(from: key) else { return key }
        if Calendar.current.isDateInToday(date) { return RBLibraryStrings.todayLabel }
        if Calendar.current.isDateInYesterday(date) { return RBLibraryStrings.yesterdayLabel }
        return RBDate.monthDayFormatter.string(from: date)
    }

    static func parsedTags(_ text: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        let parts = text.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "、" || $0 == "\n" })
        for part in parts {
            let tag = trimmed(String(part))
            guard !tag.isEmpty else { continue }
            guard seen.insert(tag.lowercased()).inserted else { continue }
            result.append(tag)
        }
        return result
    }

    static func categoryText(_ raw: String?) -> String {
        let value = trimmed(raw ?? "")
        return value.isEmpty ? RBDetailStrings.uncategorized : value
    }

    static func tagsText(_ tags: [String]?) -> String {
        let values = (tags ?? []).map { trimmed($0) }.filter { !$0.isEmpty }
        return values.isEmpty ? RBDetailStrings.noTags : values.map { "#\($0)" }.joined(separator: " ")
    }
}

// MARK: - 搜索模型与 API

struct RBLibrarySearchItem: Decodable {
    let recId: String?
    let title: String?
    let summary: String?
    let recordedAt: String?
    let category: String?
    let tags: [String]?
    let snippet: String?
    let privacy: String?
    let status: String?
    let lastError: String?
    let archivedAt: String?
    let deletedAt: String?
    let statusView: RBRecordingStatusView?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        recId = try c.decodeIfPresent(String.self, forKey: .recId)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        recordedAt = try c.decodeIfPresent(String.self, forKey: .recordedAt)
        category = try c.decodeIfPresent(String.self, forKey: .category)
        tags = try c.decodeIfPresent([String].self, forKey: .tags)
        snippet = try c.decodeIfPresent(String.self, forKey: .snippet)
        privacy = try c.decodeIfPresent(String.self, forKey: .privacy)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        archivedAt = try c.decodeIfPresent(String.self, forKey: .archivedAt)
        deletedAt = try c.decodeIfPresent(String.self, forKey: .deletedAt)
        statusView = try c.decodeIfPresent(RBRecordingStatusView.self, forKey: .statusView)
    }

    private enum CodingKeys: String, CodingKey {
        case recId, title, summary, recordedAt, category, tags, snippet
        case privacy, status, lastError, archivedAt, deletedAt, statusView
    }

    func toRecord() -> RBLibraryRecording? {
        let identifier = RBLibraryText.trimmed(recId ?? "")
        guard !identifier.isEmpty else { return nil }
        return RBLibraryRecording(
            id: identifier,
            recordedAt: recordedAt,
            status: status,
            lastError: lastError,
            title: title ?? "",
            summary: summary ?? "",
            category: category,
            tags: tags ?? [],
            archivedAt: archivedAt,
            deletedAt: deletedAt,
            privacy: privacy,
            statusView: statusView
        )
    }
}

struct RBLibrarySearchResponse: Decodable {
    let ok: Bool?
    let items: [RBLibrarySearchItem]?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        items = try c.decodeIfPresent([RBLibrarySearchItem].self, forKey: .items)
    }

    private enum CodingKeys: String, CodingKey {
        case ok, items
    }
}

struct RBLibrarySearchRecord: Identifiable, Equatable {
    let recording: RBLibraryRecording
    let snippet: String?

    var id: String { recording.id }
}

enum RBLibraryViewFilter: String, CaseIterable, Hashable {
    case active
    case archived
    case trash

    func titleText() -> String {
        switch self {
        case .active: return RBLibraryStrings.viewActive
        case .archived: return RBLibraryStrings.viewArchived
        case .trash: return RBLibraryStrings.viewTrash
        }
    }
}

enum RBLibraryCategoryFilter: Hashable {
    case all
    case unclassified
    case named(String)

    func titleText() -> String {
        switch self {
        case .all: return RBLibraryStrings.categoryAll
        case .unclassified: return RBLibraryStrings.categoryUnclassified
        case let .named(name): return name.isEmpty ? RBLibraryStrings.categoryUnclassified : name
        }
    }

    func chipIdentifier() -> String {
        switch self {
        case .all: return "recording.library.category.all"
        case .unclassified: return "recording.library.category.unclassified"
        case let .named(name): return "recording.library.category." + name
        }
    }

    func searchCategoryValue() -> String? {
        switch self {
        case .all: return nil
        case .unclassified: return ""
        case let .named(name): return name
        }
    }
}

enum RBLibraryExtraAPI {
    /// GET /search?q=&limit=&view=&category=（空 q 不请求，由调用方保证）。
    static func search(
        query: String,
        view: RBLibraryViewFilter,
        category: String?,
        limit: Int = 20
    ) async throws -> [RBLibrarySearchRecord] {
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "view", value: view.rawValue)
        ]
        if let category {
            queryItems.append(URLQueryItem(name: "category", value: category))
        }
        let data = try await RBAPIClient.data(path: "search", queryItems: queryItems)
        let response = try RBAPIClient.decode(RBLibrarySearchResponse.self, from: data)
        return (response.items ?? []).compactMap { item in
            guard let record = item.toRecord() else { return nil }
            let snippet = RBLibraryText.trimmed(item.snippet ?? "")
            return RBLibrarySearchRecord(recording: record, snippet: snippet.isEmpty ? nil : snippet)
        }
    }
}

// MARK: - 录音 tab 的「最近录音」入口

/// 录音 tab 根页的「最近录音」卡片入口：录完并上传后从这里进入列表/详情。
struct RBRecordingRecentCard: View {
    @ObservedObject private var store = RBRecordingLibraryStore.shared

    private var subtitle: String {
        if store.isLoading && store.recordings.isEmpty { return "正在加载…" }
        if let error = store.errorMessage, store.recordings.isEmpty { return error }
        if store.recordings.isEmpty { return "还没有已上传的录音" }
        let latest = store.recordings[0]
        return "\(store.recordings.count) 条 · 最新：\(latest.displayTitle)"
    }

    var body: some View {
        NavigationLink {
            RBRecordingLibraryListView()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "waveform")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.conduitAccent)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: RBRecordingStrings.libraryTitle)
                        .scaledFont(.subheadline.weight(.semibold))
                    Text(verbatim: subtitle)
                        .scaledFont(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .conduitGlassControl(cornerRadius: 20)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier("recording.library.entry")
        .task { await store.refresh() }
    }
}

// MARK: - 屏 23 全部录音

struct RBRecordingLibraryListView: View {
    private struct DayGroup: Identifiable {
        let key: String
        let label: String
        let rows: [RBLibrarySearchRecord]
        var id: String { key }
    }

    @State private var filter: RBLibraryViewFilter = .active
    @State private var loadedFilter: RBLibraryViewFilter? = nil
    @State private var items: [RBLibraryRecording] = []
    @State private var categories: [RBCategoryItem] = []
    @State private var unclassifiedCount = 0
    @State private var selectedCategory: RBLibraryCategoryFilter = .all
    @State private var query = ""
    @State private var searchResults: [RBLibrarySearchRecord]? = nil
    @State private var searchMessage: String? = nil
    @State private var searchTask: Task<Void, Never>? = nil
    @State private var isLoading = false
    @State private var hasLoadedOnce = false
    @State private var errorMessage: String? = nil
    @State private var pendingSoftDelete: RBLibraryRecording? = nil
    @State private var pendingPermanentDelete: RBLibraryRecording? = nil
    @State private var actionError: String? = nil
    @State private var notice: String? = nil
    @State private var noticeTask: Task<Void, Never>? = nil

    private var trimmedQuery: String {
        RBLibraryText.trimmed(query)
    }

    private var isSearchActive: Bool {
        !trimmedQuery.isEmpty
    }

    private var visibleRows: [RBLibrarySearchRecord] {
        let base: [RBLibrarySearchRecord]
        if isSearchActive {
            if let searchResults {
                base = searchResults
            } else {
                base = items
                    .filter { matchesLocalQuery($0, query: trimmedQuery) }
                    .map { RBLibrarySearchRecord(recording: $0, snippet: nil) }
            }
        } else {
            base = items.map { RBLibrarySearchRecord(recording: $0, snippet: nil) }
        }
        let filtered = base.filter { row in
            matchesCategory(row.recording)
        }
        return filtered.sorted { $0.recording.date > $1.recording.date }
    }

    private var groups: [DayGroup] {
        var order: [String] = []
        var buckets: [String: [RBLibrarySearchRecord]] = [:]
        for row in visibleRows {
            let key: String
            if let raw = row.recording.recordedAt, !RBLibraryText.trimmed(raw).isEmpty,
               let date = RBDate.parse(raw) {
                key = RBLibraryText.dayKey(for: date)
            } else {
                key = "unknown"
            }
            if buckets[key] == nil {
                buckets[key] = []
                order.append(key)
            }
            buckets[key]?.append(row)
        }
        return order.map { key in
            DayGroup(key: key, label: RBLibraryText.dayLabel(for: key), rows: buckets[key] ?? [])
        }
    }

    private var categoryNames: [String] {
        var names = categories.map { $0.name }
        if names.isEmpty {
            let derived = Set(items.compactMap { item -> String? in
                let value = RBLibraryText.trimmed(item.category ?? "")
                return value.isEmpty ? nil : value
            }).sorted()
            names = derived
        }
        if case let .named(current) = selectedCategory, !current.isEmpty, !names.contains(current) {
            names.append(current)
        }
        return names
    }

    private var showsUnclassifiedChip: Bool {
        if unclassifiedCount > 0 { return true }
        if case .unclassified = selectedCategory { return true }
        return items.contains { RBLibraryText.trimmed($0.category ?? "").isEmpty }
    }

    private var summaryText: String {
        RBLibraryStrings.summaryPrefix + "\(visibleRows.count)" + RBLibraryStrings.summarySuffix
    }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            VStack(spacing: 0) {
                controlsHeader
                listArea
            }
        }
        .navigationTitle(Text(verbatim: RBLibraryStrings.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await loadAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(Text(verbatim: RBLibraryStrings.refresh))
                .accessibilityIdentifier("recording.library.refresh")
            }
        }
        .task(id: filter) { await loadAll() }
        .onChange(of: query) { _, _ in scheduleSearch() }
        .onChange(of: selectedCategory) { _, _ in scheduleSearch() }
        .onDisappear {
            searchTask?.cancel()
            noticeTask?.cancel()
        }
        .confirmationDialog(
            RBLibraryStrings.softDeleteTitle,
            isPresented: softDeleteBinding,
            titleVisibility: .visible
        ) {
            Button(RBLibraryStrings.softDeleteConfirm, role: .destructive) {
                let target = pendingSoftDelete
                pendingSoftDelete = nil
                if let target { Task { await softDelete(target) } }
            }
            Button(RBLibraryStrings.cancel, role: .cancel) { pendingSoftDelete = nil }
        } message: {
            Text(verbatim: RBLibraryStrings.softDeleteMessage)
        }
        .confirmationDialog(
            RBLibraryStrings.permanentDeleteTitle,
            isPresented: permanentDeleteBinding,
            titleVisibility: .visible
        ) {
            Button(RBLibraryStrings.permanentDeleteConfirm, role: .destructive) {
                let target = pendingPermanentDelete
                pendingPermanentDelete = nil
                if let target { Task { await purge(target) } }
            }
            Button(RBLibraryStrings.cancel, role: .cancel) { pendingPermanentDelete = nil }
        } message: {
            Text(verbatim: RBLibraryStrings.permanentDeleteMessage)
        }
        .alert(RBLibraryStrings.actionFailedTitle, isPresented: actionErrorBinding) {
            Button(RBLibraryStrings.ok, role: .cancel) { actionError = nil }
        } message: {
            Text(verbatim: actionError ?? "")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.23")
    }

    // MARK: 顶部控件

    private var controlsHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            RBSegmentedChoice(
                items: RBLibraryViewFilter.allCases.map { (value: $0, title: $0.titleText()) },
                selection: $filter,
                identifier: "recording.library.view"
            )
            TextField(RBRecordingStrings.librarySearchPrompt, text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .scaledFont(.subheadline)
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityIdentifier("recording.library.search")
            categoryChips
            HStack(spacing: 8) {
                Text(verbatim: summaryText)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("recording.library.summary")
                Spacer(minLength: 4)
                if isSearchActive {
                    Button {
                        query = ""
                    } label: {
                        Text(verbatim: RBLibraryStrings.clearSearch)
                            .scaledFont(.caption.weight(.semibold))
                            .foregroundStyle(Color.conduitAccent)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityIdentifier("recording.library.clearSearch")
                }
            }
            if let searchMessage, !searchMessage.isEmpty, isSearchActive {
                Text(verbatim: searchMessage)
                    .scaledFont(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("recording.library.searchStatus")
            }
            if let errorMessage, !errorMessage.isEmpty, !items.isEmpty {
                RBErrorBanner(
                    message: errorMessage,
                    onRetry: { Task { await loadAll() } },
                    identifier: "recording.library.error"
                )
            }
            if let notice, !notice.isEmpty {
                Text(verbatim: notice)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("recording.library.notice")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(.all)
                ForEach(categoryNames, id: \.self) { name in
                    categoryChip(.named(name))
                }
                if showsUnclassifiedChip {
                    categoryChip(.unclassified)
                }
            }
            .padding(.vertical, 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recording.library.categoryChips")
    }

    private func categoryChip(_ item: RBLibraryCategoryFilter) -> some View {
        let selected = selectedCategory == item
        return Button {
            selectedCategory = item
        } label: {
            Text(verbatim: item.titleText())
                .scaledFont(.caption.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(
                    Capsule().fill(selected ? Color.conduitAccent.opacity(0.18) : Color.primary.opacity(0.05))
                )
                .overlay(
                    Capsule().strokeBorder(selected ? Color.conduitAccent.opacity(0.45) : Color.clear, lineWidth: 0.8)
                )
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier(item.chipIdentifier())
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    // MARK: 列表

    private var listArea: some View {
        List {
            if isLoading && items.isEmpty && searchResults == nil && !hasLoadedOnce {
                listStateRow(
                    RBStateView(
                        kind: .loading,
                        title: RBLibraryStrings.loadingTitle,
                        identifier: "recording.library.loading"
                    )
                )
            } else if let errorMessage, items.isEmpty, !isSearchActive {
                listStateRow(
                    RBStateView(
                        kind: .error,
                        title: RBLibraryStrings.actionFailedTitle,
                        message: errorMessage,
                        actionTitle: RBLibraryStrings.retry,
                        action: { Task { await loadAll() } },
                        identifier: "recording.library.emptyError"
                    )
                )
            } else if visibleRows.isEmpty {
                listStateRow(emptyStateView)
            } else {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.rows) { row in
                            rowLink(row)
                        }
                    } header: {
                        groupHeader(group)
                    }
                }
                listStateRow(
                    Text(verbatim: RBLibraryStrings.listHint)
                        .scaledFont(.caption)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .padding(.top, 4)
                        .accessibilityIdentifier("recording.library.hint")
                )
            }
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await loadAll() }
    }

    private var emptyStateView: some View {
        if isSearchActive {
            return AnyView(
                RBStateView(
                    kind: .empty,
                    title: RBLibraryStrings.searchEmptyTitle,
                    message: RBLibraryStrings.searchEmptyMessage,
                    actionTitle: RBLibraryStrings.clearSearch,
                    action: { query = "" },
                    identifier: "recording.library.emptySearch"
                )
            )
        }
        if selectedCategory != .all || filter != .active {
            return AnyView(
                RBStateView(
                    kind: .empty,
                    title: RBLibraryStrings.emptyFilteredTitle,
                    message: RBLibraryStrings.emptyFilteredMessage,
                    actionTitle: RBLibraryStrings.resetFilters,
                    action: { resetFilters() },
                    identifier: "recording.library.emptyFiltered"
                )
            )
        }
        return AnyView(
            RBStateView(
                kind: .empty,
                title: RBLibraryStrings.emptyTitle,
                message: RBLibraryStrings.emptyMessage,
                actionTitle: RBLibraryStrings.refresh,
                action: { Task { await loadAll() } },
                identifier: "recording.library.empty"
            )
        )
    }

    private func listStateRow<Content: View>(_ content: Content) -> some View {
        content
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    private func groupHeader(_ group: DayGroup) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: group.label)
                .scaledFont(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            Text(verbatim: "\(group.rows.count)" + RBLibraryStrings.countSuffix)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
        }
        .textCase(nil)
        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 4, trailing: 16))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("recording.library.group")
    }

    private func rowLink(_ row: RBLibrarySearchRecord) -> some View {
        let recording = row.recording
        return NavigationLink {
            RBRecordingDetailView(
                recording: recording,
                onRecordingUpdated: { updated in handleUpdated(updated) },
                onDeleted: { id in handleDeleted(id) }
            )
        } label: {
            RBLibraryRowView(recording: recording, snippet: row.snippet)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier("recording.library.item")
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            leadingSwipes(recording)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            trailingSwipes(recording)
        }
        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    @ViewBuilder
    private func leadingSwipes(_ recording: RBLibraryRecording) -> some View {
        if filter == .trash || recording.isDeleted {
            Button {
                Task { await restore(recording) }
            } label: {
                Label {
                    Text(verbatim: RBLibraryStrings.restore)
                } icon: {
                    Image(systemName: "arrow.uturn.backward")
                }
            }
            .tint(.green)
            .accessibilityIdentifier("recording.library.swipe.restore")
        }
    }

    @ViewBuilder
    private func trailingSwipes(_ recording: RBLibraryRecording) -> some View {
        if filter == .trash || recording.isDeleted {
            Button(role: .destructive) {
                pendingPermanentDelete = recording
            } label: {
                Label {
                    Text(verbatim: RBLibraryStrings.permanentDelete)
                } icon: {
                    Image(systemName: "trash.slash")
                }
            }
            .tint(.red)
            .accessibilityIdentifier("recording.library.swipe.purge")
        } else {
            Button {
                Task { await toggleArchive(recording) }
            } label: {
                Label {
                    Text(verbatim: recording.isArchived ? RBLibraryStrings.unarchive : RBLibraryStrings.archive)
                } icon: {
                    Image(systemName: recording.isArchived ? "tray.and.arrow.up" : "archivebox")
                }
            }
            .tint(Color.conduitAccent)
            .accessibilityIdentifier("recording.library.swipe.archive")
            Button(role: .destructive) {
                pendingSoftDelete = recording
            } label: {
                Label {
                    Text(verbatim: RBLibraryStrings.softDelete)
                } icon: {
                    Image(systemName: "trash")
                }
            }
            .tint(.orange)
            .accessibilityIdentifier("recording.library.swipe.delete")
        }
    }

    // MARK: 绑定与筛选

    private var softDeleteBinding: Binding<Bool> {
        Binding(
            get: { pendingSoftDelete != nil },
            set: { if !$0 { pendingSoftDelete = nil } }
        )
    }

    private var permanentDeleteBinding: Binding<Bool> {
        Binding(
            get: { pendingPermanentDelete != nil },
            set: { if !$0 { pendingPermanentDelete = nil } }
        )
    }

    private var actionErrorBinding: Binding<Bool> {
        Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )
    }

    private func matchesLocalQuery(_ recording: RBLibraryRecording, query: String) -> Bool {
        let q = query.lowercased()
        return recording.displayTitle.lowercased().contains(q)
            || (recording.category ?? "").lowercased().contains(q)
            || (recording.summary ?? "").lowercased().contains(q)
    }

    private func matchesCategory(_ recording: RBLibraryRecording) -> Bool {
        switch selectedCategory {
        case .all:
            return true
        case .unclassified:
            return RBLibraryText.trimmed(recording.category ?? "").isEmpty
        case let .named(name):
            return RBLibraryText.trimmed(recording.category ?? "") == name
        }
    }

    private func matchesFilter(_ recording: RBLibraryRecording) -> Bool {
        switch filter {
        case .active: return !recording.isArchived && !recording.isDeleted
        case .archived: return recording.isArchived && !recording.isDeleted
        case .trash: return recording.isDeleted
        }
    }

    private func resetFilters() {
        filter = .active
        selectedCategory = .all
        query = ""
    }

    // MARK: 取数与搜索

    @MainActor
    private func loadAll() async {
        let requestedFilter = filter
        if loadedFilter == requestedFilter && isLoading { return }
        if loadedFilter != requestedFilter {
            items = []
            searchResults = nil
            searchMessage = nil
            errorMessage = nil
            hasLoadedOnce = false
            loadedFilter = requestedFilter
        }
        isLoading = true
        defer {
            if requestedFilter == filter { isLoading = false }
        }
        if isSearchActive { searchMessage = nil }
        do {
            let fresh = try await RBRecordingLibraryAPI.list(view: requestedFilter.rawValue)
            guard requestedFilter == filter else { return }
            items = fresh
            errorMessage = nil
            hasLoadedOnce = true
        } catch is CancellationError {
            return
        } catch {
            guard requestedFilter == filter else { return }
            if items.isEmpty {
                errorMessage = error.localizedDescription
            }
        }
        if let response = try? await RBRecordingLibraryAPI.categories(view: requestedFilter.rawValue),
           requestedFilter == filter {
            categories = response.items ?? []
            unclassifiedCount = response.unclassified ?? 0
        }
        if isSearchActive {
            await runSearch(text: trimmedQuery)
        }
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        let text = trimmedQuery
        guard !text.isEmpty else {
            searchResults = nil
            searchMessage = nil
            return
        }
        searchTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await runSearch(text: text)
        }
    }

    @MainActor
    private func runSearch(text: String) async {
        guard !text.isEmpty else {
            searchResults = nil
            searchMessage = nil
            return
        }
        do {
            let results = try await RBLibraryExtraAPI.search(
                query: text,
                view: filter,
                category: selectedCategory.searchCategoryValue()
            )
            guard text == trimmedQuery else { return }
            searchResults = results
            searchMessage = nil
        } catch is CancellationError {
        } catch let api as RBAPIError where api.isNotFound {
            guard text == trimmedQuery else { return }
            searchResults = nil
            searchMessage = RBLibraryStrings.statusSearchUnsupported
        } catch {
            guard text == trimmedQuery else { return }
            searchResults = nil
            searchMessage = RBLibraryStrings.statusSearchFailedPrefix + error.localizedDescription
        }
    }

    // MARK: 操作

    private func handleUpdated(_ updated: RBLibraryRecording) {
        if let index = items.firstIndex(where: { $0.id == updated.id }) {
            if matchesFilter(updated) {
                items[index] = updated
            } else {
                items.remove(at: index)
            }
        }
        if let index = searchResults?.firstIndex(where: { $0.recording.id == updated.id }) {
            let old = searchResults?[index]
            searchResults?[index] = RBLibrarySearchRecord(recording: updated, snippet: old?.snippet)
        }
    }

    private func handleDeleted(_ id: String) {
        items.removeAll { $0.id == id }
        searchResults?.removeAll { $0.recording.id == id }
        RBRecordingLibraryStore.shared.remove(id: id)
    }

    @MainActor
    private func toggleArchive(_ recording: RBLibraryRecording) async {
        do {
            let target = !recording.isArchived
            let updated = try await RBRecordingLibraryAPI.setArchived(id: recording.id, archived: target)
            handleUpdated(updated)
            if !matchesFilter(updated) { RBRecordingLibraryStore.shared.remove(id: updated.id) }
            setNotice(target ? RBLibraryStrings.archivedNotice : RBLibraryStrings.unarchivedNotice)
        } catch {
            actionError = error.localizedDescription
        }
    }

    @MainActor
    private func softDelete(_ recording: RBLibraryRecording) async {
        do {
            let updated = try await RBRecordingLibraryAPI.softDelete(id: recording.id)
            handleUpdated(updated)
            if filter != .trash { RBRecordingLibraryStore.shared.remove(id: updated.id) }
            setNotice(RBLibraryStrings.softDeletedNotice)
        } catch {
            actionError = error.localizedDescription
        }
    }

    @MainActor
    private func restore(_ recording: RBLibraryRecording) async {
        do {
            let updated = try await RBRecordingLibraryAPI.restore(id: recording.id)
            handleUpdated(updated)
            if filter == .trash { RBRecordingLibraryStore.shared.remove(id: updated.id) }
            setNotice(RBLibraryStrings.restoredNotice)
        } catch {
            actionError = error.localizedDescription
        }
    }

    @MainActor
    private func purge(_ recording: RBLibraryRecording) async {
        do {
            try await RBRecordingLibraryAPI.delete(id: recording.id, permanent: true)
            handleDeleted(recording.id)
            setNotice(RBLibraryStrings.permanentDeletedNotice)
        } catch {
            actionError = error.localizedDescription
        }
    }

    @MainActor
    private func setNotice(_ text: String) {
        noticeTask?.cancel()
        withAnimation(.easeOut(duration: 0.15)) { notice = text }
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                if notice == text { notice = nil }
            }
        }
    }
}

// MARK: - 列表行

private struct RBLibraryRowView: View {
    let recording: RBLibraryRecording
    let snippet: String?

    private var statusText: String {
        if let label = recording.statusView?.label, !label.isEmpty { return label }
        return recording.statusName
    }

    private var statusTint: Color {
        switch recording.statusStage {
        case "done", "summarized": return .green
        case "failed": return .orange
        case "summarizing", "transcribing", "transcribed": return .yellow
        default: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: recording.displayTitle)
                    .scaledFont(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(verbatim: statusText)
                    .scaledFont(.caption2.weight(.semibold))
                    .foregroundStyle(statusTint)
            }
            HStack(spacing: 10) {
                if recording.durationMs != nil || recording.durationSeconds != nil {
                    Label {
                        Text(verbatim: recording.durationText)
                    } icon: {
                        Image(systemName: "clock")
                    }
                }
                Label {
                    Text(verbatim: RBUI.dateText(recording.recordedAt))
                } icon: {
                    Image(systemName: "calendar")
                }
                if let category = recording.category, !category.isEmpty {
                    Label {
                        Text(verbatim: category)
                    } icon: {
                        Image(systemName: "tag")
                    }
                }
            }
            .scaledFont(.caption)
            .foregroundStyle(.secondary)
            if let snippet, !snippet.isEmpty {
                Text(verbatim: snippet)
                    .scaledFont(.footnote)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .accessibilityIdentifier("recording.library.snippet")
            } else if let summary = recording.summary, !summary.isEmpty {
                Text(verbatim: summary)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            } else if let error = recording.errorText {
                Text(verbatim: error)
                    .scaledFont(.footnote)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
            if let tags = recording.tags, !tags.isEmpty {
                Text(verbatim: tags.map { "#\($0)" }.joined(separator: " "))
                    .scaledFont(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if recording.isArchived, !recording.isDeleted {
                RBBadgeView(text: RBLibraryStrings.viewArchived, tint: .secondary)
            } else if recording.isDeleted {
                RBBadgeView(text: RBLibraryStrings.viewTrash, tint: .orange)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 18, interactive: false)
    }
}

// MARK: - 屏 02 详情

struct RBRecordingDetailView: View {
    let recording: RBLibraryRecording
    private let onRecordingUpdated: ((RBLibraryRecording) -> Void)?
    private let onDeleted: ((String) -> Void)?

    @ObservedObject private var store = RBRecordingLibraryStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var detail: RBLibraryRecording? = nil
    @State private var transcript: String? = nil
    @State private var note: String? = nil
    @State private var errorMessage: String? = nil
    @State private var isLoading = false
    @State private var hasLoadedOnce = false
    @State private var titleDraft = ""
    @State private var showingRename = false
    @State private var showingDelete = false
    @State private var player: AVPlayer? = nil
    @State private var isPlaying = false
    @State private var playbackError: String? = nil

    // 分类 / 标签
    @State private var categories: [RBCategoryItem] = []
    @State private var categoriesError: String? = nil
    @State private var categoryDraft = ""
    @State private var tagsDraft = ""
    @State private var syncedCategoryDraft = ""
    @State private var syncedTagsDraft = ""
    @State private var isSavingCategory = false
    @State private var categoryNotice: String? = nil
    @State private var categoryError: String? = nil

    // 隐私
    @State private var privacyOverride: String? = nil
    @State private var isSavingPrivacy = false
    @State private var privacyError: String? = nil

    // 飞书推送
    @State private var publishError: String? = nil
    @State private var isPublishing = false
    @State private var publishNotice: String? = nil

    // 重转写 / 重归类
    @State private var isRetranscribing = false
    @State private var transcribeNotice: String? = nil
    @State private var transcribeError: String? = nil
    @State private var isReclassifying = false
    @State private var reclassifyNotice: String? = nil
    @State private var reclassifyError: String? = nil
    @State private var showingRetranscribeConfirm = false
    @State private var showingReclassifyConfirm = false

    // 其他
    @State private var linkedRecordingId: String? = nil
    @State private var generalNotice: String? = nil
    @State private var noticeTask: Task<Void, Never>? = nil

    init(
        recording: RBLibraryRecording,
        onRecordingUpdated: ((RBLibraryRecording) -> Void)? = nil,
        onDeleted: ((String) -> Void)? = nil
    ) {
        self.recording = recording
        self.onRecordingUpdated = onRecordingUpdated
        self.onDeleted = onDeleted
    }

    private var current: RBLibraryRecording { detail ?? recording }

    private var currentPrivacy: String {
        privacyOverride ?? current.privacy ?? current.publishView?.privacy ?? "private"
    }

    private var draftsDirty: Bool {
        categoryDraft != syncedCategoryDraft || tagsDraft != syncedTagsDraft
    }

    private var categoryOptions: [String] {
        var names = categories.map { $0.name }
        let existing = RBLibraryText.trimmed(current.category ?? "")
        if !existing.isEmpty, !names.contains(existing) { names.append(existing) }
        let draft = RBLibraryText.trimmed(categoryDraft)
        if !draft.isEmpty, !names.contains(draft) { names.append(draft) }
        return names
    }

    var body: some View {
        ZStack {
            ConduitBackdrop(drifts: false)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerCard
                    playbackCard
                    if let errorMessage {
                        RBErrorBanner(
                            message: errorMessage,
                            onRetry: { Task { await loadOnce() } },
                            identifier: "recording.detail.error"
                        )
                    }
                    if let generalNotice, !generalNotice.isEmpty {
                        noticeRow(generalNotice, identifier: "recording.detail.notice")
                    }
                    if current.isProcessing {
                        processingRow
                    }
                    actionsCard
                    classificationCard
                    privacyCard
                    publishCard
                    sectionCard(
                        title: RBDetailStrings.transcriptTitle,
                        symbol: "text.alignleft",
                        identifier: "recording.detail.transcript",
                        text: transcript,
                        empty: current.isProcessing ? RBDetailStrings.transcriptProcessing : RBDetailStrings.transcriptEmpty
                    )
                    sectionCard(
                        title: RBDetailStrings.noteTitle,
                        symbol: "doc.richtext",
                        identifier: "recording.detail.note",
                        text: note ?? current.summary,
                        empty: current.isProcessing ? RBDetailStrings.noteProcessing : RBDetailStrings.noteEmpty
                    )
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .navigationTitle(Text(verbatim: RBRecordingStrings.detailTitle))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Task { await loadOnce() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(Text(verbatim: RBRecordingStrings.libraryRefresh))
                .accessibilityIdentifier("recording.detail.refresh")
                Button {
                    titleDraft = current.displayTitle
                    showingRename = true
                } label: {
                    Text(verbatim: RBRecordingStrings.detailRename)
                }
                .accessibilityIdentifier("recording.detail.rename")
                Menu {
                    Button(role: .destructive) {
                        showingDelete = true
                    } label: {
                        Label {
                            Text(verbatim: RBRecordingStrings.detailDeleteMenu)
                        } icon: {
                            Image(systemName: "trash")
                        }
                    }
                    .accessibilityIdentifier("recording.detail.delete")
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel(Text(verbatim: RBRecordingStrings.detailMore))
            }
        }
        .alert(RBRecordingStrings.detailRenameTitle, isPresented: $showingRename) {
            TextField(RBRecordingStrings.detailRenameField, text: $titleDraft)
                .accessibilityIdentifier("recording.detail.renameField")
            Button(RBRecordingStrings.cancel, role: .cancel) {}
            Button(RBRecordingStrings.save) { Task { await rename() } }
        } message: {
            Text(verbatim: RBRecordingStrings.detailRenameMessage)
        }
        .confirmationDialog(
            RBRecordingStrings.detailDeleteTitle,
            isPresented: $showingDelete,
            titleVisibility: .visible
        ) {
            Button(RBRecordingStrings.detailDeleteConfirm, role: .destructive) { Task { await deletePermanent() } }
            Button(RBRecordingStrings.cancel, role: .cancel) {}
        } message: {
            Text(verbatim: RBRecordingStrings.detailDeleteMessage)
        }
        .confirmationDialog(
            RBDetailStrings.retranscribeTitle,
            isPresented: $showingRetranscribeConfirm,
            titleVisibility: .visible
        ) {
            Button(RBDetailStrings.retranscribeConfirm, role: .destructive) { Task { await retranscribe() } }
            Button(RBRecordingStrings.cancel, role: .cancel) {}
        } message: {
            Text(verbatim: RBDetailStrings.retranscribeMessage)
        }
        .confirmationDialog(
            RBDetailStrings.reclassifyTitle,
            isPresented: $showingReclassifyConfirm,
            titleVisibility: .visible
        ) {
            Button(RBDetailStrings.reclassifyConfirm, role: .destructive) { Task { await reclassify() } }
            Button(RBRecordingStrings.cancel, role: .cancel) {}
        } message: {
            Text(verbatim: RBDetailStrings.reclassifyMessage)
        }
        .navigationDestination(item: $linkedRecordingId) { id in
            RBRecordingDetailView(recording: RBLibraryRecording(id: id))
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            RBRecordingFollowUp(
                recordingId: current.id,
                context: RBFollowUpContext(recordingId: current.id),
                onOpenRecording: { id in linkedRecordingId = id },
                onOpenSettings: { setGeneralNotice(RBDetailStrings.settingsHint) }
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .task { await loadAndPoll() }
        .onDisappear {
            player?.pause()
            isPlaying = false
            noticeTask?.cancel()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.02")
    }

    // MARK: 头部与回放

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: current.displayTitle)
                .scaledFont(.title3.weight(.semibold))
                .accessibilityIdentifier("recording.detail.title")
            HStack(spacing: 10) {
                Label {
                    Text(verbatim: current.durationText)
                } icon: {
                    Image(systemName: "clock")
                }
                Label {
                    Text(verbatim: current.statusName)
                } icon: {
                    Image(systemName: "checkmark.circle")
                }
                if let category = current.category, !category.isEmpty {
                    Label {
                        Text(verbatim: category)
                    } icon: {
                        Image(systemName: "tag")
                    }
                }
                RBBadgeView(
                    text: RBRecordingText.privacyName(currentPrivacy),
                    tint: currentPrivacy == "secret" ? .red : (currentPrivacy == "normal" ? .secondary : .orange)
                )
            }
            .scaledFont(.caption)
            .foregroundStyle(.secondary)
            if let tags = current.tags, !tags.isEmpty {
                Text(verbatim: RBLibraryText.tagsText(tags))
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error = current.errorText {
                Text(verbatim: error)
                    .scaledFont(.footnote)
                    .foregroundStyle(.orange)
            }
            Text(verbatim: "ID：\(current.id)")
                .scaledFont(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 20, interactive: false)
    }

    private var playbackCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                togglePlayback()
            } label: {
                Label {
                    Text(verbatim: isPlaying ? RBRecordingStrings.pause : RBRecordingStrings.play)
                } icon: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                }
                .scaledFont(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(PressableButtonStyle())
            .conduitGlassControl(cornerRadius: 16)
            .accessibilityIdentifier("recording.detail.play")
            if let playbackError {
                Text(verbatim: playbackError)
                    .scaledFont(.footnote)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("recording.detail.playbackError")
            }
            Text(verbatim: "音频经 Hermes 代理流式播放（不直连 Mac）。")
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 20, interactive: false)
    }

    private var processingRow: some View {
        HStack(spacing: 8) {
            ProgressView()
            Text(verbatim: RBDetailStrings.processingHint)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("recording.detail.processing")
    }

    private func noticeRow(_ text: String, identifier: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    // MARK: 去向与操作

    private var actionsCard: some View {
        RBCardBox {
            RBSectionHeader(title: RBDetailStrings.actionEntriesTitle, identifier: "recording.detail.actions.title")
            NavigationLink {
                RBIdeaChatView(ideaId: current.id, ideaTitle: current.displayTitle)
            } label: {
                actionRow(title: RBDetailStrings.ideaChat, symbol: "bubble.left.and.bubble.right")
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityIdentifier("recording.detail.ideaChat")

            NavigationLink {
                RBShareView(recording: current)
            } label: {
                actionRow(title: RBDetailStrings.share, symbol: "square.and.arrow.up.on.square")
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityIdentifier("recording.detail.share")

            NavigationLink {
                RBExportView(initialRecordingId: current.id)
            } label: {
                actionRow(title: RBDetailStrings.export, symbol: "square.and.arrow.down")
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityIdentifier("recording.detail.export")

            Button {
                showingRetranscribeConfirm = true
            } label: {
                actionRow(
                    title: isRetranscribing ? RBDetailStrings.retranscribing : RBDetailStrings.retranscribe,
                    symbol: "arrow.triangle.2.circlepath"
                )
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(isRetranscribing)
            .accessibilityIdentifier("recording.detail.retranscribe")

            if let transcribeNotice, !transcribeNotice.isEmpty {
                Text(verbatim: transcribeNotice)
                    .scaledFont(.caption)
                    .foregroundStyle(.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("recording.detail.transcribeNotice")
            }
            if let transcribeError, !transcribeError.isEmpty {
                Text(verbatim: transcribeError)
                    .scaledFont(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("recording.detail.transcribeError")
            }
        }
    }

    private func actionRow(title: String, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.conduitAccent)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(verbatim: title)
                .scaledFont(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 42)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: 分类与标签

    private var classificationCard: some View {
        RBCardBox {
            RBSectionHeader(
                title: RBDetailStrings.categoriesTitle,
                trailing: RBLibraryText.categoryText(current.category),
                identifier: "recording.detail.classification"
            )
            Text(verbatim: RBDetailStrings.currentCategoryPrefix + RBLibraryText.categoryText(current.category))
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
            Text(verbatim: RBDetailStrings.currentTagsPrefix + RBLibraryText.tagsText(current.tags))
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
            if let categoriesError, !categoriesError.isEmpty {
                Text(verbatim: RBDetailStrings.categoriesLoadErrorPrefix + categoriesError)
                    .scaledFont(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("recording.detail.categoriesError")
            }
            HStack(spacing: 10) {
                Text(verbatim: RBDetailStrings.categoryFieldLabel)
                    .scaledFont(.footnote.weight(.semibold))
                Picker(RBDetailStrings.categoryPickerLabel, selection: $categoryDraft) {
                    Text(verbatim: RBDetailStrings.uncategorized).tag("")
                    ForEach(categoryOptions, id: \.self) { name in
                        Text(verbatim: name).tag(name)
                    }
                }
                .pickerStyle(.menu)
                .tint(Color.conduitAccent)
                .accessibilityIdentifier("recording.detail.categoryPicker")
                Spacer(minLength: 4)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: RBDetailStrings.tagsLabel)
                    .scaledFont(.footnote.weight(.semibold))
                TextField(RBDetailStrings.tagsPrompt, text: $tagsDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .scaledFont(.footnote)
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityIdentifier("recording.detail.tagsField")
                let parsed = RBLibraryText.parsedTags(tagsDraft)
                if !parsed.isEmpty {
                    Text(verbatim: parsed.map { "#\($0)" }.joined(separator: " "))
                        .scaledFont(.caption)
                        .foregroundStyle(Color.conduitAccent)
                        .lineLimit(2)
                }
            }
            if let categoryError, !categoryError.isEmpty {
                Text(verbatim: categoryError)
                    .scaledFont(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("recording.detail.categoryError")
            }
            if let categoryNotice, !categoryNotice.isEmpty {
                Text(verbatim: categoryNotice)
                    .scaledFont(.caption)
                    .foregroundStyle(.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("recording.detail.categoryNotice")
            }
            HStack(spacing: 8) {
                Button {
                    Task { await saveCategoryAndTags() }
                } label: {
                    Text(verbatim: isSavingCategory ? RBDetailStrings.savingCategory : RBDetailStrings.saveCategory)
                        .scaledFont(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(isSavingCategory ? Color.secondary.opacity(0.5) : Color.conduitAccent)
                        )
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(isSavingCategory)
                .accessibilityIdentifier("recording.detail.categorySave")

                Button {
                    showingReclassifyConfirm = true
                } label: {
                    Text(verbatim: isReclassifying ? RBDetailStrings.reclassifying : RBDetailStrings.reclassify)
                        .scaledFont(.footnote.weight(.semibold))
                        .foregroundStyle(Color.conduitAccent)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 40)
                }
                .buttonStyle(PressableButtonStyle())
                .conduitGlassControl(cornerRadius: 16, tint: Color.conduitAccent.opacity(0.12))
                .disabled(isReclassifying || isSavingCategory)
                .accessibilityIdentifier("recording.detail.reclassify")
            }
            if let reclassifyNotice, !reclassifyNotice.isEmpty {
                Text(verbatim: reclassifyNotice)
                    .scaledFont(.caption)
                    .foregroundStyle(.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("recording.detail.reclassifyNotice")
            }
            if let reclassifyError, !reclassifyError.isEmpty {
                Text(verbatim: reclassifyError)
                    .scaledFont(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("recording.detail.reclassifyError")
            }
        }
    }

    // MARK: 隐私

    private var privacyCard: some View {
        RBCardBox {
            RBSectionHeader(
                title: RBDetailStrings.privacyTitle,
                trailing: RBRecordingText.privacyName(currentPrivacy),
                identifier: "recording.detail.privacy"
            )
            Picker(RBDetailStrings.privacyTitle, selection: privacyBinding) {
                Text(verbatim: RBDetailStrings.privacyPrivate).tag("private")
                Text(verbatim: RBDetailStrings.privacyNormal).tag("normal")
                Text(verbatim: RBDetailStrings.privacySecret).tag("secret")
            }
            .pickerStyle(.segmented)
            .disabled(isSavingPrivacy)
            .accessibilityIdentifier("recording.detail.privacyPicker")
            Text(verbatim: RBDetailStrings.privacyHint)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let privacyError, !privacyError.isEmpty {
                Text(verbatim: privacyError)
                    .scaledFont(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("recording.detail.privacyError")
            }
        }
    }

    private var privacyBinding: Binding<String> {
        Binding(
            get: { currentPrivacy },
            set: { level in
                guard level != currentPrivacy else { return }
                let previous = currentPrivacy
                privacyOverride = level
                privacyError = nil
                Task { await savePrivacy(level, previous: previous) }
            }
        )
    }

    // MARK: 飞书推送

    private var publishCard: some View {
        RBCardBox {
            RBSectionHeader(
                title: RBDetailStrings.publishTitle,
                trailing: publishStatusLabel,
                identifier: "recording.detail.publish"
            )
            if let view = current.publishView {
                publishBody(view)
            } else if isLoading && !hasLoadedOnce {
                Text(verbatim: RBDetailStrings.publishLoading)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text(verbatim: RBDetailStrings.publishUnknown)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("recording.detail.publishStatus")
                publishButton(title: RBDetailStrings.publishButton, disabled: isPublishing) {
                    Task { await publishNow(makeNormalFirst: false) }
                }
            }
            if let publishNotice, !publishNotice.isEmpty {
                Text(verbatim: publishNotice)
                    .scaledFont(.caption)
                    .foregroundStyle(.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("recording.detail.publishNotice")
            }
            if let publishError, !publishError.isEmpty {
                Text(verbatim: publishError)
                    .scaledFont(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("recording.detail.publishError")
                if publishError == RBDetailStrings.publishDisabledMessage,
                   (current.publishView?.status ?? "").lowercased() != "disabled" {
                    NavigationLink {
                        RBRecordingSettingsView()
                    } label: {
                        Text(verbatim: RBDetailStrings.publishSettingsLink)
                            .scaledFont(.footnote.weight(.semibold))
                            .foregroundStyle(Color.conduitAccent)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .conduitGlassControl(cornerRadius: 16, tint: Color.conduitAccent.opacity(0.12))
                    .accessibilityIdentifier("recording.detail.publishSettings")
                }
            }
        }
    }

    private var publishStatusLabel: String {
        if let label = current.publishView?.label, !label.isEmpty { return label }
        return RBDetailStrings.publishUnknownShort
    }

    @ViewBuilder
    private func publishBody(_ view: RBRecordingPublishView) -> some View {
        let status = (view.status ?? "").lowercased()
        Text(verbatim: view.label ?? RBDetailStrings.publishUnknownShort)
            .scaledFont(.subheadline.weight(.semibold))
            .foregroundStyle(status == "published" ? .green : .primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("recording.detail.publishStatus")
        if let detail = view.detail, !detail.isEmpty {
            Text(verbatim: detail)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let hint = view.hint, !hint.isEmpty {
            Text(verbatim: hint)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if status == "published", let at = view.at, !at.isEmpty {
            Text(verbatim: RBDetailStrings.publishAtPrefix + RBUI.dateText(at))
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        switch status {
        case "disabled":
            Text(verbatim: RBDetailStrings.publishDisabledHint)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            publishButton(title: RBDetailStrings.publishButton, disabled: true) {}
            NavigationLink {
                RBRecordingSettingsView()
            } label: {
                Text(verbatim: RBDetailStrings.publishSettingsLink)
                    .scaledFont(.footnote.weight(.semibold))
                    .foregroundStyle(Color.conduitAccent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
            }
            .buttonStyle(PressableButtonStyle())
            .conduitGlassControl(cornerRadius: 16, tint: Color.conduitAccent.opacity(0.12))
            .accessibilityIdentifier("recording.detail.publishSettings")
        case "not_ready":
            publishButton(title: RBDetailStrings.publishButton, disabled: true) {}
        case "privacy_skipped":
            publishButton(title: RBDetailStrings.publishMakeNormal, disabled: isPublishing) {
                Task { await publishNow(makeNormalFirst: true) }
            }
        case "published":
            publishButton(title: RBDetailStrings.publishAgain, disabled: isPublishing) {
                Task { await publishNow(makeNormalFirst: false) }
            }
        default:
            publishButton(
                title: status == "pending" ? RBDetailStrings.publishButton : RBDetailStrings.publishNow,
                disabled: isPublishing
            ) {
                Task { await publishNow(makeNormalFirst: false) }
            }
        }
    }

    private func publishButton(title: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isPublishing {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                }
                Text(verbatim: isPublishing ? RBDetailStrings.publishing : title)
                    .scaledFont(.footnote.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(disabled ? Color.secondary.opacity(0.5) : Color.conduitAccent)
            )
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(disabled || isPublishing)
        .accessibilityIdentifier("recording.detail.publishButton")
    }

    // MARK: 原文 / 整理稿

    private func sectionCard(
        title: String,
        symbol: String,
        identifier: String,
        text: String?,
        empty: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(verbatim: title)
            } icon: {
                Image(systemName: symbol)
            }
            .scaledFont(.subheadline.weight(.semibold))
            if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(verbatim: text)
                    .scaledFont(.footnote)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier(identifier + ".content")
            } else {
                Text(verbatim: empty)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 20, interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    // MARK: 取数与动作

    @MainActor
    private func loadAndPoll() async {
        for attempt in 0..<20 {
            await loadOnce()
            if Task.isCancelled { return }
            guard let detail else { return }
            let ready = !detail.isProcessing && (transcript != nil || note != nil || detail.errorText != nil)
            if ready || attempt == 19 { return }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    @MainActor
    private func loadOnce() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let fresh = try await RBRecordingLibraryAPI.detail(id: recording.id)
            detail = fresh
            store.replace(fresh)
            onRecordingUpdated?(fresh)
            if !draftsDirty {
                syncDrafts(from: fresh)
            }
            do {
                let fetched = try await RBRecordingLibraryAPI.categories(view: "active")
                categories = fetched.items ?? []
                categoriesError = nil
            } catch {
                categoriesError = error.localizedDescription
            }
            let fetchedTranscript = try? await RBRecordingLibraryAPI.text(id: recording.id, kind: "transcript")
            let fetchedNote = try? await RBRecordingLibraryAPI.text(id: recording.id, kind: "note")
            transcript = fetchedTranscript ?? nil
            note = fetchedNote ?? nil
            errorMessage = nil
            hasLoadedOnce = true
        } catch is CancellationError {
        } catch {
            errorMessage = friendlyError(error)
        }
    }

    private func syncDrafts(from recording: RBLibraryRecording) {
        let category = RBLibraryText.trimmed(recording.category ?? "")
        let tags = (recording.tags ?? []).joined(separator: ", ")
        categoryDraft = category
        tagsDraft = tags
        syncedCategoryDraft = category
        syncedTagsDraft = tags
    }

    @MainActor
    private func rename() async {
        let trimmed = RBLibraryText.trimmed(titleDraft)
        guard !trimmed.isEmpty else {
            errorMessage = RBDetailStrings.titleRequired
            return
        }
        do {
            let updated = try await RBRecordingLibraryAPI.updateTitle(id: recording.id, title: titleDraft)
            applyUpdated(updated)
            errorMessage = nil
            setGeneralNotice(RBDetailStrings.renameSaved)
        } catch {
            errorMessage = friendlyError(error)
        }
    }

    @MainActor
    private func saveCategoryAndTags() async {
        guard !isSavingCategory else { return }
        let category = RBLibraryText.trimmed(categoryDraft)
        guard !category.isEmpty else {
            categoryError = RBDetailStrings.categoryRequired
            return
        }
        let tags = RBLibraryText.parsedTags(tagsDraft)
        isSavingCategory = true
        categoryError = nil
        categoryNotice = nil
        defer { isSavingCategory = false }
        do {
            let updated = try await RBRecordingLibraryAPI.updateCategoryAndTags(
                id: recording.id,
                category: category,
                tags: tags
            )
            applyUpdated(updated)
            syncDrafts(from: updated)
            categoryNotice = RBDetailStrings.categorySaved
            setGeneralNotice(RBDetailStrings.categorySaved)
            await loadOnce()
        } catch {
            categoryError = friendlyError(error)
        }
    }

    @MainActor
    private func savePrivacy(_ level: String, previous: String) async {
        guard !isSavingPrivacy else { return }
        isSavingPrivacy = true
        privacyError = nil
        defer { isSavingPrivacy = false }
        do {
            let updated = try await RBRecordingLibraryAPI.updatePrivacy(id: recording.id, privacy: level)
            applyUpdated(updated)
            privacyOverride = level
            privacyError = nil
            setGeneralNotice(RBDetailStrings.privacySavedPrefix + RBRecordingText.privacyName(level) + RBDetailStrings.privacySavedSuffix)
            await loadOnce()
        } catch {
            privacyOverride = previous
            privacyError = friendlyError(error)
        }
    }

    @MainActor
    private func publishNow(makeNormalFirst: Bool) async {
        guard !isPublishing else { return }
        publishError = nil
        publishNotice = nil
        if makeNormalFirst {
            do {
                let updated = try await RBRecordingLibraryAPI.updatePrivacy(id: recording.id, privacy: "normal")
                applyUpdated(updated)
                privacyOverride = "normal"
            } catch {
                publishError = friendlyError(error)
                return
            }
        }
        isPublishing = true
        defer { isPublishing = false }
        do {
            _ = try await RBRecordingLibraryAPI.publish(id: recording.id)
            publishNotice = RBDetailStrings.publishQueued
            setGeneralNotice(RBDetailStrings.publishQueued)
            await loadOnce()
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                await loadOnce()
            }
        } catch {
            publishError = publishFailureMessage(error)
            await loadOnce()
        }
    }

    @MainActor
    private func retranscribe() async {
        guard !isRetranscribing else { return }
        isRetranscribing = true
        transcribeNotice = nil
        transcribeError = nil
        defer { isRetranscribing = false }
        do {
            let jobId = try await RBRecordingLibraryAPI.transcribe(id: recording.id)
            var text = RBDetailStrings.retranscribeSubmitted
            if let jobId, !jobId.isEmpty {
                text += "（\(jobId)）"
            }
            transcribeNotice = text
            setGeneralNotice(text)
            await loadOnce()
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                await loadOnce()
            }
        } catch {
            transcribeError = friendlyError(error)
        }
    }

    @MainActor
    private func reclassify() async {
        guard !isReclassifying else { return }
        isReclassifying = true
        reclassifyNotice = nil
        reclassifyError = nil
        defer { isReclassifying = false }
        do {
            try await RBAPIClient.sendNoReply(
                method: "PATCH",
                path: "recordings/\(recording.id)",
                json: ["reclassify": true]
            )
            reclassifyNotice = RBDetailStrings.reclassifySubmitted
            setGeneralNotice(RBDetailStrings.reclassifySubmitted)
            categoryDraft = ""
            tagsDraft = ""
            syncedCategoryDraft = ""
            syncedTagsDraft = ""
            await loadOnce()
        } catch {
            reclassifyError = friendlyError(error)
        }
    }

    @MainActor
    private func deletePermanent() async {
        do {
            try await RBRecordingLibraryAPI.delete(id: recording.id, permanent: true)
            player?.pause()
            isPlaying = false
            store.remove(id: recording.id)
            onDeleted?(recording.id)
            dismiss()
        } catch {
            errorMessage = friendlyError(error)
        }
    }

    private func applyUpdated(_ updated: RBLibraryRecording) {
        detail = updated
        store.replace(updated)
        onRecordingUpdated?(updated)
    }

    private func friendlyError(_ error: Error) -> String {
        if let api = error as? RBAPIError {
            let raw = errorCodeOrMessage(api).lowercased()
            if raw.contains("title required") { return RBDetailStrings.titleRequired }
            if raw.contains("title too long") { return RBDetailStrings.titleTooLong }
            if raw.contains("unknown category") { return RBDetailStrings.unknownCategory }
            if raw.contains("unknown privacy") { return RBDetailStrings.unknownPrivacy }
            if raw.contains("category required") { return RBDetailStrings.categoryAndTagsTogether }
            if raw.contains("recording_purged") || raw.contains("recording purged") { return RBDetailStrings.recordingPurged }
            if raw.contains("recording not found") { return RBDetailStrings.recordingNotFound }
            if api.hasCode("publish_disabled") || raw.contains("publish_disabled") { return RBDetailStrings.publishDisabledMessage }
            if raw.contains("not_ready") { return RBDetailStrings.publishNotReadyMessage }
            if raw.contains("privacy_blocked") { return RBDetailStrings.publishPrivacyBlockedMessage }
        }
        return error.localizedDescription
    }

    private func publishFailureMessage(_ error: Error) -> String {
        if let api = error as? RBAPIError {
            let raw = errorCodeOrMessage(api).lowercased()
            if api.hasCode("publish_disabled") || raw.contains("publish_disabled") {
                return RBDetailStrings.publishDisabledMessage
            }
            if raw.contains("not_ready") { return RBDetailStrings.publishNotReadyMessage }
            if raw.contains("privacy_blocked") { return RBDetailStrings.publishPrivacyBlockedMessage }
            if raw.contains("recording_purged") || raw.contains("recording purged") {
                return RBDetailStrings.recordingPurged
            }
        }
        return friendlyError(error)
    }

    private func errorCodeOrMessage(_ error: RBAPIError) -> String {
        if let code = error.serverCode, !code.isEmpty { return code }
        switch error {
        case let .http(_, message, _):
            return message ?? ""
        case let .unauthorized(message):
            return message ?? ""
        case let .forbidden(message):
            return message ?? ""
        case let .proxyUnavailable(_, message):
            return message ?? ""
        default:
            return ""
        }
    }

    @MainActor
    private func setGeneralNotice(_ text: String) {
        noticeTask?.cancel()
        withAnimation(.easeOut(duration: 0.15)) { generalNotice = text }
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                if generalNotice == text { generalNotice = nil }
            }
        }
    }

    private func togglePlayback() {
        playbackError = nil
        if isPlaying {
            player?.pause()
            isPlaying = false
            return
        }
        if player == nil {
            do {
                let audio = try RBRecordingLibraryAPI.audioRequest(id: recording.id)
                let asset = AVURLAsset(
                    url: audio.url,
                    options: ["AVURLAssetHTTPHeaderFieldsKey": audio.headers]
                )
                let item = AVPlayerItem(asset: asset)
                let newPlayer = AVPlayer(playerItem: item)
                player = newPlayer
                NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime,
                    object: item,
                    queue: .main
                ) { _ in
                    Task { @MainActor in
                        isPlaying = false
                    }
                }
            } catch {
                playbackError = error.localizedDescription
                return
            }
        }
        player?.play()
        isPlaying = true
    }
}
