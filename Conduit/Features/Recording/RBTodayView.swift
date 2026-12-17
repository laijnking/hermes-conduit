//
//  RBTodayView.swift
//  Conduit
//
//  屏 04「今天」：GET /timeline?date=YYYY-MM-DD（经 Hermes 代理），
//  日期前后切换/回到今天、时间线/空态/错态，点录音进详情；
//  入口到提醒、回顾、查证、会议、人与搜索。
//

import SwiftUI

// MARK: - 固定文案

enum RBTodayStrings {
    static let title = "今天"
    static let prevDay = "前一天"
    static let nextDay = "后一天"
    static let today = "回到今天"
    static let refresh = "刷新"
    static let retry = "重试"
    static let emptyTitle = "今天还没有录音"
    static let emptyMessage = "按录制键说一段，回来这里会按时间一条条排好。"
    static let emptyAction = "再拉一次"
    static let emptyOtherDayTitle = "这一天没有录音"
    static let errorTitle = "没拉到这一天的录音"
    static let errorRetry = "重试"
    static let loadingTitle = "正在排这一天的录音…"
    static let timelineTitle = "时间线"
    static let overviewCountLabel = "已记"
    static let overviewDurationLabel = "时长"
    static let overviewDoneLabel = "已整理"
    static let entriesTitle = "快捷入口"
    static let entryReminders = "提醒"
    static let entryDailyReview = "昨日回顾"
    static let entryResearch = "查证"
    static let entryMeeting = "会议"
    static let entryPeople = "人"
    static let entrySearch = "搜索"
    static let rowHint = "打开这条录音"
    static let updatedPrefix = "更新于 "
    static let untitled = "未命名录音"
}

enum RBTodayPhase: Equatable {
    case idle
    case loading
    case ready
    case failed(String)
}

// MARK: - 数据模型

struct RBTimelineItem: Decodable, Identifiable, Equatable {
    let id: String
    let title: String
    let recordedAt: String?
    let durationSeconds: Double?
    let status: String?
    let privacy: String?

    init(
        id: String,
        title: String = "",
        recordedAt: String? = nil,
        durationSeconds: Double? = nil,
        status: String? = nil,
        privacy: String? = nil
    ) {
        self.id = id
        self.title = title
        self.recordedAt = recordedAt
        self.durationSeconds = durationSeconds
        self.status = status
        self.privacy = privacy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        recordedAt = try c.decodeIfPresent(String.self, forKey: .recordedAt)
        if let value = try? c.decodeIfPresent(Double.self, forKey: .durationSeconds) {
            durationSeconds = value
        } else if let intValue = try? c.decodeIfPresent(Int.self, forKey: .durationSeconds) {
            durationSeconds = Double(intValue)
        } else {
            durationSeconds = nil
        }
        status = try c.decodeIfPresent(String.self, forKey: .status)
        privacy = try c.decodeIfPresent(String.self, forKey: .privacy)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, recordedAt, durationSeconds, status, privacy
    }

    var resolvedTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? RBTodayStrings.untitled : trimmed
    }

    var date: Date? {
        RBDate.parse(recordedAt)
    }

    func placeholderRecording() -> RBLibraryRecording {
        RBLibraryRecording(
            id: id,
            recordedAt: recordedAt,
            durationSeconds: durationSeconds,
            status: status,
            title: title,
            privacy: privacy
        )
    }
}

struct RBTimelineResponse: Decodable {
    let ok: Bool?
    let date: String?
    let count: Int?
    let items: [RBTimelineItem]?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        date = try c.decodeIfPresent(String.self, forKey: .date)
        count = try c.decodeIfPresent(Int.self, forKey: .count)
        items = try c.decodeIfPresent([RBTimelineItem].self, forKey: .items)
    }

    private enum CodingKeys: String, CodingKey {
        case ok, date, count, items
    }
}

enum RBTodayAPI {
    /// GET /timeline?date=YYYY-MM-DD（date 省略=服务端本地今天）。
    static func timeline(date: String?) async throws -> RBTimelineResponse {
        var queryItems: [URLQueryItem]?
        if let date, !date.isEmpty {
            queryItems = [URLQueryItem(name: "date", value: date)]
        }
        return try await RBAPIClient.get(
            RBTimelineResponse.self,
            path: "timeline",
            queryItems: queryItems
        )
    }
}

