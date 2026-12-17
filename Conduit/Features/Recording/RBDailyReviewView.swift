//
//  RBDailyReviewView.swift
//  Conduit
//
//  屏 21「昨日回顾」：默认昨天，可任意切到过去日期。
//  数据面两个 GET：
//    GET /timeline?date=YYYY-MM-DD  → 当日录音与统计（轻投影）
//    GET /brain/daily/{date}        → 日报 markdown（404 / exists=false 降级为提示卡，不整屏报错）
//  日报解析：标题/段/列表/引用 → 摘要要点 / 未闭环 / 明天 / 原话。
//

import SwiftUI

// MARK: - 模型

struct RBDailyTimelineItem: Decodable, Identifiable, Equatable {
    let id: String
    let title: String
    let recordedAt: String
    let durationSeconds: Double
    let status: String
    let privacy: String

    private enum CodingKeys: String, CodingKey {
        case id, title, recordedAt, durationSeconds, status, privacy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        title = (try c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        recordedAt = (try c.decodeIfPresent(String.self, forKey: .recordedAt)) ?? ""
        durationSeconds = (try c.decodeIfPresent(Double.self, forKey: .durationSeconds)) ?? 0
        status = (try c.decodeIfPresent(String.self, forKey: .status)) ?? ""
        privacy = (try c.decodeIfPresent(String.self, forKey: .privacy)) ?? "normal"
    }
}

struct RBDailyTimelineResponse: Decodable {
    let ok: Bool?
    let date: String?
    let count: Int?
    let items: [RBDailyTimelineItem]?

    private enum CodingKeys: String, CodingKey {
        case ok, date, count, items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        date = try c.decodeIfPresent(String.self, forKey: .date)
        count = try c.decodeIfPresent(Int.self, forKey: .count)
        items = try c.decodeIfPresent([RBDailyTimelineItem].self, forKey: .items)
    }
}

struct RBDailyReviewResponse: Decodable {
    let ok: Bool?
    let date: String?
    let exists: Bool?
    let path: String?
    let markdown: String?

    private enum CodingKeys: String, CodingKey {
        case ok, date, exists, path, markdown
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        date = try c.decodeIfPresent(String.self, forKey: .date)
        exists = try c.decodeIfPresent(Bool.self, forKey: .exists)
        path = try c.decodeIfPresent(String.self, forKey: .path)
        markdown = try c.decodeIfPresent(String.self, forKey: .markdown)
    }
}

// MARK: - 日报解析

struct RBDailyPoint: Identifiable, Equatable {
    enum Kind: Equatable {
        case theme
        case decision
    }

    let id: String
    let kind: Kind
    let text: String
    let detail: String?
    let topic: String?
    let ref: String?
}

struct RBDailyLoop: Identifiable, Equatable {
    let id: String
    let text: String
    let note: String?
}

struct RBDailyQuote: Identifiable, Equatable {
    let id: String
    let text: String
    let ref: String?
}

struct RBDailyExtra: Identifiable, Equatable {
    let id: String
    let title: String
    let lines: [String]
}

struct RBDailyDigest: Equatable {
    var date: String
    var lead: String = ""
    var points: [RBDailyPoint] = []
    var loops: [RBDailyLoop] = []
    var todos: [String] = []
    var quotes: [RBDailyQuote] = []
    var notes: [String] = []
    var extras: [RBDailyExtra] = []

    var isEmptyDay: Bool {
        points.isEmpty && loops.isEmpty && todos.isEmpty && quotes.isEmpty
            && extras.isEmpty && notes.isEmpty
            && (lead.isEmpty || lead.contains("无记录"))
    }

    private enum Section: Equatable {
        case none
        case points
        case loops
        case todos
        case quotes
        case notes
        case extra(String)
    }

