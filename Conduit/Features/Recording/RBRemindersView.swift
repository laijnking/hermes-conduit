//
//  RBRemindersView.swift
//  Conduit
//
//  屏 17「提醒」：GET /reminders 读服务端到点计划（notDue/fired/skipped），
//  按 今天/本周/更早/全部 与 待响/已响 筛选；完成 = PATCH /tasks/{id} {"status":"done"}，
//  稍后 = PATCH /tasks/{id} {"dueAt": now+1h ISO8601}；成功后短时间内提供「撤销」恢复原 status/dueAt。
//

import SwiftUI

// MARK: - 模型

struct RBRemindersItem: Decodable, Identifiable, Equatable {
    var taskId: String
    var title: String
    var dueAt: String?
    var state: String
    var dedupKey: String?

    var id: String { taskId }

    private enum CodingKeys: String, CodingKey {
        case taskId, title, dueAt, state, dedupKey
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        taskId = (try c.decodeIfPresent(String.self, forKey: .taskId)) ?? ""
        let decodedTitle = (try c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        title = decodedTitle.isEmpty ? taskId : decodedTitle
        dueAt = try c.decodeIfPresent(String.self, forKey: .dueAt)
        state = (try c.decodeIfPresent(String.self, forKey: .state)) ?? "notDue"
        dedupKey = try c.decodeIfPresent(String.self, forKey: .dedupKey)
    }

    init(taskId: String, title: String, dueAt: String?, state: String, dedupKey: String? = nil) {
        self.taskId = taskId
        self.title = title
        self.dueAt = dueAt
        self.state = state
        self.dedupKey = dedupKey
    }

    var normalizedState: String {
        state.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var dueDate: Date? {
        RBDate.parse(dueAt)
    }
}

struct RBRemindersResponse: Decodable {
    let ok: Bool?
    let count: Int?
    let items: [RBRemindersItem]?

    private enum CodingKeys: String, CodingKey {
        case ok, count, items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        count = try c.decodeIfPresent(Int.self, forKey: .count)
        items = try c.decodeIfPresent([RBRemindersItem].self, forKey: .items)
    }
}

struct RBReminderTaskSnapshot: Decodable {
    let id: String?
    let title: String?
    let status: String?
    let dueAt: String?

    private enum CodingKeys: String, CodingKey {
        case id, title, status, dueAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        dueAt = try c.decodeIfPresent(String.self, forKey: .dueAt)
    }
}

struct RBReminderTaskResponse: Decodable {
    let ok: Bool?
    let task: RBReminderTaskSnapshot?

    private enum CodingKeys: String, CodingKey {
        case ok, task
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        task = try c.decodeIfPresent(RBReminderTaskSnapshot.self, forKey: .task)
    }
}

// MARK: - API

enum RBRemindersAPI {
    static func list() async throws -> [RBRemindersItem] {
        let response = try await RBAPIClient.get(RBRemindersResponse.self, path: "reminders")
        return response.items ?? []
    }

    static func task(id: String) async throws -> RBReminderTaskSnapshot? {
        let response = try await RBAPIClient.get(RBReminderTaskResponse.self, path: "tasks/\(id)")
        return response.task
    }

    @discardableResult
    static func patchTask(id: String, payload: [String: Any]) async throws -> RBReminderTaskSnapshot? {
        let response = try await RBAPIClient.send(
            RBReminderTaskResponse.self,
            method: "PATCH",
            path: "tasks/\(id)",
            json: payload
        )
        return response.task
    }
}

// MARK: - 屏 17

struct RBRemindersView: View {
    init() {}

    private enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    private enum StateFilter: String, CaseIterable {
        case all
        case pending
        case fired

        var choiceTitle: String {
            switch self {
            case .all: return "全部"
            case .pending: return "待响"
            case .fired: return "已响"
            }
        }
    }

    private enum TimeScope: String, CaseIterable {
        case all
        case today
        case week
        case earlier