// MARK: - 文案工具

enum RBTodayText {
    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter
    }()

    static let yesterdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    static func dayLabel(for key: String, isToday: Bool) -> String {
        guard let date = RBDate.dayOnly.date(from: key) else { return key }
        let base = dayFormatter.string(from: date)
        return isToday ? RBTodayStrings.title + " · " + base : base
    }

    static func shortDayLabel(for key: String) -> String {
        guard let date = RBDate.dayOnly.date(from: key) else { return key }
        return yesterdayFormatter.string(from: date)
    }

    static func shiftedDayKey(_ key: String, by days: Int) -> String {
        guard let date = RBDate.dayOnly.date(from: key),
              let shifted = Calendar.current.date(byAdding: .day, value: days, to: date) else {
            return key
        }
        return RBDate.dayKey(shifted)
    }

    static func durationText(seconds: Double?) -> String {
        let total = max(0, Int((seconds ?? 0).rounded()))
        if total >= 3600 {
            let hours = total / 3600
            let minutes = (total % 3600) / 60
            return minutes > 0 ? "\(hours) 小时 \(minutes) 分" : "\(hours) 小时"
        }
        if total >= 60 {
            let minutes = total / 60
            let rest = total % 60
            return rest > 0 ? "\(minutes) 分 \(rest) 秒" : "\(minutes) 分"
        }
        return "\(total) 秒"
    }

    static func statusText(_ status: String?) -> String {
        switch (status ?? "").lowercased() {
        case "received": return "刚收到"
        case "transcribing": return "转写中"
        case "transcribed": return "待整理"
        case "channel_pending": return "等通道"
        case "summarizing": return "整理中"
        case "summarized": return "已整理"
        case "transcribe_failed": return "转写失败"
        case "summarize_failed": return "整理失败"
        case "": return ""
        default: return RBRecordingText.statusName(status)
        }
    }

    static func statusTint(_ status: String?) -> Color {
        switch (status ?? "").lowercased() {
        case "summarized": return .green
        case "failed", "transcribe_failed", "summarize_failed": return .orange
        case "transcribing", "summarizing": return .yellow
        default: return .secondary
        }
    }

    static func privacyText(_ privacy: String?) -> String? {
        switch (privacy ?? "").lowercased() {
        case "private": return "私密"
        case "secret": return "机密"
        default: return nil
        }
    }

    static func timeText(_ raw: String?) -> String {
        guard let date = RBDate.parse(raw) else {
            guard let raw else { return "--:--" }
            if let marker = raw.firstIndex(of: "T") {
                let tail = raw[raw.index(after: marker)...].prefix(5)
                if tail.count == 5, tail.contains(":") { return String(tail) }
            }
            return "--:--"
        }
        return RBDate.clockFormatter.string(from: date)
    }
}

// MARK: - 屏 04

struct RBTodayView: View {
    @State private var dayKey: String = RBDate.dayKey()
    @State private var loadedDay: String? = nil
    @State private var serverDay: String? = nil
    @State private var items: [RBTimelineItem] = []
    @State private var phase: RBTodayPhase = .idle
    @State private var isFetching = false
    @State private var lastUpdated: Date? = nil
    @State private var refreshError: String? = nil

