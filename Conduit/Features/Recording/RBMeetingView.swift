//
//  RBMeetingView.swift
//  Conduit
//
//  屏 20「会议」：从 GET /recordings?view=active 筛出会议（分类含「会议」或时长 ≥ 20 分钟），
//  详情读 GET /recordings/{id} 与 /recordings/{id}/note，按 Markdown 二级标题拆出
//  议题 / 结论 / 待办 / 与会者 等段落；缺段不画、不编造。
//

import SwiftUI

// MARK: - 会议判据

enum RBMeetingFilter {
    static let minimumSeconds: Double = 20 * 60

    static func isMeeting(_ recording: RBLibraryRecording) -> Bool {
        if let category = recording.category, category.contains("会议") { return true }
        if let seconds = recording.durationSeconds, seconds >= minimumSeconds { return true }
        if let ms = recording.durationMs, Double(ms) / 1000.0 >= minimumSeconds { return true }
        return false
    }

    static func durationSeconds(_ recording: RBLibraryRecording) -> Double {
        if let seconds = recording.durationSeconds { return max(0, seconds) }
        if let ms = recording.durationMs { return max(0, Double(ms) / 1000.0) }
        return 0
    }

    static func durationText(_ recording: RBLibraryRecording) -> String {
        let seconds = Int(durationSeconds(recording).rounded())
        if seconds >= 60 {
            let minutes = Int((Double(seconds) / 60).rounded())
            if minutes >= 60 {
                let hours = minutes / 60
                let rest = minutes % 60
                return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分钟"
            }
            return "\(minutes) 分钟"
        }
        return "\(seconds) 秒"
    }

    static func statusBadgeTint(_ recording: RBLibraryRecording) -> Color {
        let stage = recording.statusStage.lowercased()
        if stage == "done" || recording.status?.lowercased() == "summarized" {
            return Color.green
        }
        if stage == "failed" || stage == "empty" || recording.status?.lowercased() == "failed" {
            return Color.orange
        }
        if recording.isProcessing {
            return Color.orange
        }
        return Color.secondary
    }
}

// MARK: - 纪要模型

struct RBMeetingLine: Identifiable, Hashable {
    let time: String?
    let title: String?
    let text: String

    var id: String { "\(time ?? "")|\(title ?? "")|\(text)" }
}

struct RBMeetingDigest: Equatable {
    var title: String
    var summary: String?
    var attendees: [String] = []
    var topicsTitle: String?
    var topics: [RBMeetingLine] = []
    var decisions: [RBMeetingLine] = []
    var todos: [RBMeetingLine] = []

    var hasSections: Bool {
        !topics.isEmpty || !decisions.isEmpty || !todos.isEmpty || !attendees.isEmpty
    }
}

enum RBMeetingMarkdown {
    private enum Slot {
        case summary, attendees, topics, decisions, todos, other
    }

    static func digest(note: String?, detail: RBLibraryRecording?) -> RBMeetingDigest {
        var digest = RBMeetingDigest(
            title: detail?.displayTitle ?? "",
            summary: clean(detail?.summary)
        )
        guard let note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return digest
        }

        var slot: Slot = .other
        var topicsHeading: String?
        var summaryParts: [String] = []
        var attendees: [String] = []
        var topics: [RBMeetingLine] = []
        var decisions: [RBMeetingLine] = []
        var todos: [RBMeetingLine] = []

        for rawLine in note.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("<!--") || line.hasPrefix("-->") { continue }
            if line == "---" { slot = .other; continue }
            if line.hasPrefix("## ") {
                let heading = String(line.dropFirst(3))
                slot = slotFor(heading: heading)
                if slot == .topics, topicsHeading == nil {
                    topicsHeading = prunedHeading(heading)
                }
                continue
            }
            if line.hasPrefix("# ") || line.hasPrefix("> ") { continue }

            let body = stripBullet(line)
            guard !isPlaceholder(body) else { continue }

