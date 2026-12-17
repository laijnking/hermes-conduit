//
//  RBIdeaChatStore.swift
//  Conduit
//
//  屏 13「问（多轮）」数据层：
//  - 深聊：GET/POST ideas/{ideaId}/chat，pending 时 2 秒轮询刷新；
//    失败保留原文与同一个 clientMsgId，重试幂等；
//  - 快问：POST brain/ask（带 context {recordingId: ideaId}）+ 轮询 GET brain/ask/{jobId}，
//    展示 answer 与 actions（none/open_recording/create_task/open_settings），
//    create_task 走 POST tasks 真创建。
//  所有请求经 RBAPIClient（Hermes dashboard 插件代理），不直连 receiver。
//

import Foundation

// MARK: - 固定文案

enum RBIdeaChatStrings {
    static let title = "问"
    static let modeChat = "深聊"
    static let modeQuick = "快问"
    static let loading = "正在加载对话…"
    static let emptyTitle = "想聊点什么？"
    static let emptyMessage = "从这条录音出发，问它细节，让它给方案。"
    static let inputPlaceholderChat = "接着说…"
    static let inputPlaceholderQuick = "问大脑…"
    static let send = "发送"
    static let more = "更多"
    static let copyConversation = "复制对话"
    static let exportConversation = "导出对话"
    static let clearInput = "清空输入"
    static let copiedConversation = "已复制对话"
    static let noConversation = "还没有可复制的对话"
    static let clearedInput = "已清空输入"
    static let copyReply = "复制这条回复"
    static let copiedReply = "已复制这条回复"
    static let replyFailedTitle = "这条没答上来"
    static let retry = "重试"
    static let thinking = "正在回复…"
    static let thinkingQuick = "正在思考…"
    static let assistantName = "Hermes · 看了这条录音"
    static let voiceBadge = "语音"
    static let taskResultBadge = "任务结果"
    static let taskStatusPrefix = "状态："
    static let emptyIdeaId = "缺少点子/录音 ID，无法发送。"
    static let emptyQuestion = "先输入要问的问题。"
    static let answerEmpty = "没有返回内容。"
    static let answerFailedShort = "没有拿到回答，稍后重试。"
    static let askTimeout = "等待回答超时，请稍后重试。"
    static let askCancelled = "已取消等待。"
    static let missingJobError = "服务端没有返回任务 id，请稍后再试。"
    static let askFailedFallback = "服务端处理失败，请稍后重试。"
    static let askFailedPrefix = "提问失败："
    static let taskCreatedPrefix = "已创建任务："
    static let taskCreateFailedPrefix = "创建任务失败："
    static let openSettingsHint = "去「设置 › 录音豆」检查连接与大脑配置。"
    static let openRecordingPrefix = "打开录音："
    static let openRecordingCurrent = "当前就是这条录音。"
    static let openRecordingFailedPrefix = "打开录音失败："
    static let noneActionHint = "没有可执行的下一步。"
    static let quickEmptyTitle = "问大脑"
    static let quickEmptyMessage = "快速问一句，会带上当前录音上下文；回答里会给出下一步建议。"
    static let quickContextPrefix = "已带当前录音上下文："
    static let quickContextNone = "未带录音上下文。"
    static let actionsTitle = "接下来"
    static let quickActionPrefix = "快捷问题："
    static let transcriptMe = "我"
    static let transcriptAssistant = "Hermes"
    static let transcriptTask = "任务"
    static let transcriptQuestion = "问"
    static let transcriptAnswer = "答"
    static let transcriptError = "错误"
    static let chatSuggestions = ["帮我写封邮件", "对方会怎么想", "按最坏情况算"]
    static let quickSuggestions = ["把这条拆成待办", "这条里我答应了什么", "最值得先做的一件事是什么"]

    static func errorText(for error: RBIdeaChatError) -> String {
        switch error {
        case .missingIdeaId: return emptyIdeaId
        case .emptyQuestion: return emptyQuestion
        case .missingJobId: return missingJobError
        case .timeout: return askTimeout
        }
    }
}

// MARK: - 解码小工具

private enum RBIdeaChatDecode {
    static func string<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> String? {
        (try? c.decodeIfPresent(String.self, forKey: key)) ?? nil
    }

