//
//  RBRecordingFollowUp.swift
//  Conduit
//
//  屏 27「继续追问」组件：贴底追问条 + 最近回答/actions + 历史 sheet。
//  真实调用 POST /brain/ask（经 Hermes 代理）并轮询 GET /brain/ask/{jobId}；
//  create_task action 用 POST /tasks 创建并提示。不直连 receiver。
//

import SwiftUI

// MARK: - 固定文案

enum RBRecordingFollowUpStrings {
    static let barTitle = "继续追问"
    static let barHint = "问过的问题会记在这里"
    static let askPrompt = "接着问这条录音…"
    static let askAccessibility = "问这条录音"
    static let send = "发送"
    static let close = "关闭"
    static let history = "追问历史"
    static let historyTitle = "追问历史"
    static let historyEmpty = "还没有问过这条录音。"
    static let thinking = "正在思考…"
    static let loadingHistory = "正在读取历史…"
    static let actionsTitle = "接下来"
    static let answerEmpty = "没有返回内容。"
    static let answerFailedShort = "没有拿到回答，稍后重试。"
    static let taskCreatedPrefix = "已创建任务："
    static let taskCreateFailedPrefix = "创建任务失败："
    static let askFailedPrefix = "提问失败："
    static let openSettingsHint = "去「设置 › 录音豆」检查连接与大脑配置。"
    static let openRecordingHintPrefix = "打开录音："
    static let noneActionHint = "没有可执行的下一步。"
    static let timeoutError = "等待回答超时，请稍后重试。"
    static let emptyQuestionError = "先输入要问的问题。"
    static let missingJobError = "服务端没有返回任务 id，请稍后再试。"
    static let serverErrorFallback = "服务端处理失败，请稍后重试。"
    static let defaultSuggestions: [String] = [
        "把这条拆成待办",
        "这条里我答应了什么",
        "最值得先做的一件事是什么"
    ]

    static func errorText(for error: RBFollowUpError) -> String {
        switch error {
        case .missingJobId:
            return missingJobError
        case .timeout:
            return timeoutError
        case .emptyQuestion:
            return emptyQuestionError
        case let .server(message):
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? serverErrorFallback : trimmed
        }
    }
}

// MARK: - 数据模型

/// 追问上下文：当前正在看的录音/片段（可选）。
struct RBFollowUpContext: Equatable {
    var recordingId: String
    var segmentIndex: Int?
    var segmentText: String?

    init(recordingId: String, segmentIndex: Int? = nil, segmentText: String? = nil) {
        self.recordingId = recordingId
        self.segmentIndex = segmentIndex
        self.segmentText = segmentText
    }
}

struct RBFollowUpJobContext: Decodable, Equatable {
    let recordingId: String?
    let segmentIndex: Int?
    let segmentText: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        recordingId = try c.decodeIfPresent(String.self, forKey: .recordingId)
        segmentIndex = try c.decodeIfPresent(Int.self, forKey: .segmentIndex)
        segmentText = try c.decodeIfPresent(String.self, forKey: .segmentText)
    }

    private enum CodingKeys: String, CodingKey {
        case recordingId, segmentIndex, segmentText
    }
}

/// 宽松字符串：payload 里夹数字/布尔时也不至于整条解码失败。
struct RBFollowUpLooseString: Decodable {
    let value: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) {
            value = text
        } else if let number = try? container.decode(Int.self) {
            value = String(number)
        } else if let flag = try? container.decode(Bool.self) {
            value = flag ? "true" : "false"
        } else if let double = try? container.decode(Double.self) {
            value = String(double)
        } else {
            value = nil
        }
    }
}

/// `actions[].kind` ∈ none/open_recording/create_task/open_settings。
struct RBFollowUpAction: Decodable, Identifiable, Equatable {
    let label: String
    let kind: String
    let payload: [String: String]?

    var id: String {
        let rec = payload?["recordingId"] ?? ""
        return "\(kind)|\(label)|\(rec)"
    }

    init(label: String, kind: String, payload: [String: String]? = nil) {
        self.label = label
        self.kind = kind
        self.payload = payload
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "none"
        if let raw = try? c.decodeIfPresent([String: RBFollowUpLooseString].self, forKey: .payload) {
            payload = raw.compactMapValues { $0.value }
        } else {
            payload = nil
        }
    }