            switch slot {
            case .summary:
                summaryParts.append(body)
            case .attendees:
                attendees.append(contentsOf: attendeeNames(body))
            case .topics:
                topics.append(issue(body))
            case .decisions:
                decisions.append(plain(body))
            case .todos:
                todos.append(plain(body))
            case .other:
                break
            }
        }

        if digest.summary == nil, !summaryParts.isEmpty {
            digest.summary = summaryParts.joined(separator: " ")
        }
        digest.attendees = dedupe(attendees)
        digest.topicsTitle = topicsHeading
        digest.topics = topics
        digest.decisions = decisions
        digest.todos = todos
        return digest
    }

    private static func prunedHeading(_ raw: String) -> String {
        var text = raw
        for separator in ["（", "(", "：", ":", " · ", "｜", "|", "—"] {
            if let range = text.range(of: separator) {
                text = String(text[text.startIndex..<range.lowerBound])
            }
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    private static func slotFor(heading raw: String) -> Slot {
        let text = prunedHeading(raw)
        if text.contains("待办") || text.contains("可执行") { return .todos }
        if text.contains("议题") || text.contains("要点") { return .topics }
        if text.contains("决议") || text.contains("结论") { return .decisions }
        if text.contains("与会者") || text.contains("参会") || text.contains("出席") { return .attendees }
        if text.contains("摘要") || text.contains("概括") || text.contains("一句话") { return .summary }
        return .other
    }

    private static func stripBullet(_ line: String) -> String {
        var text = line
        for marker in ["- ", "* ", "• ", "· "] where text.hasPrefix(marker) {
            text = String(text.dropFirst(marker.count))
            break
        }
        text = stripOrderedPrefix(text)
        return text.trimmingCharacters(in: .whitespaces)
    }

    private static func stripOrderedPrefix(_ text: String) -> String {
        let digits = text.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 2 else { return text }
        let rest = text.dropFirst(digits.count)
        for marker in [". ", "、", "．", ")", "）"] where rest.hasPrefix(marker) {
            return String(rest.dropFirst(marker.count))
        }
        return text
    }

    private static func isPlaceholder(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        let placeholders: Set<String> = [
            "无", "（无）", "(无)", "暂无", "没有", "—", "-", "…", "……",
            "null", "None", "none", "暂无未闭环。", "暂无安排。", "暂无。",
        ]
        return placeholders.contains(trimmed)
    }

    private static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || isPlaceholder(trimmed) ? nil : trimmed
    }

    private static func issue(_ body: String) -> RBMeetingLine {
        let (time, rest) = splitTime(body)
        if let range = rest.range(of: "：") {
            let head = String(rest[rest.startIndex..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let tail = String(rest[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !head.isEmpty, !tail.isEmpty {
                return RBMeetingLine(time: time, title: head, text: tail)
            }
        }
        return RBMeetingLine(time: time, title: nil, text: rest)
    }

    private static func plain(_ body: String) -> RBMeetingLine {
        let (time, rest) = splitTime(body)
        return RBMeetingLine(time: time, title: nil, text: rest)
    }

    private static func splitTime(_ body: String) -> (String?, String) {
        let parts = body.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return (nil, body) }
        let token = String(parts[0])
        guard isClock(token) else { return (nil, body) }
        let rest = String(parts[1]).trimmingCharacters(in: .whitespaces)
        return (token, rest.isEmpty ? body : rest)
    }

    private static func isClock(_ token: String) -> Bool {
        let bits = token.split(separator: ":")
        guard bits.count == 2, !bits[0].isEmpty, bits[0].count <= 2, bits[1].count == 2 else { return false }
        return bits.allSatisfy { $0.allSatisfy { $0.isNumber } }
    }

    private static func attendeeNames(_ body: String) -> [String] {
        var text = body
        for prefix in ["与会者：", "参会人：", "参会：", "出席：", "与会："] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        let separators = CharacterSet(charactersIn: "、，,/；;｜|")
        let raw = text.components(separatedBy: separators)
        return raw.map { piece -> String in
            var name = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            for suffix in ["等", "老师", "同学"] where name.hasSuffix(suffix) && name.count > suffix.count {
                name = String(name.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
                break
            }
            return name
        }
        .filter { !$0.isEmpty && !isPlaceholder($0) && $0.count <= 20 }
    }

    private static func dedupe(_ names: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for name in names where !seen.contains(name) {
            seen.insert(name)
            result.append(name)
            if result.count >= 8 { break }
        }
        return result
    }
}

// MARK: - 屏 20

struct RBMeetingView: View {
    init() {}

    private enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    @State private var meetings: [RBLibraryRecording] = []
    @State private var phase: Phase = .idle
    @State private var loadError: String?
    @State private var hasLoadedOnce = false

    var body: some View {
        RBPageScaffold {
            VStack(alignment: .leading, spacing: 12) {
                RBPageHeader(title: "会议", subtitle: countNote) {
                    RBQuietButton(
                        title: "刷新",
                        systemImage: "arrow.clockwise",
                        identifier: "meeting.refresh"
                    ) {
                        Task { @MainActor in await load() }
                    }
                }

                content
                criteriaNote
            }
        }
        .navigationTitle(Text(verbatim: "会议"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.20")
        .task { await load() }
    }

    private var countNote: String? {
        guard !meetings.isEmpty else { return nil }
        return "\(meetings.count) 场"
    }

    @ViewBuilder
    private var content: some View {
        if meetings.isEmpty {
            if phase == .loading || phase == .idle {
                RBStateView(kind: .loading, title: "正在读取会议…", identifier: "meeting.loading")
            } else if case let .failed(message) = phase {
                RBStateView(
                    kind: .error,
                    title: "会议没载入成功",
                    message: message,
                    actionTitle: "重试",
                    action: { Task { @MainActor in await load() } },
                    identifier: "meeting.error"
                )
            } else {
                RBStateView(
                    kind: .empty,
                    title: "还没有会议录音",
                    message: "录满 20 分钟、或者分类含「会议」的录音会排在这里。",
                    actionTitle: "重新读取",
                    action: { Task { @MainActor in await load() } },
                    identifier: "meeting.empty"
                )
            }
        } else {
            if let loadError {
                RBErrorBanner(message: loadError) {
                    Task { @MainActor in await load() }
                }
            }
            meetingList
        }
    }

    private var meetingList: some View {
        VStack(alignment: .leading, spacing: 8) {
            RBSectionHeader(title: "会议", trailing: "\(meetings.count) 场")
            RBCardBox(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(meetings.enumerated()), id: \.element.id) { index, meeting in
                        if index > 0 {
                            Divider().padding(.leading, 60)
                        }
                        NavigationLink {
                            RBMeetingDetailView(recording: meeting)
                        } label: {
                            RBMeetingRow(recording: meeting)
                        }
                        .buttonStyle(PressableButtonStyle())
                        .accessibilityIdentifier("meeting.row")
                        .accessibilityValue(meeting.displayTitle)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("meeting.list")
        }
    }

    private var criteriaNote: some View {
        RBCardBox(padding: 12) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "这一屏只收会议录音。")
                        .scaledFont(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(verbatim: "「会议」= 分类含「会议」，或时长 ≥ 20 分钟。纪要段落来自整理稿的二级标题，没有的段落不画。")
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityIdentifier("meeting.criteriaNote")
    }

    @MainActor
    private func load() async {
        if !hasLoadedOnce || meetings.isEmpty {
            phase = .loading
        }
        do {
            let all = try await RBRecordingLibraryAPI.list(view: "active")
            let filtered = all
                .filter(RBMeetingFilter.isMeeting)
                .sorted { RBMeetingSort.date($0) > RBMeetingSort.date($1) }
            meetings = filtered
            phase = .loaded
            loadError = nil
            hasLoadedOnce = true
        } catch is CancellationError {
            return
        } catch {
            hasLoadedOnce = true
            if meetings.isEmpty {
                phase = .failed(error.localizedDescription)
            } else {
                phase = .loaded
                loadError = error.localizedDescription
            }
        }
    }
}

private enum RBMeetingSort {
    static func date(_ recording: RBLibraryRecording) -> Date {
        RBDate.parse(recording.recordedAt) ?? Date(timeIntervalSince1970: 0)
    }
}

// MARK: - 列表行

private struct RBMeetingRow: View {
    let recording: RBLibraryRecording

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "person.3")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.conduitAccent)
                .frame(width: 32, height: 32)
                .background(Color.conduitAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: recording.displayTitle)
                        .scaledFont(.callout.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    RBBadgeView(text: recording.statusName, tint: RBMeetingFilter.statusBadgeTint(recording))
                }
                Text(verbatim: metaLine)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let category = recording.category, !category.isEmpty {
                    RBBadgeView(text: category, tint: Color.conduitAccent)
                }
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var metaLine: String {
        var parts: [String] = []
        let date = RBUI.dateText(recording.recordedAt)
        if date != "—" { parts.append(date) }
        parts.append(RBMeetingFilter.durationText(recording))
        return parts.joined(separator: " · ")
    }
}

// MARK: - 会议详情

private struct RBMeetingDetailView: View {
    let recording: RBLibraryRecording

    private enum Phase: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    @State private var phase: Phase = .loading
    @State private var detail: RBLibraryRecording?
    @State private var digest: RBMeetingDigest?

    private var current: RBLibraryRecording { detail ?? recording }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    headerCard
                    content
                    sourceNote
                }
                .padding(.horizontal, RBUI.pagePadding)
                .padding(.top, 12)
                .padding(.bottom, 56)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(Text(verbatim: "会议纪要"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("meeting.detail")
        .task { await load() }
    }

    private var headerCard: some View {
        RBCardBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: current.displayTitle)
                        .scaledFont(.title3.weight(.semibold))
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    RBBadgeView(text: current.statusName, tint: RBMeetingFilter.statusBadgeTint(current))
                }
                Text(verbatim: metaLine)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                if let summary = digest?.summary, !summary.isEmpty {
                    Text(verbatim: summary)
                        .scaledFont(.footnote)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityIdentifier("meeting.detail.header")
    }

    private var metaLine: String {
        var parts: [String] = []
        let date = RBUI.dateText(current.recordedAt)
        if date != "—" { parts.append(date) }
        parts.append(RBMeetingFilter.durationText(current))
        if let category = current.category, !category.isEmpty {
            parts.append(category)
        }
        if let attendees = digest?.attendees, !attendees.isEmpty {
            parts.append("\(attendees.count) 人")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            RBStateView(kind: .loading, title: "正在读这场会议的纪要…", identifier: "meeting.detail.loading")
        case let .failed(message):
            RBMeetingDetailErrorView(message: message) {
                Task { @MainActor in await load() }
            }
        case .loaded:
            if let digest {
                if digest.hasSections {
                    digestSections(digest)
                } else {
                    RBStateView(
                        kind: .empty,
                        title: "还没整理出纪要",
                        message: "整理稿里没有可识别的「议题 / 结论 / 待办 / 与会者」小节。等 Mac 侧整理完再看，或到这条录音的详情页看原文。",
                        actionTitle: "重试",
                        action: { Task { @MainActor in await load() } },
                        identifier: "meeting.detail.empty"
                    )
                }
            } else {
                RBStateView(
                    kind: .empty,
                    title: "还没整理出纪要",
                    message: "整理稿还没生成。等 Mac 侧整理完再看。",
                    actionTitle: "重试",
                    action: { Task { @MainActor in await load() } },
                    identifier: "meeting.detail.empty"
                )
            }
        }
    }

    @ViewBuilder
    private func digestSections(_ digest: RBMeetingDigest) -> some View {
        if !digest.topics.isEmpty {
            section(
                title: digest.topicsTitle ?? "议题",
                lines: digest.topics,
                kind: .topic
            )
        }
        if !digest.decisions.isEmpty {
            section(title: "结论", lines: digest.decisions, kind: .decision)
        }
        if !digest.todos.isEmpty {
            section(title: "待办", lines: digest.todos, kind: .todo)
        }
        if !digest.attendees.isEmpty {
            attendeesSection(digest.attendees)
        }
    }

    private enum SegmentKind {
        case topic, decision, todo
    }

    private func section(title: String, lines: [RBMeetingLine], kind: SegmentKind) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RBSectionHeader(title: title, trailing: "\(lines.count) 条")
            RBCardBox(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                        if index > 0 {
                            Divider().padding(.leading, 16)
                        }
                        row(for: line, kind: kind)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func row(for line: RBMeetingLine, kind: SegmentKind) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol(for: kind))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint(for: kind))
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                if let title = line.title, !title.isEmpty {
                    Text(verbatim: title)
                        .scaledFont(.footnote.weight(.semibold))
                }
                Text(verbatim: line.text)
                    .scaledFont(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                if kind == .todo, let time = line.time {
                    Text(verbatim: "\(time) · 来自整理稿，还没派成任务")
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            if let time = line.time, kind != .todo {
                Text(verbatim: time)
                    .scaledFont(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.conduitAccent)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.conduitAccent.opacity(0.12), in: Capsule())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func symbol(for kind: SegmentKind) -> String {
        switch kind {
        case .topic: return "text.bubble"
        case .decision: return "checkmark.circle"
        case .todo: return "circle"
        }
    }

    private func tint(for kind: SegmentKind) -> Color {
        switch kind {
        case .topic: return .secondary
        case .decision: return .green
        case .todo: return .conduitAccent
        }
    }

    private func attendeesSection(_ attendees: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RBSectionHeader(title: "与会者", trailing: "\(attendees.count) 人")
            RBCardBox(padding: 12) {
                Text(verbatim: attendees.joined(separator: "、"))
                    .scaledFont(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var sourceNote: some View {
        RBCardBox(padding: 12) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 1)
                Text(verbatim: "以上段落都来自 Mac 侧整理稿的小节，没有的小节不画；行首的 mm:ss 是整理稿里标的时间点。")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("meeting.detail.note")
    }

    @MainActor
    private func load() async {
        phase = .loading
        let id = recording.id
        do {
            async let detailTask = RBRecordingLibraryAPI.detail(id: id)
            async let noteTask = RBRecordingLibraryAPI.text(id: id, kind: "note")
            let (freshDetail, note) = try await (detailTask, noteTask)
            detail = freshDetail
            digest = RBMeetingMarkdown.digest(note: note, detail: freshDetail)
            phase = .loaded
        } catch is CancellationError {
            return
        } catch {
            // 整理稿 404 由 RBRecordingLibraryAPI.text 折成 nil；走到这里的是真实错误。
            digest = nil
            phase = .failed(error.localizedDescription)
        }
    }
}

private struct RBMeetingDetailErrorView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        RBStateView(
            kind: .error,
            title: "纪要没读出来",
            message: message,
            actionTitle: "重试",
            action: retry,
            identifier: "meeting.detail.error"
        )
    }
}