        var choiceTitle: String {
            switch self {
            case .all: return "全部"
            case .today: return "今天"
            case .week: return "本周"
            case .earlier: return "更早"
            }
        }
    }

    private enum Bucket: String, CaseIterable {
        case today
        case week
        case earlier

        var choiceTitle: String {
            switch self {
            case .today: return "今天"
            case .week: return "本周"
            case .earlier: return "更早"
            }
        }
    }

    private struct ReminderUndo: Equatable {
        enum Kind: Equatable {
            case complete
            case snooze
        }

        let id: UUID
        let taskId: String
        let title: String
        let kind: Kind
        let previousStatus: String?
        let previousDueAt: String?
        let previousRow: RBRemindersItem
        let expiresAt: Date
    }

    private static let snoozeInterval: TimeInterval = 60 * 60
    private static let undoWindow: TimeInterval = 8

    @State private var rows: [RBRemindersItem] = []
    @State private var phase: Phase = .idle
    @State private var loadError: String?
    @State private var hasLoadedOnce = false
    @State private var stateFilter: StateFilter = .all
    @State private var timeScope: TimeScope = .all
    @State private var busyTaskIds: Set<String> = []
    @State private var undo: ReminderUndo?
    @State private var undoExpiryTask: Task<Void, Never>?

    var body: some View {
        RBPageScaffold {
            VStack(alignment: .leading, spacing: 12) {
                RBPageHeader(title: "提醒", subtitle: countNote) {
                    RBQuietButton(
                        title: "刷新",
                        systemImage: "arrow.clockwise",
                        identifier: "reminders.refresh"
                    ) {
                        Task { @MainActor in await load() }
                    }
                }

                filterBar

                if let undo {
                    undoBanner(undo)
                }

                content
            }
        }
        .navigationTitle(Text(verbatim: "提醒"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.17")
        .task { await load() }
        .onDisappear {
            undoExpiryTask?.cancel()
            undoExpiryTask = nil
        }
    }

    // MARK: 头部/筛选

    private var countNote: String? {
        guard !rows.isEmpty else { return nil }
        let shown = filteredRows.count
        if shown == rows.count { return "\(shown) 条" }
        return "\(shown) / \(rows.count) 条"
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            RBSegmentedChoice(
                items: StateFilter.allCases.map { ($0, $0.choiceTitle) },
                selection: $stateFilter,
                identifier: "reminders.stateFilter"
            )
            RBSegmentedChoice(
                items: TimeScope.allCases.map { ($0, $0.choiceTitle) },
                selection: $timeScope,
                identifier: "reminders.timeScope"
            )
        }
    }

    private var filteredRows: [RBRemindersItem] {
        var result = rows
        switch stateFilter {
        case .all:
            break
        case .pending:
            result = result.filter { $0.normalizedState == "notdue" }
        case .fired:
            result = result.filter { $0.normalizedState == "fired" }
        }
        switch timeScope {
        case .all:
            break
        case .today:
            result = result.filter { bucket(for: $0.dueDate) == .today }
        case .week:
            result = result.filter { bucket(for: $0.dueDate) == .week }
        case .earlier:
            result = result.filter { bucket(for: $0.dueDate) == .earlier }
        }
        return result.sorted { lhs, rhs in
            (lhs.dueDate ?? .distantFuture) < (rhs.dueDate ?? .distantFuture)
        }
    }

    private struct ReminderGroup: Identifiable {
        let bucket: Bucket
        let items: [RBRemindersItem]
        var id: String { bucket.rawValue }
    }

    private var groupedRows: [ReminderGroup] {
        if timeScope != .all {
            let wanted: Bucket
            switch timeScope {
            case .today: wanted = .today
            case .week: wanted = .week
            case .earlier: wanted = .earlier
            case .all: wanted = .today
            }
            let items = filteredRows
            return items.isEmpty ? [] : [ReminderGroup(bucket: wanted, items: items)]
        }
        return Bucket.allCases.compactMap { bucket in
            let items = filteredRows.filter { self.bucket(for: $0.dueDate) == bucket }
            return items.isEmpty ? nil : ReminderGroup(bucket: bucket, items: items)
        }
    }

    private func bucket(for due: Date?, now: Date = Date(), calendar: Calendar = .current) -> Bucket {
        guard let due else { return .earlier }
        let today = calendar.startOfDay(for: now)
        let day = calendar.startOfDay(for: due)
        if day == today { return .today }
        if due > now { return .week }
        return .earlier
    }

    // MARK: 内容

    @ViewBuilder
    private var content: some View {
        if rows.isEmpty {
            if phase == .loading || phase == .idle {
                RBStateView(kind: .loading, title: "正在载入提醒…", identifier: "reminders.loading")
            } else if case let .failed(message) = phase {
                RBStateView(
                    kind: .error,
                    title: "提醒没载入成功",
                    message: message,
                    actionTitle: "重试",
                    action: { Task { @MainActor in await load() } },
                    identifier: "reminders.error"
                )
            } else {
                RBStateView(
                    kind: .empty,
                    title: "还没有到点的提醒",
                    message: "在录音里说一句「明天九点提醒我」，到点后会排在这一页。",
                    actionTitle: "刷新",
                    action: { Task { @MainActor in await load() } },
                    identifier: "reminders.empty"
                )
            }
        } else {
            if let loadError {
                RBErrorBanner(message: loadError) {
                    Task { @MainActor in await load() }
                }
            }
            if filteredRows.isEmpty {
                RBStateView(
                    kind: .empty,
                    title: "没有符合条件的提醒",
                    message: "换个筛选条件，或者清空筛选看全部提醒。",
                    actionTitle: "清空筛选",
                    action: {
                        stateFilter = .all
                        timeScope = .all
                    },
                    identifier: "reminders.filterEmpty"
                )
            } else {
                summaryLine
                ForEach(groupedRows) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        RBSectionHeader(title: group.bucket.choiceTitle, trailing: "\(group.items.count) 条")
                        RBCardBox(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(Array(group.items.enumerated()), id: \.element.id) { index, row in
                                    if index > 0 {
                                        Divider().padding(.leading, 16)
                                    }
                                    reminderRow(row)
                                }
                            }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("reminders.group.\(group.bucket.rawValue)")
                    }
                }
                footnote
            }
        }
    }