    static func parse(date: String, markdown: String) -> RBDailyDigest {
        var digest = RBDailyDigest(date: date)
        var section: Section = .none
        var inHTMLComment = false
        var extraLines: [String: [String]] = [:]
        var extraOrder: [String] = []

        for rawLine in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if inHTMLComment {
                if line.contains("-->") { inHTMLComment = false }
                continue
            }
            if line.hasPrefix("<!--") {
                if !line.contains("-->") { inHTMLComment = true }
                continue
            }
            if line.isEmpty { continue }
            if line.hasPrefix("## ") {
                let heading = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                section = sectionKind(heading)
                if case let .extra(name) = section, !extraOrder.contains(name) {
                    extraOrder.append(name)
                }
                continue
            }
            if line.hasPrefix("# ") { continue }

            if line.hasPrefix(">") {
                let body = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                guard !body.isEmpty else { continue }
                if case .quotes = section {
                    digest.quotes.append(RBDailyQuote(id: "q\(digest.quotes.count)", text: body, ref: nil))
                } else if case .notes = section {
                    digest.notes.append(body)
                } else if case .none = section {
                    digest.notes.append(body)
                } else {
                    digest.notes.append(body)
                }
                continue
            }

            let listBody = itemBody(line)
            switch section {
            case .none:
                if listBody == nil, digest.lead.isEmpty {
                    digest.lead = line
                }
            case .points:
                guard let body = listBody ?? (line.hasPrefix("|") ? nil : line) else { continue }
                guard !body.isEmpty else { continue }
                appendPoints(body, to: &digest)
            case .loops:
                guard let body = listBody ?? (line.hasPrefix("|") ? nil : line) else { continue }
                guard !body.isEmpty else { continue }
                appendLoop(body, to: &digest)
            case .todos:
                guard let body = listBody ?? (line.hasPrefix("|") ? nil : line) else { continue }
                guard !body.isEmpty else { continue }
                digest.todos.append(body)
            case .quotes:
                guard let body = listBody ?? (line.hasPrefix("|") ? nil : line) else { continue }
                guard !body.isEmpty else { continue }
                if body.hasPrefix(">") { continue }
                let (text, ref) = splitRef(body)
                guard !text.isEmpty else { continue }
                digest.quotes.append(RBDailyQuote(id: "q\(digest.quotes.count)", text: text, ref: ref))
            case .notes:
                digest.notes.append(listBody ?? line)
            case let .extra(name):
                let body = listBody ?? line
                if extraLines[name] == nil { extraLines[name] = [] }
                extraLines[name]?.append(body)
            }
        }

        for name in extraOrder {
            let lines = extraLines[name] ?? []
            guard !lines.isEmpty else { continue }
            digest.extras.append(RBDailyExtra(id: name, title: name, lines: lines))
        }
        return digest
    }

    private static func sectionKind(_ heading: String) -> Section {
        if heading.contains("未闭环") || heading.contains("没处理") || heading.contains("loop") {
            return .loops
        }
        if heading.contains("明天") || heading.contains("该做") || heading.contains("计划") || heading.contains("todo") {
            return .todos
        }
        if heading.contains("回看") || heading.contains("原话") || heading.contains("引用") || heading.contains("quote") {
            return .quotes
        }
        if heading.contains("想了什么") || heading.contains("点子") || heading.contains("要点")
            || heading.contains("摘要") || heading.contains("主题") || heading.contains("决定")
            || heading.contains("结论") {
            return .points
        }
        if heading.contains("备注") || heading.contains("说明") {
            return .notes
        }
        return .extra(heading)
    }

