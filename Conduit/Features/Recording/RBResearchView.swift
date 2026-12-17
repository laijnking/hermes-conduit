//
//  RBResearchView.swift
//  Conduit
//
//  屏 19「查证」：选一条服务端录音（GET /recordings?view=active，限前 30 条，可搜索）
//  + 问题 → POST /research 得 jobId → 每 1.5 秒轮询 GET /research/{jobId} 直到 done/error，
//  展示 answer 与 sources；进页面/切换录音用 GET /research?recordingId= 载入最近作业，
//  另可查看 GET /research 最近 20 条作业。所有请求经 RBAPIClient（插件代理）。
//

import SwiftUI

// MARK: - 模型

struct RBResearchSource: Decodable, Equatable {
    let recordingId: String
    let segmentIndex: Int?
    let ts: Double?
    let text: String

    private enum CodingKeys: String, CodingKey {
        case recordingId, segmentIndex, ts, text
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        recordingId = (try c.decodeIfPresent(String.self, forKey: .recordingId)) ?? ""
        segmentIndex = try c.decodeIfPresent(Int.self, forKey: .segmentIndex)
        ts = try c.decodeIfPresent(Double.self, forKey: .ts)
        text = (try c.decodeIfPresent(String.self, forKey: .text)) ?? ""
    }
}

struct RBResearchItem: Decodable, Identifiable, Equatable {
    let jobId: String
    let recordingId: String
    let question: String
    let status: String
    let answer: String?
    let sources: [RBResearchSource]
    let createdAt: String?
    let finishedAt: String?
    let error: String?

    var id: String { jobId }

    private enum CodingKeys: String, CodingKey {
        case jobId, recordingId, question, status, answer, sources
        case createdAt, finishedAt, error
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        jobId = (try c.decodeIfPresent(String.self, forKey: .jobId)) ?? ""
        recordingId = (try c.decodeIfPresent(String.self, forKey: .recordingId)) ?? ""
        question = (try c.decodeIfPresent(String.self, forKey: .question)) ?? ""
        status = (try c.decodeIfPresent(String.self, forKey: .status)) ?? ""
        answer = try c.decodeIfPresent(String.self, forKey: .answer)
        sources = (try c.decodeIfPresent([RBResearchSource].self, forKey: .sources)) ?? []
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
        finishedAt = try c.decodeIfPresent(String.self, forKey: .finishedAt)
        error = try c.decodeIfPresent(String.self, forKey: .error)
    }

    var isDone: Bool { status.lowercased() == "done" }

    var isFailed: Bool {
        let s = status.lowercased()
        return s == "error" || s == "failed"
    }

    var isRunning: Bool {
        let s = status.lowercased()
        return s == "running" || s == "queued" || s == "pending"
    }
}

struct RBResearchStartResponse: Decodable {
    let ok: Bool?
    let jobId: String?
    let status: String?

    private enum CodingKeys: String, CodingKey {
        case ok, jobId, status
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        jobId = try c.decodeIfPresent(String.self, forKey: .jobId)
        status = try c.decodeIfPresent(String.self, forKey: .status)
    }
}

struct RBResearchLatestResponse: Decodable {
    let ok: Bool?
    let job: RBResearchItem?

    private enum CodingKeys: String, CodingKey {
        case ok, job
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        job = try c.decodeIfPresent(RBResearchItem.self, forKey: .job)
    }
}

struct RBResearchListResponse: Decodable {
    let ok: Bool?
    let count: Int?
    let items: [RBResearchItem]?

    private enum CodingKeys: String, CodingKey {
        case ok, count, items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        count = try c.decodeIfPresent(Int.self, forKey: .count)
        items = try c.decodeIfPresent([RBResearchItem].self, forKey: .items)
    }
}

private enum RBResearchText {
    static let timeout = "查证超时（约 3 分钟未完成）。作业可能仍在 Mac 上运行，可以点「继续轮询」或稍后刷新。"
}

// MARK: - API

enum RBResearchAPI {
    static let maxRecordings = 30
    static let maxRecentJobs = 20