    static func int<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int? {
        (try? c.decodeIfPresent(Int.self, forKey: key)) ?? nil
    }

    static func bool<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Bool? {
        (try? c.decodeIfPresent(Bool.self, forKey: key)) ?? nil
    }
}

// MARK: - 深聊模型

/// 点子深聊的一条消息（服务端 conversations/<id>.jsonl 的一行）。
struct RBIdeaChatMessage: Decodable, Identifiable, Equatable {
    let seq: Int
    let role: String
    let text: String
    let at: String?
    let source: String?
    let kind: String?
    let taskId: String?
    let taskStatus: String?
    /// 客户端生成的消息幂等键；失败重试时原样带回，服务端据此不重复追加。
    let clientMsgId: String?
    /// assistant 对哪条用户消息的回复。
    let replyTo: Int?
    /// 语音追问的音长（毫秒）。
    let durationMs: Int?

    var id: Int { seq }
    var isUser: Bool { role.lowercased() == "user" }
    /// 任务完成/阻塞由服务端以 assistant 消息写回对话，界面上作为系统条展示。
    var isTaskResult: Bool { (kind ?? "").lowercased() == "task_result" }
    var isVoice: Bool { (source ?? "").lowercased() == "voice" }

    init(
        seq: Int,
        role: String,
        text: String,
        at: String? = nil,
        source: String? = nil,
        kind: String? = nil,
        taskId: String? = nil,
        taskStatus: String? = nil,
        clientMsgId: String? = nil,
        replyTo: Int? = nil,
        durationMs: Int? = nil
    ) {
        self.seq = seq
        self.role = role
        self.text = text
        self.at = at
        self.source = source
        self.kind = kind
        self.taskId = taskId
        self.taskStatus = taskStatus
        self.clientMsgId = clientMsgId
        self.replyTo = replyTo
        self.durationMs = durationMs
    }

    private enum CodingKeys: String, CodingKey {
        case seq, role, text, at, source, kind, taskId, taskStatus
        case clientMsgId, replyTo, durationMs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seq = RBIdeaChatDecode.int(c, .seq) ?? 0
        role = RBIdeaChatDecode.string(c, .role) ?? "assistant"
        text = RBIdeaChatDecode.string(c, .text) ?? ""
        at = RBIdeaChatDecode.string(c, .at)
        source = RBIdeaChatDecode.string(c, .source)
        kind = RBIdeaChatDecode.string(c, .kind)
        taskId = RBIdeaChatDecode.string(c, .taskId)
        taskStatus = RBIdeaChatDecode.string(c, .taskStatus)
        clientMsgId = RBIdeaChatDecode.string(c, .clientMsgId)
        replyTo = RBIdeaChatDecode.int(c, .replyTo)
        durationMs = RBIdeaChatDecode.int(c, .durationMs)
    }
}

/// GET ideas/{id}/chat 的快照。
struct RBIdeaChatSnapshot: Decodable {
    let ok: Bool?
    let ideaId: String?
    let ideaTitle: String?
    let messages: [RBIdeaChatMessage]?
    let lastSeq: Int?
    let pending: Bool?
    let error: String?

    private enum CodingKeys: String, CodingKey {
        case ok, ideaId, ideaTitle, messages, lastSeq, pending, error
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = RBIdeaChatDecode.bool(c, .ok)
        ideaId = RBIdeaChatDecode.string(c, .ideaId)
        ideaTitle = RBIdeaChatDecode.string(c, .ideaTitle)
        messages = (try? c.decodeIfPresent([RBIdeaChatMessage].self, forKey: .messages)) ?? nil
        lastSeq = RBIdeaChatDecode.int(c, .lastSeq)
        pending = RBIdeaChatDecode.bool(c, .pending)
        error = RBIdeaChatDecode.string(c, .error)
    }
}

/// POST ideas/{id}/chat 的返回：刚追加的那条 user 消息 + 是否在跑。
struct RBIdeaChatSendResponse: Decodable {
    let ok: Bool?
    let message: RBIdeaChatMessage?
    let pending: Bool?