    private static func itemBody(_ line: String) -> String? {
        for marker in ["- ", "* ", "· ", "• "] where line.hasPrefix(marker) {
            let body = String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
            return body.isEmpty ? nil : body
        }
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 2 else { return nil }
        let rest = line.dropFirst(digits.count)
        for marker in [". ", "、", "．", "）", ")"] where rest.hasPrefix(marker) {
            let body = String(rest.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
            return body.isEmpty ? nil : body
        }
        return nil
    }

    private static func appendPoints(_ bullet: String, to digest: inout RBDailyDigest) {
        for prefix in ["想清楚：", "想清楚:", "想清楚了："] where bullet.hasPrefix(prefix) {
            let rest = String(bullet.dropFirst(prefix.count))
            let (text, ref) = splitRef(rest)
            guard !text.isEmpty else { return }
            digest.points.append(
                RBDailyPoint(
                    id: "d\(digest.points.count)",
                    kind: .decision,
                    text: text,
                    detail: "想清楚的一件事",
                    topic: nil,
                    ref: ref
                )
            )
            return
        }

        var topic = ""
        var count = 0
        var body = bullet
        if let colon = bullet.range(of: "）：") {
            let head = String(bullet[..<colon.lowerBound])
            if let open = head.lastIndex(of: "（"),
               let parsed = Int(head[head.index(after: open)...]) {
                topic = String(head[..<open]).trimmingCharacters(in: .whitespaces)
                count = parsed
                body = String(bullet[colon.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
        }

        var titles: [String] = []
        var ref: String?
        for part in body.replacingOccurrences(of: ";", with: "；").split(separator: "；") {
            let (text, partRef) = splitRef(String(part))
            guard !text.isEmpty else { continue }
            titles.append(text)
            if ref == nil { ref = partRef }
        }

        let text = titles.isEmpty ? topic : titles.joined(separator: " · ")
        guard !text.isEmpty else { return }
        let detail: String? = topic.isEmpty
            ? nil
            : "「\(topic)」· \(max(count, titles.count)) 条"
        digest.points.append(
            RBDailyPoint(
                id: "t\(digest.points.count)",
                kind: .theme,
                text: text,
                detail: detail,
                topic: topic.isEmpty ? nil : topic,
                ref: ref
            )
        )
    }

    private static func appendLoop(_ bullet: String, to digest: inout RBDailyDigest) {
        var text = bullet
        var note: String?
        if bullet.hasSuffix("）"), let open = bullet.lastIndex(of: "（") {
            let inner = String(bullet[bullet.index(after: open)..<bullet.index(before: bullet.endIndex)])
            if !inner.isEmpty, inner.count <= 24 {
                text = String(bullet[..<open]).trimmingCharacters(in: .whitespaces)
                note = inner
            }
        }
        digest.loops.append(RBDailyLoop(id: "l\(digest.loops.count)", text: text, note: note))
    }

    private static func splitRef(_ raw: String) -> (text: String, ref: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard let close = trimmed.lastIndex(of: "]"),
              let open = trimmed[..<close].lastIndex(of: "["),
              close > open else {
            return (trimmed, nil)
        }
        let inner = trimmed[trimmed.index(after: open)..<close]
        let isRefLike = !inner.isEmpty && inner.count <= 40 && inner.allSatisfy {
            $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_"
        }
        guard isRefLike else { return (trimmed, nil) }
        var text = String(trimmed[..<open]).trimmingCharacters(in: .whitespaces)
        while let last = text.last, "；;，,、".contains(last) {
            text.removeLast()
        }
        return (text, String(inner))
    }
}

// MARK: - API

enum RBDailyAPI {
    static func timeline(date: String) async throws -> RBDailyTimelineResponse {
        try await RBAPIClient.get(
            RBDailyTimelineResponse.self,
            path: "timeline",
            queryItems: [URLQueryItem(name: "date", value: date)]
        )
    }

    /// GET /brain/daily/{date}；404 返回 nil（旧服务端或没有路由），由界面降级成提示卡。
    static func daily(date: String) async throws -> RBDailyReviewResponse? {
        guard let data = try await RBAPIClient.dataIfExists(path: "brain/daily/\(date)") else {
            return nil
        }
        return try RBAPIClient.decode(RBDailyReviewResponse.self, from: data)
    }
}

// MARK: - 屏 21

struct RBDailyReviewView: View {
    var onOpenRecording: (String) -> Void

    init(onOpenRecording: @escaping (String) -> Void = { _ in }) {
        self.onOpenRecording = onOpenRecording
        _dayKey = State(initialValue: RBDailyCalendar.shift(RBDate.dayKey(), by: -1))
    }

    private enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    @State private var dayKey: String
    @State private var items: [RBDailyTimelineItem] = []
    @State private var digest: RBDailyDigest?
    @State private var digestNote: String?
    @State private var timelineError: String?
    @State private var phase: Phase = .idle
    @State private var requestSeq = 0

    private var todayKey: String { RBDate.dayKey() }
    private var canGoForward: Bool { dayKey < todayKey }
    private var isToday: Bool { dayKey == todayKey }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            VStack(alignment: .leading, spacing: 0) {
                dateHeader
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        mainContent
                    }
                    .padding(.horizontal, RBUI.pagePadding)
                    .padding(.top, 4)
                    .padding(.bottom, 56)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.immediately)
            }
        }
        .navigationTitle(Text(verbatim: "昨日回顾"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.21")
        .task(id: dayKey) {
            await load()
        }
    }

    // MARK: 日期头

    private var dateHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            arrowButton(system: "chevron.left", label: "前一天", identifier: "review-prev") {
                step(-1)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: RBDailyCalendar.dayTitle(dayKey))
                    .scaledFont(.title3.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(verbatim: daySubtitle)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            arrowButton(system: "arrow.clockwise", label: "刷新", identifier: "review-refresh") {
                Task { @MainActor in await load() }
            }

            RBQuietButton(
                title: "回到今天",
                isDisabled: isToday,
                identifier: "review-today"
            ) {
                goToday()
            }

            arrowButton(
                system: "chevron.right",
                label: "后一天",
                identifier: "review-next",
                enabled: canGoForward
            ) {
                step(1)
            }
        }
        .padding(.horizontal, RBUI.pagePadding)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    private func arrowButton(
        system: String,
        label: String,
        identifier: String,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.5))
                .frame(width: 34, height: 34)
                .background(Color.primary.opacity(0.06), in: Circle())
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(!enabled)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityIdentifier(identifier)
    }