    /// GET /recordings?view=active，只取前 30 条（按录制时间倒序）。
    static func recentRecordings(limit: Int = maxRecordings) async throws -> [RBLibraryRecording] {
        let all = try await RBRecordingLibraryAPI.list(view: "active")
        let sorted = all.sorted { lhs, rhs in
            let l = RBDate.parse(lhs.recordedAt) ?? Date(timeIntervalSince1970: 0)
            let r = RBDate.parse(rhs.recordedAt) ?? Date(timeIntervalSince1970: 0)
            return l > r
        }
        return Array(sorted.prefix(max(0, min(limit, 50))))
    }

    static func start(recordingId: String, question: String) async throws -> RBResearchStartResponse {
        try await RBAPIClient.send(
            RBResearchStartResponse.self,
            method: "POST",
            path: "research",
            json: ["recordingId": recordingId, "question": question]
        )
    }

    static func job(id: String) async throws -> RBResearchItem {
        try await RBAPIClient.get(RBResearchItem.self, path: "research/\(id)")
    }

    static func latest(recordingId: String) async throws -> RBResearchItem? {
        let response = try await RBAPIClient.get(
            RBResearchLatestResponse.self,
            path: "research",
            queryItems: [URLQueryItem(name: "recordingId", value: recordingId)]
        )
        return response.job
    }

    static func recentJobs() async throws -> [RBResearchItem] {
        let response = try await RBAPIClient.get(RBResearchListResponse.self, path: "research")
        return Array((response.items ?? []).prefix(maxRecentJobs))
    }
}

// MARK: - 屏 19

struct RBResearchView: View {
    init() {}

    private enum Phase: Equatable {
        case idle
        case ready
    }

    @State private var recordings: [RBLibraryRecording] = []
    @State private var recordingsLoading = false
    @State private var recordingLoadError: String?
    @State private var hasLoadedOnce = false
    @State private var selectedRecordingId: String?
    @State private var showingPicker = false
    @State private var pickerQuery = ""

    @State private var question = ""
    @State private var job: RBResearchItem?
    @State private var recentJobs: [RBResearchItem] = []
    @State private var isSubmitting = false
    @State private var isPolling = false
    @State private var errorMessage: String?
    @State private var errorWasSubmit = false
    @State private var elapsedText = "0 秒"
    @State private var submittedAt: Date?

    @State private var pollTask: Task<Void, Never>?
    @State private var submitTask: Task<Void, Never>?

    private static let pollIntervalNanoseconds: UInt64 = 1_500_000_000
    private static let maxPollCount = 120
    private static let maxConsecutiveMisses = 3

