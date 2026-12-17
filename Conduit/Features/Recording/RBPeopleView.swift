//
//  RBPeopleView.swift
//  Conduit
//
//  屏 18「人」：GET /people 读人名索引、本地搜索、触发并轮询 /people/rebuild、
//  详情 GET /people?id=<中文名>。只读服务端缓存（builtAt 为空是空态，不是网络错误）。
//  所有请求经 RBAPIClient（Hermes 插件代理），不直连 receiver。
//

import SwiftUI

// MARK: - 模型

struct RBPeopleItem: Decodable, Identifiable, Equatable {
    let name: String
    let mentions: Int
    let durationSecondsTotal: Double
    let lastAt: String?

    var id: String { name }

    private enum CodingKeys: String, CodingKey {
        case name, mentions, durationSecondsTotal, lastAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        mentions = (try c.decodeIfPresent(Int.self, forKey: .mentions)) ?? 0
        durationSecondsTotal = (try c.decodeIfPresent(Double.self, forKey: .durationSecondsTotal)) ?? 0
        lastAt = try c.decodeIfPresent(String.self, forKey: .lastAt)
    }

    init(name: String, mentions: Int, durationSecondsTotal: Double, lastAt: String?) {
        self.name = name
        self.mentions = mentions
        self.durationSecondsTotal = durationSecondsTotal
        self.lastAt = lastAt
    }
}

struct RBPeopleListResponse: Decodable {
    let ok: Bool?
    let count: Int?
    let builtAt: String?
    let items: [RBPeopleItem]?

    private enum CodingKeys: String, CodingKey {
        case ok, count, builtAt, items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        count = try c.decodeIfPresent(Int.self, forKey: .count)
        builtAt = try c.decodeIfPresent(String.self, forKey: .builtAt)
        items = try c.decodeIfPresent([RBPeopleItem].self, forKey: .items)
    }
}

struct RBPeopleRebuildStart: Decodable {
    let ok: Bool?
    let jobId: String?
    let status: String?
    let started: Bool?

    private enum CodingKeys: String, CodingKey {
        case ok, jobId, status, started
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        jobId = try c.decodeIfPresent(String.self, forKey: .jobId)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        started = try c.decodeIfPresent(Bool.self, forKey: .started)
    }
}

struct RBPeopleRebuildStatus: Decodable {
    let ok: Bool?
    let running: Bool?
    let startedAt: String?
    let finished: Bool?
    let total: Int?
    let error: String?

    private enum CodingKeys: String, CodingKey {
        case ok, running, startedAt, finished, total, error
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        running = try c.decodeIfPresent(Bool.self, forKey: .running)
        startedAt = try c.decodeIfPresent(String.self, forKey: .startedAt)
        finished = try c.decodeIfPresent(Bool.self, forKey: .finished)
        total = try c.decodeIfPresent(Int.self, forKey: .total)
        error = try c.decodeIfPresent(String.self, forKey: .error)
    }
}

struct RBPeopleRecordingRef: Decodable, Identifiable {
    let id: String
    let title: String
    let recordedAt: String?
    let quote: String?

    private enum CodingKeys: String, CodingKey {
        case id, title, recordedAt, quote
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        title = (try c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        recordedAt = try c.decodeIfPresent(String.self, forKey: .recordedAt)
        quote = try c.decodeIfPresent(String.self, forKey: .quote)
    }
}

struct RBPersonDetail: Decodable {
    let ok: Bool?
    let name: String
    let mentions: Int
    let durationSecondsTotal: Double
    let lastAt: String?
    let recordings: [RBPeopleRecordingRef]