    private var summaryLine: some View {
        Text(verbatim: summaryText)
            .scaledFont(.caption)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("reminders.summary")
    }

    private var summaryText: String {
        let total = filteredRows.count
        guard let next = filteredRows.compactMap(\.dueDate).filter({ $0 > Date() }).min() else {
            return "共 \(total) 条"
        }
        return "共 \(total) 条 · 下一次\(RBReminderClock.remaining(until: next))"
    }

    private var footnote: some View {
        Text(verbatim: "「稍后」把到点时间顺延 1 小时；「完成」只改任务状态。操作成功后短时间内可以撤销。")
            .scaledFont(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .padding(.top, 4)
    }

    // MARK: 行

    private func reminderRow(_ row: RBRemindersItem) -> some View {
        let isBusy = busyTaskIds.contains(row.taskId)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: row.title)
                    .scaledFont(.callout.weight(.semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                RBBadgeView(text: badgeText(row), tint: badgeTint(row))
                Spacer(minLength: 4)
            }
            HStack(spacing: 8) {
                Image(systemName: "clock")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(verbatim: RBReminderClock.text(for: row.dueDate))
                    .scaledFont(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                RBQuietButton(
                    title: "稍后",
                    isDisabled: isBusy,
                    identifier: "reminder.snooze.\(row.taskId)"
                ) {
                    snooze(row)
                }
                Button {
                    complete(row)
                } label: {
                    Text(verbatim: "完成")
                        .scaledFont(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(
                            Capsule().fill(isBusy ? Color.secondary.opacity(0.5) : Color.conduitAccent)
                        )
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(isBusy)
                .accessibilityIdentifier("reminder.done.\(row.taskId)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reminder.row.\(row.taskId)")
    }

    private func badgeText(_ row: RBRemindersItem) -> String {
        switch row.normalizedState {
        case "fired": return "已响"
        case "skipped": return "已跳过"
        default:
            if let due = row.dueDate, due < Date() { return "已逾期" }
            return "未到点"
        }
    }

    private func badgeTint(_ row: RBRemindersItem) -> Color {
        switch row.normalizedState {
        case "fired": return Color.orange
        case "skipped": return Color.secondary
        default:
            if let due = row.dueDate, due < Date() { return Color.orange }
            return Color.secondary
        }
    }

    // MARK: 撤销条

    private func undoBanner(_ undo: ReminderUndo) -> some View {
        let isBusy = busyTaskIds.contains(undo.taskId)
        return RBCardBox(padding: 12) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "arrow.uturn.backward.circle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.conduitAccent)
                Text(verbatim: undoMessage(undo))
                    .scaledFont(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                RBQuietButton(
                    title: "撤销",
                    systemImage: "arrow.uturn.backward",
                    isDisabled: isBusy,
                    identifier: "reminder.undo"
                ) {
                    undoLast(undo)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reminder.undoBanner")
    }

    private func undoMessage(_ undo: ReminderUndo) -> String {
        switch undo.kind {
        case .complete:
            return "已完成「\(undo.title)」"
        case .snooze:
            return "已推迟「\(undo.title)」"
        }
    }

    // MARK: 载入

    @MainActor
    private func load() async {
        if !hasLoadedOnce || rows.isEmpty {
            phase = .loading
        }
        do {
            rows = try await RBRemindersAPI.list()
            phase = .loaded
            loadError = nil
            hasLoadedOnce = true
        } catch is CancellationError {
            return
        } catch {
            hasLoadedOnce = true
            if rows.isEmpty {
                phase = .failed(error.localizedDescription)
            } else {
                phase = .loaded
                loadError = error.localizedDescription
            }
        }
    }

    @MainActor
    private func reloadAfterMutation() async {
        do {
            rows = try await RBRemindersAPI.list()
            phase = .loaded
            loadError = nil
        } catch is CancellationError {
            return
        } catch {
            loadError = error.localizedDescription
        }
    }

    // MARK: 完成 / 稍后 / 撤销

    private func complete(_ row: RBRemindersItem) {
        guard !busyTaskIds.contains(row.taskId) else { return }
        busyTaskIds.insert(row.taskId)
        Task { @MainActor in
            let snapshot = try? await RBRemindersAPI.task(id: row.taskId)
            do {
                try await RBRemindersAPI.patchTask(id: row.taskId, payload: ["status": "done"])
                rows.removeAll { $0.taskId == row.taskId }
                loadError = nil
                let previousStatus = snapshot?.status ?? "todo"
                let previousDueAt = snapshot != nil ? snapshot?.dueAt : row.dueAt
                presentUndo(
                    ReminderUndo(
                        id: UUID(),
                        taskId: row.taskId,
                        title: row.title,
                        kind: .complete,
                        previousStatus: previousStatus,
                        previousDueAt: previousDueAt,
                        previousRow: row,
                        expiresAt: Date().addingTimeInterval(Self.undoWindow)
                    )
                )
            } catch is CancellationError {
            } catch {
                loadError = error.localizedDescription
            }
            busyTaskIds.remove(row.taskId)
        }
    }

    private func snooze(_ row: RBRemindersItem) {
        guard !busyTaskIds.contains(row.taskId) else { return }
        busyTaskIds.insert(row.taskId)
        Task { @MainActor in
            let snapshot = try? await RBRemindersAPI.task(id: row.taskId)
            let target = Date().addingTimeInterval(Self.snoozeInterval)
            let iso = RBDate.iso(target)
            do {
                let updated = try await RBRemindersAPI.patchTask(
                    id: row.taskId,
                    payload: ["dueAt": iso]
                )
                if let index = rows.firstIndex(where: { $0.taskId == row.taskId }) {
                    rows[index].dueAt = updated?.dueAt ?? iso
                    rows[index].state = "notDue"
                }
                loadError = nil
                let previousDueAt = snapshot != nil ? snapshot?.dueAt : row.dueAt
                presentUndo(
                    ReminderUndo(
                        id: UUID(),
                        taskId: row.taskId,
                        title: row.title,
                        kind: .snooze,
                        previousStatus: snapshot?.status,
                        previousDueAt: previousDueAt,
                        previousRow: row,
                        expiresAt: Date().addingTimeInterval(Self.undoWindow)
                    )
                )
            } catch is CancellationError {
            } catch {
                loadError = error.localizedDescription
            }
            busyTaskIds.remove(row.taskId)
        }
    }

    private func presentUndo(_ record: ReminderUndo) {
        undoExpiryTask?.cancel()
        undo = record
        let id = record.id
        undoExpiryTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(Self.undoWindow * 1_000_000_000))
            if Task.isCancelled { return }
            if undo?.id == id {
                undo = nil
            }
        }
    }

    private func undoLast(_ record: ReminderUndo) {
        guard !busyTaskIds.contains(record.taskId) else { return }
        busyTaskIds.insert(record.taskId)
        Task { @MainActor in
            do {
                switch record.kind {
                case .complete:
                    let status = (record.previousStatus ?? "").isEmpty ? "todo" : (record.previousStatus ?? "todo")
                    try await RBRemindersAPI.patchTask(id: record.taskId, payload: ["status": status])
                case .snooze:
                    try await RBRemindersAPI.patchTask(
                        id: record.taskId,
                        payload: ["dueAt": record.previousDueAt ?? ""]
                    )
                }
                undoExpiryTask?.cancel()
                undo = nil
                loadError = nil
                await reloadAfterMutation()
            } catch is CancellationError {
            } catch {
                loadError = error.localizedDescription
            }
            busyTaskIds.remove(record.taskId)
        }
    }
}

// MARK: - 时间文案

private enum RBReminderClock {
    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "EEE"
        return f
    }()

    private static let monthDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        return f
    }()

    static func text(for date: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date else { return "时间未定" }
        let today = calendar.startOfDay(for: now)
        let day = calendar.startOfDay(for: date)
        let time = RBDate.clockFormatter.string(from: date)
        if day == today { return "今天 " + time }
        let diff = calendar.dateComponents([.day], from: today, to: day).day ?? 0
        if diff == 1 { return "明天 " + time }
        if diff == -1 { return "昨天 " + time }
        if diff > 1 && diff < 7 { return weekdayFormatter.string(from: date) + " " + time }
        return monthDayFormatter.string(from: date) + " " + time
    }

    static func remaining(until date: Date, now: Date = Date()) -> String {
        let seconds = date.timeIntervalSince(now)
        if seconds <= 0 {
            let overdue = -seconds
            if overdue < 60 { return "刚过点" }
            if overdue < 3600 { return "已过 \(Int(overdue / 60)) 分钟" }
            if overdue < 86_400 { return "已过 \(Int(overdue / 3600)) 小时" }
            return "已过 \(Int(overdue / 86_400)) 天"
        }
        if seconds < 60 { return "不到 1 分钟" }
        if seconds < 3600 { return "还有 \(Int(seconds / 60)) 分钟" }
        if seconds < 86_400 { return "还有 \(Int(seconds / 3600)) 小时" }
        return "还有 \(Int(seconds / 86_400)) 天"
    }
}