    var body: some View {
        RBPageScaffold {
            VStack(alignment: .leading, spacing: 12) {
                RBPageHeader(title: "查证", subtitle: selectedSubtitle) {
                    RBQuietButton(
                        title: "刷新",
                        systemImage: "arrow.clockwise",
                        identifier: "research.refresh"
                    ) {
                        Task { @MainActor in await refreshAll() }
                    }
                }

                if recordingsLoading && recordings.isEmpty {
                    RBStateView(kind: .loading, title: "正在读取录音列表…", identifier: "research.recordings.loading")
                } else if let error = recordingLoadError, recordings.isEmpty {
                    RBStateView(
                        kind: .error,
                        title: "录音列表没载入成功",
                        message: error,
                        actionTitle: "重试",
                        action: { Task { @MainActor in await loadInitial(force: true) } },
                        identifier: "research.recordings.error"
                    )
                } else {
                    if let error = recordingLoadError, !recordings.isEmpty {
                        RBErrorBanner(message: error) {
                            Task { @MainActor in await loadInitial(force: true) }
                        }
                    }
                    composerCard
                    resultArea
                    footerNote
                }
            }
        }
        .navigationTitle(Text(verbatim: "查证"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.19")
        .task { await loadInitial() }
        .onDisappear {
            cancelTasks()
        }
        .sheet(isPresented: $showingPicker) {
            pickerSheet
        }
    }

    // MARK: 基础

    private var trimmedQuestion: String {
        question.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isBusy: Bool { isSubmitting || isPolling }

    private var selectedRecording: RBLibraryRecording? {
        guard let id = selectedRecordingId else { return nil }
        return recordings.first { $0.id == id }
    }

    private var selectedSubtitle: String? {
        guard let rec = selectedRecording else { return nil }
        return rec.displayTitle
    }

    private var selectedContextText: String {
        guard let rec = selectedRecording else {
            if recordingsLoading { return "正在读取录音列表…" }
            if recordings.isEmpty { return "还没有可查证的录音" }
            return "先选一条录音"
        }
        let date = RBUI.dateText(rec.recordedAt)
        return date == "—" ? rec.displayTitle : "\(date) · \(rec.displayTitle)"
    }

    private var canStart: Bool {
        !isBusy && selectedRecordingId != nil && !trimmedQuestion.isEmpty
    }

    private var inputHint: String? {
        if recordingsLoading && recordings.isEmpty { return "正在读取录音列表…" }
        if recordings.isEmpty { return "还没有传到 Mac 的录音：先录一条、等它转写完再来查证。" }
        if selectedRecording?.id == nil { return "先选一条录音。" }
        if trimmedQuestion.isEmpty { return "写下要查的问题，再点「开始研究」。" }
        return nil
    }

    private var primaryButtonTitle: String {
        if isSubmitting { return "正在提交…" }
        if isPolling { return "正在查证…" }
        return "开始研究"
    }

    // MARK: 输入卡

    private var composerCard: some View {
        RBCardBox {
            VStack(alignment: .leading, spacing: 12) {
                recordingPickerRow
                RBInputField(
                    placeholder: "想让 Mac 查什么？例如：房东还在还贷，能不能直接带押过户？",
                    text: $question,
                    axisVertical: true,
                    identifier: "researchQuestionField"
                )
                .disabled(isBusy)

                RBPrimaryButton(
                    title: primaryButtonTitle,
                    systemImage: "magnifyingglass",
                    isDisabled: !canStart,
                    identifier: "researchStartButton"
                ) {
                    start()
                }

                if let hint = inputHint {
                    Text(verbatim: hint)
                        .scaledFont(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("research.hint")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("research.composer")
    }

    private var recordingPickerRow: some View {
        Button {
            pickerQuery = ""
            showingPicker = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "waveform")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(verbatim: selectedContextText)
                    .scaledFont(.footnote)
                    .foregroundStyle(selectedRecording == nil ? Color.secondary : Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(recordings.isEmpty || isBusy)
        .accessibilityIdentifier("research.recordingPicker")
        .accessibilityValue(selectedRecording?.displayTitle ?? "")
    }

    // MARK: 结果区

    @ViewBuilder
    private var resultArea: some View {
        if isBusy {
            progressCard
        }

        if let errorMessage, !isBusy {
            RBErrorBanner(message: errorMessage) {
                retryAfterError()
            }
            .accessibilityIdentifier("research.error")
        }

        if let job {
            if job.isDone {
                resultBlock(job)
            } else if job.isFailed {
                jobFailureBlock(job)
            } else if !isBusy {
                runningNoticeBlock(job)
            }
        } else if !isBusy, errorMessage == nil {
            emptyCard
        }

        if !recentJobs.isEmpty {
            recentSection
        }
    }

    private var progressCard: some View {
        RBCardBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(verbatim: isSubmitting ? "正在交给 Mac…" : "Mac 正在查证…")
                        .scaledFont(.callout.weight(.semibold))
                    Spacer(minLength: 4)
                    RBBadgeView(text: "已等 \(elapsedText)", tint: Color.orange)
                }
                Text(verbatim: progressQuestion)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: "每 1.5 秒刷新一次；离开这一页会停止轮询，作业仍在 Mac 上跑完。")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("research.progress")
    }

    private var progressQuestion: String {
        if let q = job?.question, !q.isEmpty { return "「\(q)」" }
        return trimmedQuestion.isEmpty ? "「刚提交的问题」" : "「\(trimmedQuestion)」"
    }

    @ViewBuilder
    private func resultBlock(_ job: RBResearchItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RBSectionHeader(title: "核心结论", trailing: jobTimeText(job))
            RBCardBox {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        RBBadgeView(text: "查证完成", tint: Color.green)
                        Spacer(minLength: 4)
                    }
                    let answer = (job.answer ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if answer.isEmpty {
                        Text(verbatim: "Mac 这次只回了空答案，换个问法再试一次。")
                            .scaledFont(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(verbatim: answer)
                            .scaledFont(.footnote)
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("research.result")

            RBSectionHeader(title: "出处", trailing: job.sources.isEmpty ? nil : "\(job.sources.count) 条")
            if job.sources.isEmpty {
                RBCardBox(padding: 12) {
                    Text(verbatim: "这次没在转写里找到对得上的原话片段，结论只来自整条录音的内容。")
                        .scaledFont(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                sourcesCard(job.sources)
            }
            if let note = digestNoteForAnswer(job) {
                Text(verbatim: note)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func sourcesCard(_ sources: [RBResearchSource]) -> some View {
        RBCardBox(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(sources.enumerated()), id: \.offset) { index, source in
                    if index > 0 { Divider().padding(.leading, 16) }
                    sourceRow(source)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("research.sources")
    }

    private func sourceRow(_ source: RBResearchSource) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(verbatim: abbrev(for: source))
                .scaledFont(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: source.text.isEmpty ? "（这段没有文字）" : source.text)
                    .scaledFont(.footnote)
                    .lineSpacing(2)
                    .lineLimit(5)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: provenanceText(source))
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func digestNoteForAnswer(_ job: RBResearchItem) -> String? {
        guard !job.question.isEmpty else { return nil }
        return "问题：\(job.question)"
    }

    @ViewBuilder
    private func jobFailureBlock(_ job: RBResearchItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RBSectionHeader(title: "没查成")
            RBCardBox {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: jobFailureText(job))
                        .scaledFont(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                    if canStart {
                        RBQuietButton(
                            title: "重试",
                            systemImage: "arrow.clockwise",
                            identifier: "research.retryButton"
                        ) {
                            start()
                        }
                    }
                }
            }
            .accessibilityIdentifier("research.failure")
        }
    }

    @ViewBuilder
    private func runningNoticeBlock(_ job: RBResearchItem) -> some View {
        RBCardBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .foregroundStyle(.orange)
                    Text(verbatim: "作业仍在 Mac 上运行")
                        .scaledFont(.footnote.weight(.semibold))
                }
                Text(verbatim: progressQuestion)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                RBQuietButton(
                    title: "继续轮询",
                    systemImage: "arrow.clockwise",
                    identifier: "research.resumePolling"
                ) {
                    if submittedAt == nil {
                        submittedAt = RBDate.parse(job.createdAt) ?? Date()
                    }
                    errorMessage = nil
                    errorWasSubmit = false
                    startPolling(jobId: job.jobId)
                }
            }
        }
        .accessibilityIdentifier("research.running")
    }

    private var emptyCard: some View {
        RBCardBox {
            VStack(spacing: 8) {
                Image(systemName: "text.magnifyingglass")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(.secondary)
                Text(verbatim: "还没有查证过")
                    .scaledFont(.callout.weight(.semibold))
                Text(verbatim: "把「回去查查」这类问题写进上面：Mac 读完这条录音的转写会给出结论，并把用到的原话片段列在下面。")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("research.empty")
    }

    private var footerNote: some View {
        Text(verbatim: "查证只读这条录音的转写：结论由 Mac 侧模型生成，出处是这段录音转写里的原话片段，不做外网检索。")
            .scaledFont(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .accessibilityIdentifier("research.footer")
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            RBSectionHeader(title: "最近查证", trailing: "\(recentJobs.count) 条")
            RBCardBox(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(recentJobs.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().padding(.leading, 16) }
                        Button {
                            openRecent(item)
                        } label: {
                            recentRow(item)
                        }
                        .buttonStyle(PressableButtonStyle())
                        .accessibilityIdentifier("research.recent.item")
                        .accessibilityValue(item.question)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("research.recent")
        }
    }

    private func recentRow(_ item: RBResearchItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: item.question.isEmpty ? "（未记录问题）" : item.question)
                    .scaledFont(.footnote.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                RBBadgeView(text: statusText(item), tint: statusTint(item))
            }
            HStack(spacing: 6) {
                Text(verbatim: recordingTitle(for: item.recordingId))
                    .lineLimit(1)
                if let time = jobTimeText(item) {
                    Text(verbatim: "· \(time)")
                }
            }
            .scaledFont(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    // MARK: 选择录音 sheet

    private var pickerFiltered: [RBLibraryRecording] {
        let keyword = pickerQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !keyword.isEmpty else { return recordings }
        return recordings.filter {
            $0.displayTitle.lowercased().contains(keyword)
                || ($0.category ?? "").lowercased().contains(keyword)
                || ($0.summary ?? "").lowercased().contains(keyword)
        }
    }

    private var pickerSheet: some View {
        NavigationStack {
            ZStack {
                RBScreenBackdrop()
                VStack(alignment: .leading, spacing: 12) {
                    RBInputField(
                        placeholder: "搜录音标题、分类、摘要",
                        text: $pickerQuery,
                        identifier: "research.recordingSearch"
                    )
                    if recordings.isEmpty {
                        RBStateView(
                            kind: .empty,
                            title: "还没有可查证的录音",
                            message: "先录一条并上传到 Mac，等转写完成后再来查证。",
                            identifier: "research.recordings.empty"
                        )
                    } else if pickerFiltered.isEmpty {
                        RBStateView(
                            kind: .empty,
                            title: "没有匹配「\(pickerQuery.trimmingCharacters(in: .whitespacesAndNewlines))」的录音",
                            message: "换个关键词试试。",
                            identifier: "research.recordings.noMatch"
                        )
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 8) {
                                ForEach(pickerFiltered) { rec in
                                    Button {
                                        chooseRecording(rec.id)
                                    } label: {
                                        pickerRow(rec)
                                    }
                                    .buttonStyle(PressableButtonStyle())
                                    .accessibilityIdentifier("research.recordingOption")
                                    .accessibilityValue(rec.displayTitle)
                                }
                            }
                            .padding(.bottom, 24)
                        }
                    }
                }
                .padding(.horizontal, RBUI.pagePadding)
                .padding(.top, 12)
            }
            .navigationTitle(Text(verbatim: "选择要查证的录音"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        showingPicker = false
                    } label: {
                        Text(verbatim: "取消")
                    }
                }
            }
        }
    }

    private func pickerRow(_ rec: RBLibraryRecording) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: rec.displayTitle)
                    .scaledFont(.footnote.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    let date = RBUI.dateText(rec.recordedAt)
                    if date != "—" {
                        Text(verbatim: date)
                    }
                    Text(verbatim: rec.durationText)
                    if let category = rec.category, !category.isEmpty {
                        Text(verbatim: category)
                    }
                }
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            if rec.id == selectedRecordingId {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.conduitAccent)
                    .padding(.top, 2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
    }

    // MARK: 数据加载

    @MainActor
    private func loadInitial(force: Bool = false) async {
        if !force && hasLoadedOnce { return }
        recordingsLoading = true
        recordingLoadError = nil
        do {
            recordings = try await RBResearchAPI.recentRecordings()
            recordingsLoading = false
            hasLoadedOnce = true
            if selectedRecordingId == nil
                || !recordings.contains(where: { $0.id == selectedRecordingId }) {
                selectedRecordingId = recordings.first?.id
            }
            await loadRecentJobs()
            if let id = selectedRecordingId {
                await loadLatest(for: id)
            }
        } catch is CancellationError {
            recordingsLoading = false
            return
        } catch {
            recordingsLoading = false
            recordingLoadError = error.localizedDescription
        }
    }

    @MainActor
    private func refreshAll() async {
        recordingsLoading = true
        recordingLoadError = nil
        do {
            recordings = try await RBResearchAPI.recentRecordings()
            recordingsLoading = false
            hasLoadedOnce = true
            if selectedRecordingId == nil
                || !recordings.contains(where: { $0.id == selectedRecordingId }) {
                selectedRecordingId = recordings.first?.id
            }
            await loadRecentJobs()
            if let id = selectedRecordingId {
                await loadLatest(for: id, preserveJob: true)
            }
        } catch is CancellationError {
            recordingsLoading = false
            return
        } catch {
            recordingsLoading = false
            recordingLoadError = error.localizedDescription
        }
    }

    @MainActor
    private func loadRecentJobs() async {
        do {
            recentJobs = try await RBResearchAPI.recentJobs()
        } catch is CancellationError {
            return
        } catch {
            // 最近作业是可选列表；失败不遮住主结果区。
            return
        }
    }

    @MainActor
    private func loadLatest(for recordingId: String, preserveJob: Bool = false) async {
        do {
            let latest = try await RBResearchAPI.latest(recordingId: recordingId)
            guard selectedRecordingId == recordingId else { return }
            errorMessage = nil
            errorWasSubmit = false
            guard let latest else {
                if !preserveJob || job?.recordingId != recordingId {
                    job = nil
                }
                return
            }
            if !preserveJob || job == nil || job?.recordingId != recordingId {
                job = latest
            }
            if trimmedQuestion.isEmpty, !latest.question.isEmpty {
                question = latest.question
            }
            if latest.isRunning {
                submittedAt = RBDate.parse(latest.createdAt) ?? Date()
                updateElapsed()
                startPolling(jobId: latest.jobId)
            } else {
                submittedAt = nil
                elapsedText = "0 秒"
            }
        } catch is CancellationError {
            return
        } catch {
            guard selectedRecordingId == recordingId else { return }
            errorMessage = error.localizedDescription
            errorWasSubmit = false
        }
    }

    // MARK: 动作

    private func chooseRecording(_ id: String) {
        showingPicker = false
        guard selectedRecordingId != id else { return }
        cancelTasks()
        selectedRecordingId = id
        job = nil
        errorMessage = nil
        errorWasSubmit = false
        submittedAt = nil
        elapsedText = "0 秒"
        Task { @MainActor in
            await loadLatest(for: id)
        }
    }

    private func openRecent(_ recent: RBResearchItem) {
        cancelTasks()
        errorMessage = nil
        errorWasSubmit = false
        job = recent
        if recordings.contains(where: { $0.id == recent.recordingId }) {
            selectedRecordingId = recent.recordingId
        }
        if trimmedQuestion.isEmpty, !recent.question.isEmpty {
            question = recent.question
        }
        if recent.isRunning {
            submittedAt = RBDate.parse(recent.createdAt) ?? Date()
            updateElapsed()
            startPolling(jobId: recent.jobId)
        } else {
            submittedAt = nil
            elapsedText = "0 秒"
        }
    }

    private func start() {
        guard canStart, let recId = selectedRecordingId else { return }
        let asked = trimmedQuestion
        cancelTasks()
        errorMessage = nil
        errorWasSubmit = false
        job = nil
        isSubmitting = true
        submittedAt = Date()
        elapsedText = "0 秒"
        submitTask = Task { @MainActor in
            do {
                let started = try await RBResearchAPI.start(recordingId: recId, question: asked)
                guard !Task.isCancelled else { return }
                guard let jobId = started.jobId, !jobId.isEmpty else {
                    throw RBAPIError.invalidResponse
                }
                isSubmitting = false
                startPolling(jobId: jobId)
            } catch is CancellationError {
                isSubmitting = false
            } catch {
                isSubmitting = false
                submittedAt = nil
                elapsedText = "0 秒"
                errorWasSubmit = true
                errorMessage = error.localizedDescription
            }
        }
    }

    private func startPolling(jobId: String) {
        pollTask?.cancel()
        isPolling = true
        if submittedAt == nil { submittedAt = Date() }
        updateElapsed()
        pollTask = Task { @MainActor in
            var misses = 0
            var finished = false
            for _ in 0..<Self.maxPollCount {
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: Self.pollIntervalNanoseconds)
                if Task.isCancelled { return }
                updateElapsed()
                do {
                    let fresh = try await RBResearchAPI.job(id: jobId)
                    if Task.isCancelled { return }
                    misses = 0
                    job = fresh
                    if fresh.isDone || fresh.isFailed {
                        finished = true
                        break
                    }
                } catch is CancellationError {
                    return
                } catch {
                    if Task.isCancelled { return }
                    misses += 1
                    if misses >= Self.maxConsecutiveMisses {
                        isPolling = false
                        errorWasSubmit = false
                        errorMessage = error.localizedDescription
                        return
                    }
                }
            }
            guard !Task.isCancelled else { return }
            isPolling = false
            if finished {
                submittedAt = nil
                elapsedText = "0 秒"
                errorMessage = nil
                errorWasSubmit = false
                await loadRecentJobs()
            } else {
                errorWasSubmit = false
                errorMessage = RBResearchText.timeout
            }
        }
    }

    private func cancelTasks() {
        pollTask?.cancel()
        pollTask = nil
        submitTask?.cancel()
        submitTask = nil
        isPolling = false
        isSubmitting = false
    }

    private func retryAfterError() {
        if errorWasSubmit {
            if canStart || (selectedRecordingId != nil && !trimmedQuestion.isEmpty) {
                start()
                return
            }
        }
        if let id = selectedRecordingId {
            Task { @MainActor in await loadLatest(for: id) }
        } else {
            Task { @MainActor in await loadInitial(force: true) }
        }
    }

    private func updateElapsed() {
        let start = submittedAt ?? Date()
        let seconds = max(0, Int(Date().timeIntervalSince(start)))
        elapsedText = seconds < 60 ? "\(seconds) 秒" : "\(seconds / 60) 分 \(seconds % 60) 秒"
    }

    // MARK: 文案

    private func recordingTitle(for recordingId: String) -> String {
        let id = recordingId.trimmingCharacters(in: .whitespacesAndNewlines)
        if let rec = recordings.first(where: { $0.id == id }) {
            return rec.displayTitle
        }
        return id.isEmpty ? "这条录音" : "录音 \(id)"
    }

    private func abbrev(for source: RBResearchSource) -> String {
        guard let first = recordingTitle(for: source.recordingId).first else { return "音" }
        return String(first)
    }

    private func provenanceText(_ source: RBResearchSource) -> String {
        var parts = [recordingTitle(for: source.recordingId)]
        if let ts = tsText(source.ts) { parts.append(ts) }
        if let index = source.segmentIndex { parts.append("第 \(index + 1) 段") }
        if !source.recordingId.isEmpty { parts.append(source.recordingId) }
        return parts.joined(separator: " · ")
    }

    private func tsText(_ ts: Double?) -> String? {
        guard let ts, ts.isFinite, ts >= 0 else { return nil }
        let total = Int(ts.rounded())
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func jobTimeText(_ job: RBResearchItem) -> String? {
        guard let date = RBDate.parse(job.finishedAt ?? job.createdAt) else { return nil }
        return RBDate.monthDayFormatter.string(from: date) + " " + RBDate.clockFormatter.string(from: date)
    }

    private func statusText(_ item: RBResearchItem) -> String {
        if item.isDone { return "已完成" }
        if item.isFailed { return "失败" }
        if item.isRunning { return "进行中" }
        return item.status
    }

    private func statusTint(_ item: RBResearchItem) -> Color {
        if item.isDone { return Color.green }
        if item.isFailed { return Color.orange }
        return Color.secondary
    }

    private func jobFailureText(_ job: RBResearchItem) -> String {
        let raw = (job.error ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch raw {
        case "recording_not_found":
            return "Mac 上找不到这条录音的转写稿：等它转写完成再来查证。"
        case "privacy_blocked":
            return "这条录音的隐私级别不允许上云，查证被权限闸口挡下了。"
        case "empty_answer":
            return "这次没查到能用的答案，换个问法再试一次。"
        case "":
            return "这次没查成，换个问法或稍后重试。"
        default:
            return raw
        }
    }
}