    private enum CodingKeys: String, CodingKey { case ok, message, pending }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = RBIdeaChatDecode.bool(c, .ok)
        message = (try? c.decodeIfPresent(RBIdeaChatMessage.self, forKey: .message)) ?? nil
        pending = RBIdeaChatDecode.bool(c, .pending)
    }
}

// MARK: - 快问（brain/ask）模型

struct RBIdeaAskContext: Equatable {
    var recordingId: String
    var segmentIndex: Int?
    var segmentText: String?

    init(recordingId: String, segmentIndex: Int? = nil, segmentText: String? = nil) {
        self.recordingId = recordingId
        self.segmentIndex = segmentIndex
        self.segmentText = segmentText
    }
}

/// 宽松字符串：payload 里夹数字/布尔时也不至于整条解码失败。
struct RBIdeaAskLooseString: Decodable {
    let value: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let text = try? c.decode(String.self) {
            value = text
        } else if let number = try? c.decode(Int.self) {
            value = String(number)
        } else if let flag = try? c.decode(Bool.self) {
            value = flag ? "true" : "false"
        } else if let double = try? c.decode(Double.self) {
            value = String(double)
        } else {
            value = nil
        }
    }
}

/// actions[].kind ∈ none/open_recording/create_task/open_settings。
struct RBIdeaAskAction: Decodable, Identifiable, Equatable {
    let label: String
    let kind: String
    let payload: [String: String]?

    var id: String {
        let target = payload?["recordingId"] ?? ""
        return "\(kind)|\(label)|\(target)"
    }

    init(label: String, kind: String, payload: [String: String]? = nil) {
        self.label = label
        self.kind = kind
        self.payload = payload
    }

    private enum CodingKeys: String, CodingKey { case label, kind, payload }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = RBIdeaChatDecode.string(c, .label) ?? ""
        kind = RBIdeaChatDecode.string(c, .kind) ?? "none"
        if let raw = try? c.decodeIfPresent([String: RBIdeaAskLooseString].self, forKey: .payload) {
            payload = raw.compactMapValues { $0.value }
        } else {
            payload = nil
        }
    }
}

struct RBIdeaAskStartResponse: Decodable {
    let ok: Bool?
    let jobId: String?
    let status: String?
    let createdAt: String?
    let actions: [RBIdeaAskAction]?

    private enum CodingKeys: String, CodingKey { case ok, jobId, status, createdAt, actions }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = RBIdeaChatDecode.bool(c, .ok)
        jobId = RBIdeaChatDecode.string(c, .jobId)
        status = RBIdeaChatDecode.string(c, .status)
        createdAt = RBIdeaChatDecode.string(c, .createdAt)
        actions = (try? c.decodeIfPresent([RBIdeaAskAction].self, forKey: .actions)) ?? nil
    }
}

struct RBIdeaAskRef: Decodable, Equatable {
    let recId: String?
    let title: String?

    private enum CodingKeys: String, CodingKey { case recId, title }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        recId = RBIdeaChatDecode.string(c, .recId)
        title = RBIdeaChatDecode.string(c, .title)
    }
}

struct RBIdeaAskJobContext: Decodable, Equatable {
    let recordingId: String?
    let segmentIndex: Int?
    let segmentText: String?

    private enum CodingKeys: String, CodingKey { case recordingId, segmentIndex, segmentText }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        recordingId = RBIdeaChatDecode.string(c, .recordingId)
        segmentIndex = RBIdeaChatDecode.int(c, .segmentIndex)
        segmentText = RBIdeaChatDecode.string(c, .segmentText)
    }
}

/// GET brain/ask/{jobId}：服务端返回扁平 {ok, jobId, status, answer, refs, actions, ...}，
/// 同时兼容文档里的 {ok, job:{...}} 嵌套形状。
struct RBIdeaAskJob: Decodable, Equatable {
    let ok: Bool?
    let jobId: String?
    let question: String?
    let status: String?
    let answer: String?
    let error: String?
    let createdAt: String?
    let finishedAt: String?
    let actions: [RBIdeaAskAction]?
    let context: RBIdeaAskJobContext?
    let refs: [RBIdeaAskRef]?