    private var isToday: Bool { dayKey == RBDate.dayKey() }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    headerBlock
                    dateSwitcher
                    entriesCard
                    content
                }
                .padding(.horizontal, RBUI.pagePadding)
                .padding(.top, 12)
                .padding(.bottom, 56)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .refreshable { await load() }
            .scrollDismissesKeyboard(.immediately)
        }
        .navigationTitle(Text(verbatim: RBTodayStrings.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(Text(verbatim: RBTodayStrings.refresh))
                .accessibilityIdentifier("rb.today.refresh")
            }
        }
        .task(id: dayKey) { await load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.04")
    }

    // MARK: 头部与日期切换

    private var headerBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: RBTodayText.dayLabel(for: dayKey, isToday: isToday))
                .scaledFont(.title3.weight(.semibold))
                .accessibilityIdentifier("rb.today.dayLabel")
            Text(verbatim: summaryLine)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("rb.today.summary")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var dateSwitcher: some View {
        HStack(spacing: 10) {
            Button {
                dayKey = RBTodayText.shiftedDayKey(dayKey, by: -1)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                    Text(verbatim: RBTodayStrings.prevDay)
                }
                .scaledFont(.footnote.weight(.semibold))
                .padding(.horizontal, 10)
                .frame(minHeight: 36)
            }
            .buttonStyle(PressableButtonStyle())
            .conduitGlassControl(cornerRadius: 18)
            .accessibilityIdentifier("rb.today.prev")

            Spacer(minLength: 4)

            if !isToday {
                Button {
                    dayKey = RBDate.dayKey()
                } label: {
                    Text(verbatim: RBTodayStrings.today)
                        .scaledFont(.footnote.weight(.semibold))
                        .foregroundStyle(Color.conduitAccent)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                }
                .buttonStyle(PressableButtonStyle())
                .conduitGlassControl(cornerRadius: 18, tint: Color.conduitAccent.opacity(0.12))
                .accessibilityIdentifier("rb.today.today")
            }

            Spacer(minLength: 4)

            Button {
                dayKey = RBTodayText.shiftedDayKey(dayKey, by: 1)
            } label: {
                HStack(spacing: 4) {
                    Text(verbatim: RBTodayStrings.nextDay)
                    Image(systemName: "chevron.right")
                }
                .scaledFont(.footnote.weight(.semibold))
                .padding(.horizontal, 10)
                .frame(minHeight: 36)
            }
            .buttonStyle(PressableButtonStyle())
            .conduitGlassControl(cornerRadius: 18)
            .accessibilityIdentifier("rb.today.next")
        }
    }

    // MARK: 快捷入口

    private var entriesCard: some View {
        RBCardBox {
            RBSectionHeader(title: RBTodayStrings.entriesTitle, identifier: "rb.today.entries.title")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                entryLink(
                    title: RBTodayStrings.entryReminders,
                    symbol: "bell",
                    destination: { RBRemindersView() },
                    identifier: "rb.entry.reminders"
                )
                entryLink(
                    title: RBTodayStrings.entryDailyReview,
                    symbol: "sunrise",
                    destination: { RBDailyReviewView() },
                    identifier: "rb.entry.dailyReview"
                )
                entryLink(
                    title: RBTodayStrings.entryResearch,
                    symbol: "checkmark.seal",
                    destination: { RBResearchView() },
                    identifier: "rb.entry.research"
                )
                entryLink(
                    title: RBTodayStrings.entryMeeting,
                    symbol: "person.3",
                    destination: { RBMeetingView() },
                    identifier: "rb.entry.meeting"
                )
                entryLink(
                    title: RBTodayStrings.entryPeople,
                    symbol: "person.crop.circle",
                    destination: { RBPeopleView() },
                    identifier: "rb.entry.people"
                )
                entryLink(
                    title: RBTodayStrings.entrySearch,
                    symbol: "magnifyingglass",
                    destination: { RBSearchView() },
                    identifier: "rb.entry.search"
                )
            }
        }
    }

    private func entryLink<Destination: View>(
        title: String,
        symbol: String,
        @ViewBuilder destination: @escaping () -> Destination,
        identifier: String
    ) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.conduitAccent)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                Text(verbatim: title)
                    .scaledFont(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 2)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 42)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier(identifier)
    }

    // MARK: 正文

    @ViewBuilder
    private var content: some View {
        if let refreshError, !items.isEmpty {
            RBErrorBanner(
                message: refreshError,
                onRetry: { Task { await load() } },
                identifier: "rb.today.refreshError"
            )
        }
        switch phase {
        case .loading, .idle:
            if items.isEmpty {
                RBStateView(
                    kind: .loading,
                    title: RBTodayStrings.loadingTitle,
                    identifier: "rb.today.loading"
                )
            } else {
                timelineContent
            }
        case let .failed(message):
            if items.isEmpty {
                RBStateView(
                    kind: .error,
                    title: RBTodayStrings.errorTitle,
                    message: message,
                    actionTitle: RBTodayStrings.errorRetry,
                    action: { Task { await load() } },
                    identifier: "rb.today.error"
                )
            } else {
                timelineContent
            }
        case .ready:
            if items.isEmpty {
                RBStateView(
                    kind: .empty,
                    title: isToday ? RBTodayStrings.emptyTitle : RBTodayStrings.emptyOtherDayTitle,
                    message: RBTodayStrings.emptyMessage,
                    actionTitle: RBTodayStrings.emptyAction,
                    action: { Task { await load() } },
                    identifier: "rb.today.empty"
                )
            } else {
                timelineContent
            }
        }
    }

    private var timelineContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            overviewCard
            RBSectionHeader(
                title: RBTodayStrings.timelineTitle,
                trailing: "\(items.count) 条",
                identifier: "rb.today.timeline.title"
            )
            VStack(spacing: 10) {
                ForEach(items) { item in
                    NavigationLink {
                        RBRecordingDetailView(recording: item.placeholderRecording())
                    } label: {
                        timelineRow(item)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityIdentifier("rb.today.item")
                    .accessibilityHint(Text(verbatim: RBTodayStrings.rowHint))
                }
            }
        }
    }

    private var overviewCard: some View {
        RBCardBox {
            HStack(alignment: .center, spacing: 12) {
                overviewStat(value: "\(items.count)", label: RBTodayStrings.overviewCountLabel)
                Divider().frame(height: 28)
                overviewStat(value: totalDurationValue, label: RBTodayStrings.overviewDurationLabel)
                Divider().frame(height: 28)
                overviewStat(value: "\(doneCount)", label: RBTodayStrings.overviewDoneLabel)
            }
            if let lastUpdated {
                Text(verbatim: RBTodayStrings.updatedPrefix + RBUI.dateText(lastUpdated))
                    .scaledFont(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .accessibilityIdentifier("rb.today.overview")
    }

    private func overviewStat(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value)
                .scaledFont(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
            Text(verbatim: label)
                .scaledFont(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func timelineRow(_ item: RBTimelineItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: RBTodayText.timeText(item.recordedAt))
                .scaledFont(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(Color.conduitAccent)
                .frame(width: 44, alignment: .leading)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: item.resolvedTitle)
                    .scaledFont(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    Text(verbatim: RBTodayText.durationText(seconds: item.durationSeconds))
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                    if let statusText = statusText(item.status) {
                        Text(verbatim: statusText)
                            .scaledFont(.caption2.weight(.semibold))
                            .foregroundStyle(RBTodayText.statusTint(item.status))
                    }
                    if let privacy = RBTodayText.privacyText(item.privacy) {
                        RBBadgeView(text: privacy, tint: item.privacy == "secret" ? .red : .orange)
                    }
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 18, interactive: false)
    }

    // MARK: 读数

    private var summaryLine: String {
        if items.isEmpty {
            return isToday ? RBTodayStrings.emptyTitle : RBTodayStrings.emptyOtherDayTitle
        }
        return "\(items.count) 条 · \(RBTodayText.durationText(seconds: totalSeconds))"
    }

    private var doneCount: Int {
        items.filter { ($0.status ?? "").lowercased() == "summarized" }.count
    }

    private var totalSeconds: Double {
        items.reduce(0) { $0 + max($1.durationSeconds ?? 0, 0) }
    }

    private var totalDurationValue: String {
        if totalSeconds >= 3600 {
            return String(format: "%.1f", totalSeconds / 3600)
        }
        if totalSeconds >= 60 {
            return "\(Int((totalSeconds / 60).rounded()))"
        }
        return "\(Int(totalSeconds.rounded()))"
    }

    private func statusText(_ status: String?) -> String? {
        let text = RBTodayText.statusText(status)
        return text.isEmpty ? nil : text
    }

    // MARK: 取数

    @MainActor
    private func load() async {
        let requestedDay = dayKey
        if loadedDay != requestedDay {
            items = []
        }
        if items.isEmpty {
            phase = .loading
        }
        isFetching = true
        defer {
            if requestedDay == dayKey { isFetching = false }
        }
        refreshError = nil
        do {
            let response = try await RBTodayAPI.timeline(date: requestedDay)
            guard !Task.isCancelled, requestedDay == dayKey else { return }
            items = (response.items ?? []).filter { !$0.id.isEmpty }
            let responseDay = (response.date ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            serverDay = responseDay.isEmpty ? requestedDay : responseDay
            loadedDay = requestedDay
            lastUpdated = Date()
            phase = .ready
        } catch is CancellationError {
        } catch {
            guard requestedDay == dayKey else { return }
            if items.isEmpty {
                phase = .failed(error.localizedDescription)
            } else {
                phase = .ready
                refreshError = error.localizedDescription
            }
        }
    }
}