    private enum CodingKeys: String, CodingKey {
        case ok, name, mentions, durationSecondsTotal, lastAt, recordings
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        name = (try c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        mentions = (try c.decodeIfPresent(Int.self, forKey: .mentions)) ?? 0
        durationSecondsTotal = (try c.decodeIfPresent(Double.self, forKey: .durationSecondsTotal)) ?? 0
        lastAt = try c.decodeIfPresent(String.self, forKey: .lastAt)
        recordings = (try c.decodeIfPresent([RBPeopleRecordingRef].self, forKey: .recordings)) ?? []
    }
}

// MARK: - API

enum RBPeopleAPI {
    static func list() async throws -> RBPeopleListResponse {
        try await RBAPIClient.get(RBPeopleListResponse.self, path: "people")
    }

    static func rebuild() async throws -> RBPeopleRebuildStart {
        try await RBAPIClient.send(
            RBPeopleRebuildStart.self,
            method: "POST",
            path: "people/rebuild",
            json: nil
        )
    }

    static func rebuildStatus() async throws -> RBPeopleRebuildStatus {
        try await RBAPIClient.get(RBPeopleRebuildStatus.self, path: "people/rebuild")
    }

    static func detail(name: String) async throws -> RBPersonDetail {
        try await RBAPIClient.get(
            RBPersonDetail.self,
            path: "people",
            queryItems: [URLQueryItem(name: "id", value: name)]
        )
    }
}

// MARK: - 屏 18

struct RBPeopleView: View {
    init() {}

    private enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    private enum RebuildState: Equatable {
        case idle
        case running
        case failed(String)

        var isRunning: Bool { self == .running }
    }

    @State private var query = ""
    @State private var items: [RBPeopleItem] = []
    @State private var builtAt: String?
    @State private var phase: Phase = .idle
    @State private var loadError: String?
    @State private var rebuild: RebuildState = .idle
    @State private var rebuildTotal = 0
    @State private var rebuildNotice: String?
    @State private var pollTask: Task<Void, Never>?
    @State private var hasLoadedOnce = false