    private enum CodingKeys: String, CodingKey {
        case ok, job, jobId, question, status, answer, error
        case createdAt, finishedAt, actions, context, refs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = (try? c.decodeIfPresent(RBIdeaAskJob.self, forKey: .job)) ?? nil {
            self = nested
            return
        }
        ok = RBIdeaChatDecode.bool(c, .ok)
        jobId = RBIdeaChatDecode.string(c, .jobId)
        question = RBIdeaChatDecode.string(c, .question)
        status = RBIdeaChatDecode.string(c, .status)
        answer = RBIdeaChatDecode.string(c, .answer)
        error = RBIdeaChatDecode.string(c, .error)
        createdAt = RBIdeaChatDecode.string(c, .createdAt)
        finishedAt = RBIdeaChatDecode.string(c, .finishedAt)
        actions = (try? c.decodeIfPresent([RBIdeaAskAction].self, forKey: .actions)) ?? nil
        context = (try? c.decodeIfPresent(RBIdeaAskJobContext.self, forKey: .context)) ?? nil
        refs = (try? c.decodeIfPresent([RBIdeaAskRef].self, forKey: .refs)) ?? nil
    }

    /// 终态判定：done/completed/succeeded/success 或 failed/error/canceled/cancelled。
    var isTerminal: Bool {
        let state = (status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["done", "completed", "succeeded", "success", "failed", "error", "canceled", "cancelled"].contains(state) {
            return true
        }
        if state.isEmpty {
            let answerText = (answer ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let errorText = (error ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return !answerText.isEmpty || !errorText.isEmpty
        }
        return false
    }

    var isFailedState: Bool {
        let state = (status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["failed", "error", "canceled", "cancelled"].contains(state)
    }
}

struct RBIdeaTaskInfo: Decodable, Equatable {
    let id: String?
    let title: String?

    private enum CodingKeys: String, CodingKey { case id, title }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = RBIdeaChatDecode.string(c, .id)
        title = RBIdeaChatDecode.string(c, .title)
    }
}

struct RBIdeaTaskCreateResponse: Decodable {
    let ok: Bool?
    let task: RBIdeaTaskInfo?

    private enum CodingKeys: String, CodingKey { case ok, task }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = RBIdeaChatDecode.bool(c, .ok)
        task = (try? c.decodeIfPresent(RBIdeaTaskInfo.self, forKey: .task)) ?? nil
    }
}

// MARK: - 本地错误

enum RBIdeaChatError: LocalizedError, Equatable {
    case missingIdeaId
    case emptyQuestion
    case missingJobId
    case timeout

    var errorDescription: String? {
        RBIdeaChatStrings.errorText(for: self)
    }
}

/// 快问的一条问答（含 answer 与 actions）。
struct RBIdeaAskEntry: Identifiable, Equatable {
    let id: String
    let question: String
    var answer: String
    var actions: [RBIdeaAskAction]
    var error: String?
    var isPending: Bool
    let createdAt: Date
}

// MARK: - API（全部经 RBAPIClient 代理）

enum RBIdeaChatAPI {
    /// GET ideas/{ideaId}/chat?since=&limit=
    static func snapshot(ideaId: String, since: Int = 0, limit: Int = 200) async throws -> RBIdeaChatSnapshot {
        let query = [
            URLQueryItem(name: "since", value: String(max(0, since))),
            URLQueryItem(name: "limit", value: String(max(1, min(limit, 500))))
        ]
        return try await RBAPIClient.get(
            RBIdeaChatSnapshot.self,
            path: "ideas/\(ideaId)/chat",
            queryItems: query
        )
    }

    /// POST ideas/{ideaId}/chat，{text, clientMsgId}；同一 clientMsgId 幂等。
    static func send(ideaId: String, text: String, clientMsgId: String) async throws -> RBIdeaChatSendResponse {
        try await RBAPIClient.send(
            RBIdeaChatSendResponse.self,
            method: "POST",
            path: "ideas/\(ideaId)/chat",
            json: ["text": text, "clientMsgId": clientMsgId]
        )
    }

    /// POST brain/ask，可选 context {recordingId, segmentIndex?, segmentText?}。
    static func ask(question: String, context: RBIdeaAskContext?) async throws -> RBIdeaAskStartResponse {
        var body: [String: Any] = ["question": question]
        if let context {
            var payload: [String: Any] = ["recordingId": context.recordingId]
            if let index = context.segmentIndex { payload["segmentIndex"] = index }
            if let text = context.segmentText, !text.isEmpty { payload["segmentText"] = text }
            body["context"] = payload
        }
        return try await RBAPIClient.send(
            RBIdeaAskStartResponse.self,
            method: "POST",
            path: "brain/ask",
            json: body
        )
    }

    /// GET brain/ask/{jobId}。
    static func askJob(id: String) async throws -> RBIdeaAskJob {
        try await RBAPIClient.get(RBIdeaAskJob.self, path: "brain/ask/\(id)")
    }

    /// 轮询直到 succeeded/done 或 failed；超时抛 RBIdeaChatError.timeout。
    static func waitForAskJob(id: String, maxAttempts: Int = 90) async throws -> RBIdeaAskJob {
        for attempt in 0..<maxAttempts {
            if Task.isCancelled { throw CancellationError() }
            let job = try await askJob(id: id)
            if job.isTerminal { return job }
            if attempt < maxAttempts - 1 {
                let delay = attempt == 0 ? 500 : 1200
                try await Task.sleep(for: .milliseconds(delay))
            }
        }
        throw RBIdeaChatError.timeout
    }

    /// POST tasks：把快问的结论落成任务。
    static func createTask(title: String, recordingId: String?) async throws -> RBIdeaTaskInfo? {
        var body: [String: Any] = [
            "title": title,
            "assigneeType": "hermes",
            "assignee": "Hermes"
        ]
        if let recordingId, !recordingId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["ideaId"] = recordingId
        }
        let response = try await RBAPIClient.send(
            RBIdeaTaskCreateResponse.self,
            method: "POST",
            path: "tasks",
            json: body
        )
        return response.task
    }
}

// MARK: - Store

/// 屏 13 状态机：深聊列表 + 2 秒轮询 + clientMsgId 幂等重试 + 快问 brain/ask。
/// 注意：类本身不标 @MainActor（View.init 可安全构造），所有读写 published 状态的方法标 @MainActor。
final class RBIdeaChatStore: ObservableObject {
    let ideaId: String