    private enum CodingKeys: String, CodingKey {
        case label, kind, payload
    }
}

struct RBFollowUpRef: Decodable, Equatable {
    let recId: String?
    let title: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        recId = try c.decodeIfPresent(String.self, forKey: .recId)
        title = try c.decodeIfPresent(String.self, forKey: .title)
    }

    private enum CodingKeys: String, CodingKey {
        case recId, title
    }
}

struct RBFollowUpStartResponse: Decodable {
    let ok: Bool?
    let jobId: String?
    let status: String?
    let createdAt: String?
    let actions: [RBFollowUpAction]?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        jobId = try c.decodeIfPresent(String.self, forKey: .jobId)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
        actions = try c.decodeIfPresent([RBFollowUpAction].self, forKey: .actions)
    }

    private enum CodingKeys: String, CodingKey {
        case ok, jobId, status, createdAt, actions
    }
}

/// GET /brain/ask/{jobId} 的响应：服务端目前是 `{ok, ...row}` 扁平结构；
/// 也兼容旧文档里的 `{ok, job:{...}}` 嵌套结构。
struct RBFollowUpJob: Decodable, Equatable {
    let ok: Bool?
    let jobId: String?
    let question: String?
    let status: String?
    let answer: String?
    let error: String?
    let createdAt: String?
    let finishedAt: String?
    let actions: [RBFollowUpAction]?
    let context: RBFollowUpJobContext?
    let refs: [RBFollowUpRef]?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = (try? c.decodeIfPresent(RBFollowUpJob.self, forKey: .job)) ?? nil {
            self = nested
            return
        }
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        jobId = try c.decodeIfPresent(String.self, forKey: .jobId)
        question = try c.decodeIfPresent(String.self, forKey: .question)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        answer = try c.decodeIfPresent(String.self, forKey: .answer)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
        finishedAt = try c.decodeIfPresent(String.self, forKey: .finishedAt)
        actions = try c.decodeIfPresent([RBFollowUpAction].self, forKey: .actions)
        context = try c.decodeIfPresent(RBFollowUpJobContext.self, forKey: .context)
        refs = try c.decodeIfPresent([RBFollowUpRef].self, forKey: .refs)
    }

    private enum CodingKeys: String, CodingKey {
        case ok, job, jobId, question, status, answer, error
        case createdAt, finishedAt, actions, context, refs
    }
}

struct RBFollowUpHistoryResponse: Decodable {
    let ok: Bool?
    let items: [RBFollowUpJob]?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        items = try c.decodeIfPresent([RBFollowUpJob].self, forKey: .items)
    }

    private enum CodingKeys: String, CodingKey {
        case ok, items
    }
}

struct RBFollowUpTaskInfo: Decodable, Equatable {
    let id: String?
    let title: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title
    }
}

struct RBFollowUpTaskCreateResponse: Decodable {
    let ok: Bool?
    let task: RBFollowUpTaskInfo?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        task = try c.decodeIfPresent(RBFollowUpTaskInfo.self, forKey: .task)
    }

    private enum CodingKeys: String, CodingKey {
        case ok, task
    }
}

enum RBFollowUpError: LocalizedError, Equatable {
    case missingJobId
    case timeout
    case emptyQuestion
    case server(String)

    var errorDescription: String? {
        RBRecordingFollowUpStrings.errorText(for: self)
    }
}

struct RBFollowUpEntry: Identifiable, Equatable {
    let id: String
    let question: String
    var answer: String
    var actions: [RBFollowUpAction]
    var error: String?
    var isPending: Bool
    let createdAt: Date
}

// MARK: - API（全部经 RBAPIClient 代理）

enum RBRecordingFollowUpAPI {
    /// POST /brain/ask（插件自动注入写令牌）。
    static func ask(question: String, context: RBFollowUpContext?) async throws -> RBFollowUpStartResponse {
        var body: [String: Any] = ["question": question]
        if let context {
            var payload: [String: Any] = ["recordingId": context.recordingId]
            if let index = context.segmentIndex { payload["segmentIndex"] = index }
            if let text = context.segmentText, !text.isEmpty { payload["segmentText"] = text }
            body["context"] = payload
        }
        return try await RBAPIClient.send(
            RBFollowUpStartResponse.self,
            method: "POST",
            path: "brain/ask",
            json: body
        )
    }