    private var daySubtitle: String {
        var parts = [RBDailyCalendar.weekdayText(dayKey), RBDailyCalendar.relativeText(dayKey, today: todayKey)]
        if !items.isEmpty {
            parts.append("\(items.count) 段")
        } else if phase == .loading {
            parts.append("正在读…")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: 正文

    @ViewBuilder
    private var mainContent: some View {
        if showsLoading {
            RBStateView(kind: .loading, title: "正在读这一天的记录…", identifier: "review.loading")
        } else if let message = errorText {
            RBStateView(
                kind: .error,
                title: "这天没读到",
                message: message,
                actionTitle: "重试",
                action: { Task { @MainActor in await load() } },
                identifier: "review.error"
            )
        } else if isEmptyScreen {
            VStack(alignment: .leading, spacing: 12) {
                emptyState
                if let note = digestNote {
                    digestNoteCard(note)
                }
            }
        } else {
            if let timelineError {
                RBErrorBanner(message: timelineError) {
                    Task { @MainActor in await load() }
                }
            }
            summaryCard
            if digest == nil, let note = digestNote {
                digestNoteCard(note)
            }
            if let digest {
                if !digest.points.isEmpty {
                    pointsSection(digest)
                }
                if !digest.loops.isEmpty {
                    loopsSection(digest)
                }
                if !digest.todos.isEmpty {
                    todosSection(digest)
                }
                if !digest.quotes.isEmpty {
                    quotesSection(digest)
                }
                if !digest.notes.isEmpty {
                    notesSection(digest)
                }
                ForEach(digest.extras) { extra in
                    extrasSection(extra)
                }
            }
            recordingsSection
            footerNote
        }
    }

    private var showsLoading: Bool {
        if !items.isEmpty || digest != nil { return false }
        switch phase {
        case .idle, .loading: return true
        case .loaded, .failed: return false
        }
    }

    private var errorText: String? {
        guard items.isEmpty, digest == nil else { return nil }
        if case let .failed(message) = phase { return message }
        return nil
    }

    private var isEmptyScreen: Bool {
        guard items.isEmpty else { return false }
        guard let digest else { return true }
        return digest.isEmptyDay
    }

    private var emptyState: some View {
        RBStateView(
            kind: .empty,
            title: isToday ? "今天还没有记录" : "这天没有记录",
            message: isToday
                ? "还没录音，也还没有日报。录一段，晚点回来看看这一天。"
                : "\(RBDailyCalendar.dayTitle(dayKey))没有录音，也没有日报。用上面的箭头换个日子看看。",
            actionTitle: isToday ? nil : "回到今天",
            action: isToday ? nil : { goToday() },
            identifier: "review.empty"
        )
    }

    private var summaryCard: some View {
        RBCardBox(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: digest == nil ? "这天的账" : "一句总结")
                        .scaledFont(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(verbatim: summarySentence)
                        .scaledFont(.callout)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("review-summary")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                Divider()
                HStack(alignment: .top, spacing: 8) {
                    stat(value: "\(items.count)", label: "段录音", tint: Color.conduitAccent)
                    stat(value: compactDuration(totalSeconds), label: "时长", tint: Color.conduitAccent)
                    stat(value: "\(organizedCount)", label: "已整理", tint: Color.conduitAccent)
                    stat(
                        value: "\(loopCount)",
                        label: "待办",
                        tint: loopCount > 0 ? Color.orange : Color.conduitAccent
                    )
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review-stats")
    }

    private func stat(value: String, label: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: value)
                .scaledFont(.headline.weight(.semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(verbatim: label)
                .scaledFont(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var summarySentence: String {
        if let digest {
            var parts: [String] = []
            if !digest.lead.isEmpty, !digest.lead.contains("无记录") {
                parts.append(digest.lead)
            }
            let topics = digest.points
                .filter { $0.kind == .theme }
                .compactMap(\.topic)
                .prefix(2)
            if !topics.isEmpty {
                parts.append("聊到" + topics.map { "「\($0)」" }.joined(separator: "、") + "。")
            }
            if !digest.loops.isEmpty {
                parts.append("还有 \(digest.loops.count) 件没处理。")
            }
            if !parts.isEmpty { return parts.joined() }
        }
        guard !items.isEmpty else { return "这天没有记录。" }
        return "这天记了 \(items.count) 段、共 \(durationSpoken)，其中 \(organizedCount) 段整理完。"
    }

    private func digestNoteCard(_ note: String) -> some View {
        RBCardBox(padding: 12) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color.conduitAccent)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "日报提示")
                        .scaledFont(.callout.weight(.semibold))
                    Text(verbatim: note)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review-digest-missing")
    }

    private func pointsSection(_ digest: RBDailyDigest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RBSectionHeader(title: "摘要要点", trailing: "\(digest.points.count) 条")
            RBCardBox(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(digest.points.enumerated()), id: \.element.id) { index, point in
                        if index > 0 { Divider().padding(.leading, 16) }
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: point.kind == .decision ? "checkmark.seal" : "square.stack.3d.up")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.conduitAccent)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: point.text)
                                    .scaledFont(.footnote.weight(.semibold))
                                    .fixedSize(horizontal: false, vertical: true)
                                if let detail = point.detail, !detail.isEmpty {
                                    Text(verbatim: detail)
                                        .scaledFont(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                            if let time = matchedTime(for: point.ref) {
                                Text(verbatim: time)
                                    .scaledFont(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 2)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review-points")
    }

    private func loopsSection(_ digest: RBDailyDigest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RBSectionHeader(title: "未闭环", trailing: "\(digest.loops.count) 件")
            RBCardBox(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(digest.loops.enumerated()), id: \.element.id) { index, loop in
                        if index > 0 { Divider().padding(.leading, 16) }
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "circle.dashed")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.orange)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: loop.text)
                                    .scaledFont(.footnote.weight(.semibold))
                                    .fixedSize(horizontal: false, vertical: true)
                                if let note = loop.note, !note.isEmpty {
                                    Text(verbatim: note)
                                        .scaledFont(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review-loops")
    }

    private func todosSection(_ digest: RBDailyDigest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RBSectionHeader(title: "明天", trailing: "\(digest.todos.count) 件")
            RBCardBox(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(digest.todos.enumerated()), id: \.offset) { index, todo in
                        if index > 0 { Divider().padding(.leading, 16) }
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "circle")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.conduitAccent)
                                .padding(.top, 2)
                            Text(verbatim: todo)
                                .scaledFont(.footnote)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review-todos")
    }

    private func quotesSection(_ digest: RBDailyDigest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RBSectionHeader(title: "原话", trailing: "\(digest.quotes.count) 条")
            RBCardBox(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(digest.quotes.enumerated()), id: \.element.id) { index, quote in
                        if index > 0 { Divider().padding(.leading, 16) }
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "quote.opening")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.conduitAccent)
                                .padding(.top, 2)
                            Text(verbatim: quote.text)
                                .scaledFont(.footnote)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            if let time = matchedTime(for: quote.ref) {
                                Text(verbatim: time)
                                    .scaledFont(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 2)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review-quotes")
    }

    private func notesSection(_ digest: RBDailyDigest) -> some View {
        RBCardBox(padding: 12) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(digest.notes.enumerated()), id: \.offset) { _, note in
                    Text(verbatim: note)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityIdentifier("review-notes")
    }

    private func extrasSection(_ extra: RBDailyExtra) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RBSectionHeader(title: extra.title, trailing: "\(extra.lines.count) 条")
            RBCardBox(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(extra.lines.enumerated()), id: \.offset) { index, line in
                        if index > 0 { Divider().padding(.leading, 16) }
                        Text(verbatim: line)
                            .scaledFont(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                    }
                }
            }
        }
    }

    private var recordingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            RBSectionHeader(title: "这天录的", trailing: "\(items.count) 段")
            if items.isEmpty {
                RBCardBox(padding: 12) {
                    Text(verbatim: "这一天没有录音。")
                        .scaledFont(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                RBCardBox(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { Divider().padding(.leading, 52) }
                            Button {
                                onOpenRecording(item.id)
                            } label: {
                                recordingRow(item)
                            }
                            .buttonStyle(PressableButtonStyle())
                            .accessibilityIdentifier("review.rec.\(item.id)")
                            .accessibilityValue(item.title)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review-recordings")
    }

    private func recordingRow(_ item: RBDailyTimelineItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(verbatim: clockText(item.recordedAt))
                .scaledFont(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名录音" : item.title)
                    .scaledFont(.footnote.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(verbatim: recordingDetail(item))
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 3)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func recordingDetail(_ item: RBDailyTimelineItem) -> String {
        var parts = [compactDuration(item.durationSeconds)]
        let status = RBDailyStatus.text(item.status)
        if !status.isEmpty { parts.append(status) }
        if item.privacy == "private" { parts.append("私密") }
        if item.privacy == "secret" { parts.append("机密") }
        return parts.joined(separator: " · ")
    }

    private var footerNote: some View {
        Text(verbatim: "日报由 Mac 上的大脑每天写一份，这里只读展示；点一条录音可以回到原文。")
            .scaledFont(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .padding(.top, 4)
    }

    // MARK: 统计

    private var organizedCount: Int {
        items.filter { $0.status == "summarized" }.count
    }

    private var loopCount: Int {
        digest?.loops.count ?? 0
    }

    private var totalSeconds: Double {
        items.reduce(0) { $0 + $1.durationSeconds }
    }

    private func compactDuration(_ seconds: Double) -> String {
        let safe = max(0, seconds)
        let minutes = Int((safe / 60).rounded())
        if minutes >= 60 {
            let hours = minutes / 60
            let rest = minutes % 60
            return rest == 0 ? "\(hours)h" : "\(hours)h\(rest)"
        }
        if minutes > 0 { return "\(minutes)m" }
        return "\(Int(safe.rounded()))s"
    }

    private var durationSpoken: String {
        let minutes = Int((max(0, totalSeconds) / 60).rounded())
        if minutes >= 60 {
            let hours = minutes / 60
            let rest = minutes % 60
            return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分钟"
        }
        if minutes > 0 { return "\(minutes) 分钟" }
        return "\(Int(max(0, totalSeconds).rounded())) 秒"
    }

    private func clockText(_ raw: String) -> String {
        if let date = RBDate.parse(raw) {
            return RBDate.clockFormatter.string(from: date)
        }
        if let t = raw.firstIndex(of: "T") {
            let tail = raw[raw.index(after: t)...].prefix(5)
            if tail.count == 5 { return String(tail) }
        }
        return "--:--"
    }

    private func matchedTime(for ref: String?) -> String? {
        guard let ref, !ref.isEmpty else { return nil }
        let wanted = ref.lowercased()
        let match = items.first { item in
            let id = item.id.lowercased()
            guard !id.isEmpty else { return false }
            return id == wanted || id.hasPrefix(wanted) || wanted.hasPrefix(id)
        }
        guard let match else { return nil }
        let time = clockText(match.recordedAt)
        return time == "--:--" ? nil : time
    }

    // MARK: 日期切换与取数

    private func step(_ delta: Int) {
        let next = RBDailyCalendar.shift(dayKey, by: delta)
        if next > todayKey { return }
        guard next != dayKey else { return }
        resetForNewDay(next)
    }

    private func goToday() {
        let today = todayKey
        guard dayKey != today else { return }
        resetForNewDay(today)
    }

    private func resetForNewDay(_ key: String) {
        dayKey = key
        items = []
        digest = nil
        digestNote = nil
        timelineError = nil
        phase = .idle
        requestSeq &+= 1
    }

    @MainActor
    private func load() async {
        requestSeq &+= 1
        let seq = requestSeq
        let wanted = dayKey
        if items.isEmpty, digest == nil {
            phase = .loading
        }
        timelineError = nil

        var timelineFailure: String?
        do {
            let response = try await RBDailyAPI.timeline(date: wanted)
            guard seq == requestSeq, wanted == dayKey else { return }
            items = response.items ?? []
        } catch is CancellationError {
            return
        } catch {
            guard seq == requestSeq, wanted == dayKey else { return }
            items = []
            timelineFailure = error.localizedDescription
        }

        do {
            let response = try await RBDailyAPI.daily(date: wanted)
            guard seq == requestSeq, wanted == dayKey else { return }
            if let response {
                let markdown = (response.markdown ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if response.exists ?? false, !markdown.isEmpty {
                    digest = RBDailyDigest.parse(date: wanted, markdown: response.markdown ?? "")
                    digestNote = nil
                } else {
                    digest = nil
                    digestNote = "这一天的日报还没生成（Mac 上每天自动写一份）。下面是当天的统计和录音。"
                }
            } else {
                digest = nil
                digestNote = "这一天的日报还没生成（或服务端暂未提供日报接口）。下面是当天的统计和录音。"
            }
        } catch is CancellationError {
            return
        } catch {
            guard seq == requestSeq, wanted == dayKey else { return }
            digest = nil
            digestNote = "日报没取到（\(error.localizedDescription)）。下面是当天的统计和录音。"
        }

        guard seq == requestSeq, wanted == dayKey else { return }
        if let timelineFailure {
            if items.isEmpty, digest == nil {
                phase = .failed(timelineFailure)
            } else {
                timelineError = timelineFailure
                phase = .loaded
            }
        } else {
            phase = .loaded
        }
    }
}

// MARK: - 日期文案

private enum RBDailyCalendar {
    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "EEE"
        return f
    }()

    static func date(fromKey key: String) -> Date? {
        RBDate.dayOnly.date(from: key)
    }

    static func shift(_ key: String, by days: Int) -> String {
        guard let date = date(fromKey: key) else { return key }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        guard let next = calendar.date(byAdding: .day, value: days, to: date) else { return key }
        return RBDate.dayKeyFormatter.string(from: next)
    }

    static func dayTitle(_ key: String) -> String {
        guard let date = date(fromKey: key) else { return key }
        return RBDate.monthDayFormatter.string(from: date)
    }

    static func weekdayText(_ key: String) -> String {
        guard let date = date(fromKey: key) else { return "" }
        return weekdayFormatter.string(from: date)
    }

    static func relativeText(_ key: String, today: String) -> String {
        guard let from = date(fromKey: key), let to = date(fromKey: today) else { return "" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let days = calendar.dateComponents([.day], from: from, to: to).day ?? 0
        switch days {
        case 0: return "今天"
        case 1: return "昨天"
        case 2: return "前天"
        case 3...: return "\(days) 天前"
        default: return "\(-days) 天后"
        }
    }
}

private enum RBDailyStatus {
    static func text(_ raw: String) -> String {
        switch raw {
        case "received": return "刚收到"
        case "transcribing": return "转写中"
        case "transcribed": return "待整理"
        case "channel_pending": return "等通道"
        case "summarizing": return "整理中"
        case "summarized": return "已整理"
        case "transcribe_failed", "failed": return "失败"
        default: return ""
        }
    }
}