    @Published private(set) var messages: [RBIdeaChatMessage] = []
    @Published private(set) var ideaTitle: String = ""
    @Published private(set) var pending = false
    @Published private(set) var serverError: String?
    @Published private(set) var actionError: String?
    @Published private(set) var isLoading = false
    @Published private(set) var isSending = false

    @Published private(set) var askEntries: [RBIdeaAskEntry] = []
    @Published private(set) var isAsking = false

    /// pending=true 时 Hermes 正在生成，界面 2 秒轮一次；服务端单飞，不需要额外节流。
    private static let pollInterval: TimeInterval = 2

    private var pollTask: Task<Void, Never>?
    private var askTask: Task<Void, Never>?
    private var lastSeq = 0
    private var retryText: String?
    private var retryClientMsgId: String?

    init(ideaId: String) {
        self.ideaId = ideaId.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasIdeaId: Bool { !ideaId.isEmpty }
    var displayedError: String? { actionError ?? serverError }
    var canRetry: Bool {
        if pending || isSending { return false }
        if retryText != nil { return true }
        return messages.last(where: { $0.isUser && !$0.isTaskResult })?.clientMsgId != nil
    }

    // MARK: - 深聊：加载

    @MainActor
    func load() async {
        guard !isLoading else { return }
        guard hasIdeaId else {
            serverError = RBIdeaChatStrings.emptyIdeaId
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let snapshot = try await RBIdeaChatAPI.snapshot(ideaId: ideaId, since: 0, limit: 200)
            messages = []
            lastSeq = 0
            apply(snapshot)
            if (snapshot.error ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                serverError = nil
            }
            actionError = nil
            if pending { startPolling() } else { stopPolling() }
        } catch is CancellationError {
            return
        } catch {
            serverError = error.localizedDescription
        }
    }

    // MARK: - 深聊：发送/重试

    @MainActor
    func send(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSending, !pending else { return }
        actionError = nil
        let clientMsgId = UUID().uuidString.lowercased()
        guard hasIdeaId else {
            actionError = RBIdeaChatStrings.emptyIdeaId
            retryText = trimmed
            retryClientMsgId = clientMsgId
            return
        }
        await send(trimmed, clientMsgId: clientMsgId)
    }

    /// 失败后重试：优先复用上次的 clientMsgId 与原文，避免服务端重复追加。
    @MainActor
    func retry() async {
        guard !isSending else { return }
        if let text = retryText, let clientMsgId = retryClientMsgId {
            await send(text, clientMsgId: clientMsgId)
            return
        }
        if messages.isEmpty {
            await load()
            return
        }
        if pending { return }
        await refresh()
    }

    @MainActor
    private func send(_ text: String, clientMsgId: String) async {
        guard hasIdeaId else {
            actionError = RBIdeaChatStrings.emptyIdeaId
            retryText = text
            retryClientMsgId = clientMsgId
            return
        }
        isSending = true
        actionError = nil
        defer { isSending = false }
        do {
            let response = try await RBIdeaChatAPI.send(ideaId: ideaId, text: text, clientMsgId: clientMsgId)
            if let message = response.message {
                applyOutgoing(message, pending: response.pending ?? false)
            } else {
                pending = response.pending ?? false
                if pending { startPolling() }
            }
            serverError = nil
            actionError = nil
            retryText = nil
            retryClientMsgId = nil
            if pending { startPolling() }
        } catch is CancellationError {
            retryText = text
            retryClientMsgId = clientMsgId
        } catch {
            actionError = error.localizedDescription
            retryText = text
            retryClientMsgId = clientMsgId
        }
    }

    /// 把「本机刚发出、服务端已确认」的消息并入列表。
    @MainActor
    func applyOutgoing(_ message: RBIdeaChatMessage, pending: Bool) {
        if !messages.contains(where: { $0.seq == message.seq }) {
            messages.append(message)
            messages.sort { $0.seq < $1.seq }
        }
        lastSeq = max(lastSeq, message.seq)
        self.pending = pending
        if pending { startPolling() }
    }

    // MARK: - 深聊：轮询

    @MainActor
    func startPolling() {
        guard pollTask == nil, hasIdeaId else { return }
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.pollInterval))
                if Task.isCancelled { return }
                guard let self else { return }
                await self.refresh()
                if !self.pending { break }
            }
            if !Task.isCancelled {
                self?.pollTask = nil
            }
        }
    }

    @MainActor
    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    @MainActor
    func refresh() async {
        guard hasIdeaId else { return }
        do {
            let snapshot = try await RBIdeaChatAPI.snapshot(ideaId: ideaId, since: lastSeq, limit: 200)
            apply(snapshot)
        } catch is CancellationError {
            return
        } catch {
            serverError = error.localizedDescription
        }
    }

    @MainActor
    private func apply(_ snapshot: RBIdeaChatSnapshot) {
        if let title = snapshot.ideaTitle, !title.isEmpty {
            ideaTitle = title
        }
        if let incoming = snapshot.messages {
            var merged = Dictionary(uniqueKeysWithValues: messages.map { ($0.seq, $0) })
            for message in incoming { merged[message.seq] = message }
            messages = merged.values.sorted { $0.seq < $1.seq }
        }
        if let seq = snapshot.lastSeq {
            lastSeq = max(lastSeq, seq)
        }
        pending = snapshot.pending ?? pending
        if let error = snapshot.error, !error.isEmpty {
            serverError = error
        } else if !pending {
            serverError = nil
        }
    }

    // MARK: - 快问（brain/ask + actions）

    @MainActor
    func askQuick(_ raw: String) async {
        let question = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        guard hasIdeaId else { return }
        guard !isAsking else { return }
        isAsking = true
        let entryId = UUID().uuidString
        askEntries.insert(
            RBIdeaAskEntry(
                id: entryId,
                question: question,
                answer: "",
                actions: [],
                error: nil,
                isPending: true,
                createdAt: Date()
            ),
            at: 0
        )
        let context = RBIdeaAskContext(recordingId: ideaId)
        askTask?.cancel()
        askTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let start = try await RBIdeaChatAPI.ask(question: question, context: context)
                guard let jobId = start.jobId, !jobId.isEmpty else {
                    throw RBIdeaChatError.missingJobId
                }
                if let actions = start.actions, !actions.isEmpty {
                    self.updateAskEntry(id: entryId) { $0.actions = actions }
                }
                let job = try await RBIdeaChatAPI.waitForAskJob(id: jobId)
                let answer = (job.answer ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let failed = job.isFailedState
                let jobError = (job.error ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                self.updateAskEntry(id: entryId) { item in
                    item.answer = answer
                    if let actions = job.actions { item.actions = actions }
                    if failed {
                        item.error = jobError.isEmpty ? RBIdeaChatStrings.askFailedFallback : jobError
                    } else if !jobError.isEmpty {
                        item.error = jobError
                    }
                    item.isPending = false
                }
            } catch is CancellationError {
                self.updateAskEntry(id: entryId) { item in
                    item.isPending = false
                    item.error = RBIdeaChatStrings.askCancelled
                }
            } catch {
                let message = error.localizedDescription
                self.updateAskEntry(id: entryId) { item in
                    item.isPending = false
                    item.error = message
                    if item.answer.isEmpty {
                        item.answer = RBIdeaChatStrings.answerFailedShort
                    }
                }
            }
            if !Task.isCancelled {
                self.isAsking = false
            }
        }
    }

    @MainActor
    func cancelAsk() {
        askTask?.cancel()
        askTask = nil
        isAsking = false
        for index in askEntries.indices where askEntries[index].isPending {
            askEntries[index].isPending = false
            if askEntries[index].error == nil {
                askEntries[index].error = RBIdeaChatStrings.askCancelled
            }
        }
    }

    @MainActor
    private func updateAskEntry(id: String, _ mutate: (inout RBIdeaAskEntry) -> Void) {
        guard let index = askEntries.firstIndex(where: { $0.id == id }) else { return }
        mutate(&askEntries[index])
    }

    /// 执行快问响应里的 action；返回要提示给用户的文案。
    @MainActor
    func performAskAction(_ action: RBIdeaAskAction, entry: RBIdeaAskEntry) async -> String {
        switch action.kind.lowercased() {
        case "open_recording":
            let target = (action.payload?["recordingId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let resolved = target.isEmpty ? ideaId : target
            if resolved == ideaId, !resolved.isEmpty {
                return RBIdeaChatStrings.openRecordingCurrent
            }
            if resolved.isEmpty {
                return RBIdeaChatStrings.noneActionHint
            }
            return RBIdeaChatStrings.openRecordingPrefix + resolved
        case "create_task":
            var title = (action.payload?["title"] ?? action.label)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty { title = entry.question }
            guard !title.isEmpty else { return RBIdeaChatStrings.emptyQuestion }
            let payloadRecording = (action.payload?["recordingId"] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let targetRecording = payloadRecording.isEmpty ? ideaId : payloadRecording
            do {
                let task = try await RBIdeaChatAPI.createTask(title: title, recordingId: targetRecording)
                let created = (task?.title ?? title).trimmingCharacters(in: .whitespacesAndNewlines)
                return RBIdeaChatStrings.taskCreatedPrefix + created
            } catch {
                return RBIdeaChatStrings.taskCreateFailedPrefix + error.localizedDescription
            }
        case "open_settings":
            return RBIdeaChatStrings.openSettingsHint
        default:
            return RBIdeaChatStrings.noneActionHint
        }
    }

    // MARK: - 导出对话文本

    func chatTranscriptText() -> String {
        messages.map { message in
            let who: String
            if message.isTaskResult {
                who = RBIdeaChatStrings.transcriptTask
            } else if message.isUser {
                who = RBIdeaChatStrings.transcriptMe
            } else {
                who = RBIdeaChatStrings.transcriptAssistant
            }
            return who + "：" + message.text
        }
        .joined(separator: "\n\n")
    }

    func quickTranscriptText() -> String {
        askEntries.reversed().map { entry in
            var lines = [RBIdeaChatStrings.transcriptQuestion + "：" + entry.question]
            if !entry.answer.isEmpty {
                lines.append(RBIdeaChatStrings.transcriptAnswer + "：" + entry.answer)
            }
            if let error = entry.error, !error.isEmpty {
                lines.append(RBIdeaChatStrings.transcriptError + "：" + error)
            }
            return lines.joined(separator: "\n")
        }
        .joined(separator: "\n\n")
    }
}