    /// GET /brain/ask/{jobId}。
    static func job(id: String) async throws -> RBFollowUpJob {
        try await RBAPIClient.get(RBFollowUpJob.self, path: "brain/ask/\(id)")
    }

    /// 轮询直到 done/failed 或超时。
    static func waitForJob(id: String, maxAttempts: Int = 60) async throws -> RBFollowUpJob {
        for attempt in 0..<maxAttempts {
            if Task.isCancelled { throw CancellationError() }
            let job = try await self.job(id: id)
            let state = (job.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if state == "done" || state == "completed" || state == "success" {
                return job
            }
            if state == "failed" || state == "error" {
                throw RBFollowUpError.server(job.error ?? "")
            }
            let answer = (job.answer ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if state.isEmpty, !answer.isEmpty {
                return job
            }
            if attempt < maxAttempts - 1 {
                let delay = attempt == 0 ? 600 : 1000
                try await Task.sleep(for: .milliseconds(delay))
            }
        }
        throw RBFollowUpError.timeout
    }

    /// GET /brain/ask?limit=（历史 job）。
    static func history(limit: Int = 20) async throws -> [RBFollowUpJob] {
        let data = try await RBAPIClient.data(
            path: "brain/ask",
            queryItems: [URLQueryItem(name: "limit", value: String(limit))]
        )
        let response = try RBAPIClient.decode(RBFollowUpHistoryResponse.self, from: data)
        return response.items ?? []
    }

    /// POST /tasks：把追问的结论落成任务。
    static func createTask(title: String, recordingId: String?) async throws -> RBFollowUpTaskInfo? {
        var body: [String: Any] = [
            "title": title,
            "assigneeType": "hermes",
            "assignee": "Hermes"
        ]
        if let recordingId, !recordingId.isEmpty {
            body["ideaId"] = recordingId
        }
        let response = try await RBAPIClient.send(
            RBFollowUpTaskCreateResponse.self,
            method: "POST",
            path: "tasks",
            json: body
        )
        return response.task
    }
}

// MARK: - 屏 27 组件

/// 贴底追问条组件（可在详情底部或 13 内复用）。
/// 组件自己持有当前会话的问答历史；打开历史 sheet 时再从服务端拉最近 job 合并。
struct RBRecordingFollowUp: View {
    let recordingId: String?
    var suggestions: [String] = RBRecordingFollowUpStrings.defaultSuggestions
    var context: RBFollowUpContext? = nil
    var onOpenRecording: ((String) -> Void)? = nil
    var onOpenSettings: (() -> Void)? = nil
    var onTaskCreated: ((String) -> Void)? = nil

    @State private var entries: [RBFollowUpEntry] = []
    @State private var persistedEntries: [RBFollowUpEntry] = []
    @State private var isComposing = false
    @State private var draftQuestion = ""
    @State private var isAsking = false
    @State private var showHistory = false
    @State private var historyLoading = false
    @State private var historyLoaded = false
    @State private var notice: String? = nil
    @State private var askTask: Task<Void, Never>? = nil
    @State private var noticeTask: Task<Void, Never>? = nil
    @FocusState private var questionFocused: Bool

    init(
        recordingId: String? = nil,
        suggestions: [String] = RBRecordingFollowUpStrings.defaultSuggestions,
        context: RBFollowUpContext? = nil,
        onOpenRecording: ((String) -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil,
        onTaskCreated: ((String) -> Void)? = nil
    ) {
        self.recordingId = recordingId
        self.suggestions = suggestions
        self.context = context
        self.onOpenRecording = onOpenRecording
        self.onOpenSettings = onOpenSettings
        self.onTaskCreated = onTaskCreated
    }

    private var visibleSuggestions: [String] {
        let source = suggestions.isEmpty ? RBRecordingFollowUpStrings.defaultSuggestions : suggestions
        return Array(source.prefix(3))
    }

    private var resolvedContext: RBFollowUpContext? {
        if let context { return context }
        if let recordingId, !recordingId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return RBFollowUpContext(recordingId: recordingId)
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let latest = entries.first {
                answerPanel(latest)
            }
            if let notice, !notice.isEmpty {
                Text(verbatim: notice)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .conduitGlassControl(cornerRadius: 12, interactive: false)
                    .accessibilityIdentifier("followUpNotice")
            }
            if isComposing {
                composerRow
            }
            bar
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.27")
        .sheet(isPresented: $showHistory) {
            historySheet
        }
        .onDisappear {
            askTask?.cancel()
            noticeTask?.cancel()
        }
    }

    // MARK: 追问条

    private var bar: some View {
        HStack(spacing: 8) {
            Text(verbatim: RBRecordingFollowUpStrings.barTitle)
                .scaledFont(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .fixedSize()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if visibleSuggestions.isEmpty {
                        Text(verbatim: RBRecordingFollowUpStrings.barHint)
                            .scaledFont(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    } else {
                        ForEach(Array(visibleSuggestions.enumerated()), id: \.offset) { index, suggestion in
                            Button {
                                ask(suggestion)
                            } label: {
                                Text(verbatim: suggestion)
                                    .scaledFont(.caption)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                                    .frame(height: 30)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                            }
                            .buttonStyle(PressableButtonStyle())
                            .disabled(isAsking)
                            .accessibilityIdentifier("followUpChip-\(index)")
                            .accessibilityLabel(Text(verbatim: suggestion))
                        }
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                showHistory = true
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel(Text(verbatim: RBRecordingFollowUpStrings.history))
            .accessibilityIdentifier("followUpHistoryButton")

            Button {
                openComposer()
            } label: {
                Image(systemName: "text.bubble")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.conduitAccent))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel(Text(verbatim: RBRecordingFollowUpStrings.askAccessibility))
            .accessibilityIdentifier("followUpAskButton")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 18, interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("followUpBar")
    }

    private var composerRow: some View {
        HStack(spacing: 8) {
            TextField(RBRecordingFollowUpStrings.askPrompt, text: $draftQuestion)
                .focused($questionFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.send)
                .onSubmit { submitDraft() }
                .scaledFont(.footnote)
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityIdentifier("followUpQuestionField")

            Button {
                submitDraft()
            } label: {
                Text(verbatim: RBRecordingFollowUpStrings.send)
                    .scaledFont(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isAsking || draftQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  ? Color.secondary.opacity(0.5)
                                  : Color.conduitAccent)
                    )
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(isAsking || draftQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("followUpSendButton")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("followUpComposer")
    }

    // MARK: 回答与 actions

    private func answerPanel(_ entry: RBFollowUpEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "text.bubble.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.conduitAccent)
                    .accessibilityHidden(true)
                Text(verbatim: entry.question)
                    .scaledFont(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                Spacer(minLength: 8)
                Button {
                    dismissAnswer(entry.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel(Text(verbatim: RBRecordingFollowUpStrings.close))
                .accessibilityIdentifier("followUpAnswerClose")
            }

            if entry.isPending {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(verbatim: RBRecordingFollowUpStrings.thinking)
                        .scaledFont(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if entry.answer.isEmpty, let error = entry.error, !error.isEmpty {
                Text(verbatim: error)
                    .scaledFont(.footnote)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(verbatim: entry.answer.isEmpty ? RBRecordingFollowUpStrings.answerEmpty : entry.answer)
                    .scaledFont(.footnote)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let error = entry.error, !error.isEmpty {
                    Text(verbatim: error)
                        .scaledFont(.caption)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if !entry.isPending, !entry.actions.isEmpty {
                actionList(entry)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("followUpAnswer")
    }

    private func actionList(_ entry: RBFollowUpEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: RBRecordingFollowUpStrings.actionsTitle)
                .scaledFont(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(entry.actions) { action in
                Button {
                    perform(action, entry: entry)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: Self.symbol(for: action.kind))
                            .font(.system(size: 11, weight: .semibold))
                        Text(verbatim: action.label.isEmpty ? action.kind : action.label)
                            .scaledFont(.caption.weight(.semibold))
                        Spacer(minLength: 4)
                    }
                    .foregroundStyle(Color.conduitAccent)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 32)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .conduitGlassControl(cornerRadius: 14, interactive: false)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("followUpAction-\(action.kind)")
            }
        }
    }

    private static func symbol(for kind: String) -> String {
        switch kind.lowercased() {
        case "open_recording": return "waveform"
        case "create_task": return "checklist"
        case "open_settings": return "gearshape"
        default: return "arrow.right.circle"
        }
    }

    // MARK: 历史 sheet

    private var mergedHistory: [RBFollowUpEntry] {
        var seen = Set<String>()
        var merged: [RBFollowUpEntry] = []
        for item in entries + persistedEntries {
            guard seen.insert(item.id).inserted else { continue }
            merged.append(item)
        }
        return merged.sorted { $0.createdAt > $1.createdAt }
    }

    private var historySheet: some View {
        NavigationStack {
            ZStack {
                RBScreenBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if historyLoading {
                            RBStateView(
                                kind: .loading,
                                title: RBRecordingFollowUpStrings.loadingHistory,
                                identifier: "followUpHistoryLoading"
                            )
                        }
                        let items = mergedHistory
                        if items.isEmpty && !historyLoading {
                            RBStateView(
                                kind: .empty,
                                title: RBRecordingFollowUpStrings.historyEmpty,
                                identifier: "followUpHistoryEmpty"
                            )
                        }
                        ForEach(items) { item in
                            historyRow(item)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 40)
                }
            }
            .navigationTitle(Text(verbatim: RBRecordingFollowUpStrings.historyTitle))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showHistory = false
                    } label: {
                        Text(verbatim: RBRecordingFollowUpStrings.close)
                    }
                    .accessibilityIdentifier("followUpHistoryClose")
                }
            }
        }
        .accessibilityIdentifier("followUpHistorySheet")
        .task { await loadHistoryIfNeeded() }
    }

    private func historyRow(_ item: RBFollowUpEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: item.question)
                    .scaledFont(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(verbatim: RBUI.dateText(item.createdAt))
                    .scaledFont(.caption2)
                    .foregroundStyle(.tertiary)
            }
            if item.isPending {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text(verbatim: RBRecordingFollowUpStrings.thinking)
                        .scaledFont(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if item.answer.isEmpty, let error = item.error, !error.isEmpty {
                Text(verbatim: error)
                    .scaledFont(.footnote)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(verbatim: item.answer.isEmpty ? RBRecordingFollowUpStrings.answerEmpty : item.answer)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !item.isPending, !item.actions.isEmpty {
                actionList(item)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
        .accessibilityIdentifier("followUpHistoryRow")
    }

    // MARK: 动作

    private func openComposer() {
        if isComposing, !draftQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            submitDraft()
            return
        }
        isComposing = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            questionFocused = true
        }
    }

    @MainActor
    private func submitDraft() {
        let question = draftQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else {
            setNotice(RBRecordingFollowUpStrings.emptyQuestionError)
            return
        }
        draftQuestion = ""
        isComposing = false
        questionFocused = false
        ask(question)
    }

    @MainActor
    private func ask(_ raw: String) {
        let question = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else {
            setNotice(RBRecordingFollowUpStrings.emptyQuestionError)
            return
        }
        guard !isAsking else { return }
        isAsking = true
        let entryId = UUID().uuidString
        let entry = RBFollowUpEntry(
            id: entryId,
            question: question,
            answer: "",
            actions: [],
            error: nil,
            isPending: true,
            createdAt: Date()
        )
        entries.insert(entry, at: 0)
        let askContext = resolvedContext
        askTask?.cancel()
        askTask = Task { @MainActor in
            do {
                let start = try await RBRecordingFollowUpAPI.ask(question: question, context: askContext)
                guard let jobId = start.jobId, !jobId.isEmpty else {
                    throw RBFollowUpError.missingJobId
                }
                if let actions = start.actions, !actions.isEmpty {
                    updateEntry(id: entryId) { item in
                        item.actions = actions
                    }
                }
                let job = try await RBRecordingFollowUpAPI.waitForJob(id: jobId)
                let answer = (job.answer ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                updateEntry(id: entryId) { item in
                    item.answer = answer
                    if let actions = job.actions { item.actions = actions }
                    item.error = job.error
                    item.isPending = false
                }
                if let error = job.error, !error.isEmpty {
                    setNotice(RBRecordingFollowUpStrings.askFailedPrefix + error)
                }
            } catch is CancellationError {
                updateEntry(id: entryId) { item in
                    item.isPending = false
                }
            } catch {
                let message = error.localizedDescription
                updateEntry(id: entryId) { item in
                    item.isPending = false
                    item.error = message
                    if item.answer.isEmpty {
                        item.answer = RBRecordingFollowUpStrings.answerFailedShort
                    }
                }
                setNotice(RBRecordingFollowUpStrings.askFailedPrefix + message)
            }
            if !Task.isCancelled {
                isAsking = false
            }
        }
    }

    @MainActor
    private func updateEntry(id: String, _ mutate: (inout RBFollowUpEntry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        mutate(&entries[index])
    }

    @MainActor
    private func dismissAnswer(_ id: String) {
        entries.removeAll { $0.id == id }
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

    @MainActor
    private func perform(_ action: RBFollowUpAction, entry: RBFollowUpEntry) {
        switch action.kind.lowercased() {
        case "open_recording":
            if let target = action.payload?["recordingId"], !target.isEmpty {
                if let onOpenRecording {
                    onOpenRecording(target)
                } else {
                    setNotice(RBRecordingFollowUpStrings.openRecordingHintPrefix + target)
                }
            } else if let recordingId, !recordingId.isEmpty {
                if let onOpenRecording {
                    onOpenRecording(recordingId)
                } else {
                    setNotice(RBRecordingFollowUpStrings.openRecordingHintPrefix + recordingId)
                }
            } else {
                setNotice(RBRecordingFollowUpStrings.noneActionHint)
            }
        case "create_task":
            var title = (action.payload?["title"] ?? action.label)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty {
                title = entry.question
            }
            guard !title.isEmpty else {
                setNotice(RBRecordingFollowUpStrings.emptyQuestionError)
                return
            }
            let targetRecording = recordingId ?? resolvedContext?.recordingId
            Task { @MainActor in
                do {
                    let task = try await RBRecordingFollowUpAPI.createTask(title: title, recordingId: targetRecording)
                    let createdTitle = (task?.title ?? title).trimmingCharacters(in: .whitespacesAndNewlines)
                    setNotice(RBRecordingFollowUpStrings.taskCreatedPrefix + createdTitle)
                    onTaskCreated?(task?.id ?? "")
                } catch {
                    setNotice(RBRecordingFollowUpStrings.taskCreateFailedPrefix + error.localizedDescription)
                }
            }
        case "open_settings":
            if let onOpenSettings {
                onOpenSettings()
            } else {
                setNotice(RBRecordingFollowUpStrings.openSettingsHint)
            }
        default:
            setNotice(RBRecordingFollowUpStrings.noneActionHint)
        }
    }

    @MainActor
    private func loadHistoryIfNeeded() async {
        guard !historyLoaded, !historyLoading else { return }
        historyLoading = true
        defer { historyLoading = false }
        do {
            let jobs = try await RBRecordingFollowUpAPI.history(limit: 20)
            let target = resolvedContext?.recordingId ?? recordingId
            let entries = jobs.compactMap { job -> RBFollowUpEntry? in
                let jobId = (job.jobId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !jobId.isEmpty else { return nil }
                if let target, !target.isEmpty {
                    guard job.context?.recordingId == target else { return nil }
                }
                return RBFollowUpEntry(
                    id: jobId,
                    question: (job.question ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    answer: (job.answer ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    actions: job.actions ?? [],
                    error: job.error,
                    isPending: false,
                    createdAt: RBDate.parse(job.createdAt) ?? Date()
                )
            }
            persistedEntries = entries
            historyLoaded = true
        } catch {
            historyLoaded = false
        }
    }
}

typealias RBRecordingFollowUpBar = RBRecordingFollowUp