    var body: some View {
        RBPageScaffold {
            VStack(alignment: .leading, spacing: 12) {
                RBPageHeader(title: "人", subtitle: countNote) {
                    RBQuietButton(
                        title: "刷新",
                        systemImage: "arrow.clockwise",
                        identifier: "people.refresh"
                    ) {
                        Task { @MainActor in await load() }
                    }
                }

                RBInputField(
                    placeholder: "搜人名",
                    text: $query,
                    identifier: "peopleSearchField"
                )

                rebuildCard

                content

                if !items.isEmpty && filteredItems.isEmpty {
                    RBStateView(
                        kind: .empty,
                        title: "没有匹配「\(trimmedQuery)」",
                        message: "换个名字试试，或者清空搜索看全部人名。",
                        actionTitle: "清空搜索",
                        action: { query = "" },
                        identifier: "people.noMatch"
                    )
                } else if !items.isEmpty {
                    peopleList
                    peopleNote
                }
            }
        }
        .navigationTitle(Text(verbatim: "人"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.18")
        .task {
            await load()
            await checkRebuildStatus()
        }
        .onDisappear {
            pollTask?.cancel()
            pollTask = nil
        }
    }

    // MARK: 基础

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredItems: [RBPeopleItem] {
        let keyword = trimmedQuery
        guard !keyword.isEmpty else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(keyword) }
    }

    private var countNote: String? {
        guard !items.isEmpty else { return nil }
        let shown = filteredItems.count
        if shown == items.count { return "\(shown) 位" }
        return "\(shown) / \(items.count) 位"
    }

    private var shownError: String? {
        if case let .failed(message) = phase, items.isEmpty { return message }
        return loadError
    }

    // MARK: 重建卡片

    private var rebuildCard: some View {
        RBCardBox(padding: 12) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.conduitAccent)
                    .frame(width: 32, height: 32)
                    .background(Color.conduitAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "人名索引")
                        .scaledFont(.callout.weight(.semibold))
                    Text(verbatim: rebuildLine)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    if let rebuildNotice, !rebuildNotice.isEmpty {
                        Text(verbatim: rebuildNotice)
                            .scaledFont(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 8)
                rebuildAction
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("people.rebuildCard")
    }

    private var rebuildLine: String {
        switch rebuild {
        case .running:
            if rebuildTotal > 0 { return "正在重建：共 \(rebuildTotal) 条录音，可以先离开这一页。" }
            return "正在重建，可以先离开这一页。"
        case let .failed(message):
            return message
        case .idle:
            if let text = RBPeopleDate.short(builtAt) {
                return "上次重建 \(text)。重建会把全部录音重新抽一遍人名。"
            }
            return "还没重建过。重建会把全部录音重新抽一遍人名，后台跑。"
        }
    }

    @ViewBuilder
    private var rebuildAction: some View {
        if rebuild.isRunning {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text(verbatim: "重建中")
                    .scaledFont(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("peopleRebuildSpinner")
        } else {
            RBQuietButton(
                title: rebuildFailed ? "重试" : "重建",
                systemImage: "arrow.triangle.2.circlepath",
                identifier: "peopleRebuildButton"
            ) {
                beginRebuild()
            }
        }
    }

    private var rebuildFailed: Bool {
        if case .failed = rebuild { return true }
        return false
    }

    // MARK: 内容

    @ViewBuilder
    private var content: some View {
        if items.isEmpty {
            if phase == .loading || phase == .idle {
                RBStateView(kind: .loading, title: "正在读取人名…", identifier: "people.loading")
            } else if let error = shownError {
                RBStateView(
                    kind: .error,
                    title: "人名没载入成功",
                    message: error,
                    actionTitle: "重试",
                    action: { Task { @MainActor in await load() } },
                    identifier: "people.error"
                )
            } else {
                RBStateView(
                    kind: .empty,
                    title: "还没有人名",
                    message: emptyMessage,
                    actionTitle: "重建索引",
                    action: { beginRebuild() },
                    identifier: "people.empty"
                )
            }
        } else if let error = loadError {
            RBErrorBanner(message: error) {
                Task { @MainActor in await load() }
            }
        }
    }

    private var emptyMessage: String {
        if builtAt == nil {
            return "人名索引还没重建过（不是网络失败）。重建一次，就会把全部录音里提到的人抽出来；目录里没有录音时这里会一直是空的。"
        }
        return "索引里还没有抽到人名。目录里没有录音时这里会一直是空的。"
    }

    private var peopleList: some View {
        VStack(alignment: .leading, spacing: 8) {
            RBSectionHeader(title: "按人看", trailing: "\(filteredItems.count) 位")
            RBCardBox(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(filteredItems.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            Divider().padding(.leading, 64)
                        }
                        NavigationLink {
                            RBPeopleDetailView(name: item.name)
                        } label: {
                            RBPeopleRow(item: item)
                        }
                        .buttonStyle(PressableButtonStyle())
                        .accessibilityIdentifier("peopleRow")
                        .accessibilityValue(item.name)
                    }
                }
            }
        }
    }

    private var peopleNote: some View {
        RBCardBox(padding: 12) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.orange)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "没有说话人分离。")
                        .scaledFont(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(verbatim: "人名是从标题、转写和说话人标签里抽的，重名会算成同一个人；「最近」是最后一次被提到的录音时间。缓存没重建过时这里为空，不是网络失败。")
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityIdentifier("people.note")
    }

    // MARK: 载入

    @MainActor
    private func load() async {
        if !hasLoadedOnce || items.isEmpty {
            phase = .loading
        }
        do {
            let response = try await RBPeopleAPI.list()
            items = response.items ?? []
            builtAt = response.builtAt
            phase = .loaded
            loadError = nil
            hasLoadedOnce = true
        } catch is CancellationError {
            return
        } catch {
            hasLoadedOnce = true
            if items.isEmpty {
                phase = .failed(error.localizedDescription)
            } else {
                phase = .loaded
                loadError = error.localizedDescription
            }
        }
    }

    // MARK: 重建

    private func beginRebuild() {
        guard !rebuild.isRunning else { return }
        pollTask?.cancel()
        rebuildNotice = nil
        rebuild = .running
        rebuildTotal = 0
        pollTask = Task { @MainActor in
            await runRebuild()
        }
    }

    @MainActor
    private func runRebuild() async {
        do {
            let started = try await RBPeopleAPI.rebuild()
            if started.started == false {
                rebuildNotice = "已经有一次在重建了，跟着这次进度走。"
            }
        } catch is CancellationError {
            rebuild = .idle
            return
        } catch {
            rebuild = .failed(error.localizedDescription)
            return
        }
        await pollLoop()
    }

    /// 重建在 Mac 侧后台跑，每 1.5 秒查一次进度；离开页面由 onDisappear 取消。
    @MainActor
    private func pollLoop() async {
        var failures = 0
        for _ in 0..<200 {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if Task.isCancelled { return }
            do {
                let status = try await RBPeopleAPI.rebuildStatus()
                failures = 0
                if let total = status.total, total > 0 { rebuildTotal = total }
                if let error = status.error, !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    rebuild = .failed("重建失败：\(error)")
                    return
                }
                if !(status.running ?? false) {
                    rebuild = .idle
                    await load()
                    return
                }
            } catch is CancellationError {
                return
            } catch {
                failures += 1
                if failures >= 5 {
                    rebuild = .failed(error.localizedDescription)
                    return
                }
            }
        }
        rebuild = .failed("重建跑了很久还没结束，稍后刷新看看。")
    }

    @MainActor
    private func checkRebuildStatus() async {
        do {
            let status = try await RBPeopleAPI.rebuildStatus()
            if let total = status.total, total > 0 { rebuildTotal = total }
            if let error = status.error, !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !(status.running ?? false) {
                rebuild = .failed("上次重建失败：\(error)")
                return
            }
            guard status.running ?? false else { return }
            rebuild = .running
            pollTask?.cancel()
            pollTask = Task { @MainActor in
                await pollLoop()
            }
        } catch is CancellationError {
            return
        } catch {
            // 查进度失败不打扰列表；用户点重建时才把真实原因摆出来。
            return
        }
    }
}

// MARK: - 人名行

private struct RBPeopleRow: View {
    let item: RBPeopleItem

    private var initial: String {
        let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "？" : String(trimmed.prefix(1))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: initial)
                .scaledFont(.headline.weight(.semibold))
                .foregroundStyle(Color.conduitAccent)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.conduitAccent.opacity(0.12)))

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: item.name.isEmpty ? "（未命名）" : item.name)
                        .scaledFont(.callout.weight(.semibold))
                        .lineLimit(1)
                    RBBadgeView(text: "见 \(item.mentions) 次", tint: item.mentions >= 3 ? Color.orange : Color.secondary)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                Text(verbatim: lastLine)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 12) {
                    Text(verbatim: "提及 \(item.mentions) 条")
                    Text(verbatim: "累计 \(RBPeopleDate.durationText(item.durationSecondsTotal))")
                }
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var lastLine: String {
        if let text = RBPeopleDate.short(item.lastAt) {
            return "最近 \(text)"
        }
        return "还没有最近记录"
    }
}

// MARK: - 单人详情

private struct RBPeopleDetailView: View {
    let name: String

    private enum Phase: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    @State private var phase: Phase = .loading
    @State private var detail: RBPersonDetail?

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let detail {
                        header(detail)
                        mentionSection(detail)
                    } else {
                        switch phase {
                        case .loading:
                            RBStateView(kind: .loading, title: "正在载入 \(name)…", identifier: "person.loading")
                        case let .failed(message):
                            RBStateView(
                                kind: .error,
                                title: "没载入成功",
                                message: message,
                                actionTitle: "重试",
                                action: { Task { @MainActor in await load() } },
                                identifier: "person.error"
                            )
                        case .loaded:
                            RBStateView(kind: .empty, title: "这个人还没有详情", identifier: "person.empty")
                        }
                    }
                }
                .padding(.horizontal, RBUI.pagePadding)
                .padding(.top, 12)
                .padding(.bottom, 56)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(Text(verbatim: name.isEmpty ? "人" : name))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("person.detail")
        .task { await load() }
    }

    private func header(_ detail: RBPersonDetail) -> some View {
        RBCardBox {
            HStack(alignment: .center, spacing: 12) {
                Text(verbatim: String((detail.name.isEmpty ? name : detail.name).prefix(1)))
                    .scaledFont(.title2.weight(.semibold))
                    .foregroundStyle(Color.conduitAccent)
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(Color.conduitAccent.opacity(0.12)))
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: detail.name.isEmpty ? name : detail.name)
                        .scaledFont(.title3.weight(.semibold))
                        .lineLimit(2)
                    if let last = RBPeopleDate.short(detail.lastAt) {
                        Text(verbatim: "最近提到 \(last)")
                            .scaledFont(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(verbatim: "还没有最近记录")
                            .scaledFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 12) {
                        Text(verbatim: "提及 \(detail.mentions) 条")
                        Text(verbatim: "累计 \(RBPeopleDate.durationText(detail.durationSecondsTotal))")
                    }
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityIdentifier("person.header")
    }

    @ViewBuilder
    private func mentionSection(_ detail: RBPersonDetail) -> some View {
        if detail.recordings.isEmpty {
            RBStateView(
                kind: .empty,
                title: "这个人还没有提及时刻",
                message: "重建索引之后再看一次，或者换个人名搜。",
                identifier: "person.empty"
            )
        } else {
            VStack(alignment: .leading, spacing: 8) {
                RBSectionHeader(title: "提及时刻", trailing: "\(detail.recordings.count) 条")
                RBCardBox(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(detail.recordings.enumerated()), id: \.element.id) { index, ref in
                            if index > 0 {
                                Divider().padding(.leading, 16)
                            }
                            mentionRow(ref)
                        }
                    }
                }
                Text(verbatim: "行里的原话是抽这个名字时截取的片段。")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            .accessibilityIdentifier("person.mentions")
        }
    }

    private func mentionRow(_ ref: RBPeopleRecordingRef) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: ref.title.isEmpty ? "录音" : ref.title)
                .scaledFont(.callout.weight(.semibold))
                .multilineTextAlignment(.leading)
                .lineLimit(2)
            if let quote = ref.quote, !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(verbatim: "「\(quote)」")
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
            }
            Text(verbatim: RBPeopleDate.short(ref.recordedAt) ?? "时间未知")
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("person.mentionRow")
        .accessibilityValue(ref.title)
    }

    @MainActor
    private func load() async {
        phase = .loading
        do {
            let response = try await RBPeopleAPI.detail(name: name)
            detail = response
            phase = .loaded
        } catch is CancellationError {
            return
        } catch {
            detail = nil
            phase = .failed(error.localizedDescription)
        }
    }
}

// MARK: - 日期/时长

private enum RBPeopleDate {
    private static let fallbackFormatters: [DateFormatter] = [
        "yyyy-MM-dd'T'HH:mm:ssZ",
        "yyyy-MM-dd HH:mm:ss",
        "yyyy-MM-dd",
    ].map { format in
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = format
        return f
    }

    static func parse(_ raw: String?) -> Date? {
        if let date = RBDate.parse(raw) { return date }
        guard let raw else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        for formatter in fallbackFormatters {
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    static func short(_ raw: String?) -> String? {
        guard let date = parse(raw) else { return nil }
        return RBDate.monthDayFormatter.string(from: date) + " " + RBDate.clockFormatter.string(from: date)
    }

    static func durationText(_ seconds: Double) -> String {
        let total = max(0, seconds.rounded())
        if total >= 3600 {
            let hours = Int(total) / 3600
            let minutes = (Int(total) % 3600) / 60
            return minutes == 0 ? "\(hours) 小时" : "\(hours) 小时 \(minutes) 分钟"
        }
        if total >= 60 {
            return "\(Int((total / 60).rounded())) 分钟"
        }
        return "\(Int(total)) 秒"
    }
}
