//
//  BackgroundUploader.swift
//  Conduit
//
// 录音后台上传队列：.background(withIdentifier: "com.liuaj.conduit.recording-upload")
// + sessionSendsLaunchEvents=true，状态落盘 Documents/upload-queue.json。
//
// 相对旧 App 的丢队分支改造：
// - 401/403/无会话 → 标「需重新登录」，任务保留并暂停自动重试，登录/轮换后续传；
// - 网络错误 / 5xx / 代理 502-504 → 永久保留 pending（capped backoff 120s），
//   不因 maxAttempts 用尽移出队列；
// - 400/413/415 等永久错误 → 标失败并移出上传队列，但本地音频保留（由 RecordingStore 管理）；
// - 只有永久错误与用户主动删除才移出队列；凭据每次从 Keychain 解析。
//

import Foundation

// MARK: - Transport seam

struct RBUploadTaskEvent {
    let taskIdentifier: Int
    let localId: String?
    let response: HTTPURLResponse?
    let data: Data
    let error: Error?
}

/// 后台上传执行层；生产是 background URLSession，测试注入内存实现。
protocol RBUploadTransport: AnyObject {
    var onTaskEvent: ((RBUploadTaskEvent) -> Void)? { get set }
    var onBackgroundEventsFinished: (() -> Void)? { get set }
    /// 重新接上同标识的后台会话，否则收不到系统回调。
    func resumeSession()
    func startUpload(_ request: URLRequest, bodyFileURL: URL, localId: String) -> Int
    func cancelUpload(taskIdentifier: Int)
    /// localId (taskDescription) -> taskIdentifier
    func currentTasks(completion: @escaping ([String: Int]) -> Void)
}

final class BackgroundURLSessionTransport: NSObject, RBUploadTransport, URLSessionDelegate, URLSessionTaskDelegate, URLSessionDataDelegate {
    let identifier: String
    var onTaskEvent: ((RBUploadTaskEvent) -> Void)?
    var onBackgroundEventsFinished: (() -> Void)?

    private var buffers: [Int: Data] = [:]

    init(identifier: String) {
        self.identifier = identifier
        super.init()
    }

    lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        // App 被挂起/杀掉后，系统仍会替我们传完，并把 App 叫起来收事件。
        configuration.sessionSendsLaunchEvents = true
        // 有网就传，不等到充电/闲时。
        configuration.isDiscretionary = false
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 24 * 60 * 60
        configuration.httpMaximumConnectionsPerHost = 1
        // 断网时立即报错 → 退避重试链启动（默认 true 会一直挂起）。
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    func resumeSession() {
        _ = session
    }

    func startUpload(_ request: URLRequest, bodyFileURL: URL, localId: String) -> Int {
        let task = session.uploadTask(with: request, fromFile: bodyFileURL)
        task.taskDescription = localId
        task.resume()
        return task.taskIdentifier
    }

    func cancelUpload(taskIdentifier: Int) {
        let session = self.session
        session.getAllTasks { tasks in
            tasks.first { $0.taskIdentifier == taskIdentifier }?.cancel()
        }
    }

    func currentTasks(completion: @escaping ([String: Int]) -> Void) {
        session.getAllTasks { tasks in
            var alive: [String: Int] = [:]
            for task in tasks {
                if let description = task.taskDescription { alive[description] = task.taskIdentifier }
            }
            completion(alive)
        }
    }

    // MARK: URLSession delegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        buffers[dataTask.taskIdentifier, default: Data()].append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let identifier = task.taskIdentifier
        let received = buffers.removeValue(forKey: identifier) ?? Data()
        let event = RBUploadTaskEvent(
            taskIdentifier: identifier,
            localId: task.taskDescription,
            response: task.response as? HTTPURLResponse,
            data: received,
            error: error
        )
        onTaskEvent?(event)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        onBackgroundEventsFinished?()
    }
}

// MARK: - Outcomes

enum UploadOutcomeKind: String, Codable, Equatable {
    case uploaded
    case needsLogin = "needs_login"
    case transient
    case permanent
}

struct UploadOutcome: Codable, Equatable {
    var localId: String
    var kind: UploadOutcomeKind
    var serverId: String?
    var error: String?
    var statusCode: Int?
    var proxyUnavailable: Bool?
}

// MARK: - Uploader

final class BackgroundUploader {
    static let shared: BackgroundUploader = {
        let fileManager = FileManager.default
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let transport = BackgroundURLSessionTransport(identifier: sessionIdentifier)
        return BackgroundUploader(
            transport: transport,
            credentials: { RBRecordingCredentialStore.loadUploadCredentials() },
            stateFile: documents.appendingPathComponent("upload-queue.json", isDirectory: false),
            bodyDirectory: support.appendingPathComponent("upload-body", isDirectory: true),
            recordingsDirectory: documents.appendingPathComponent("recordings", isDirectory: true)
        )
    }()

    /// 后台会话唯一标识（P0-4b 的 AppDelegate 按它转发事件）。
    static let sessionIdentifier = "com.liuaj.conduit.recording-upload"
    /// 旧值保留用于退避指数封顶；瞬时失败不会因尝试次数用完移出 pending。
    static let maxAttempts = 6
    /// 退避上限（秒）。
    static let maxBackoff: TimeInterval = 120

    /// 有结果落盘时回调（主线程），由 RecordingStore 领走。
    var onOutcomesReady: (() -> Void)?

    struct PendingTask: Codable {
        enum State: String, Codable {
            case waiting
            case retrying
            case needsLogin = "needs_login"
        }

        var localId: String
        var fileName: String
        var meta: UploadMeta
        var taskIdentifier: Int?
        var startedAt: Date?
        var attempts: Int
        var nextAttemptAt: Date?
        var state: State
        var lastError: String?
        var baseURL: String?
        var credentialTag: String?

        init(
            localId: String,
            fileName: String,
            meta: UploadMeta,
            taskIdentifier: Int? = nil,
            startedAt: Date? = nil,
            attempts: Int = 0,
            nextAttemptAt: Date? = nil,
            state: State = .waiting,
            lastError: String? = nil,
            baseURL: String? = nil,
            credentialTag: String? = nil
        ) {
            self.localId = localId
            self.fileName = fileName
            self.meta = meta
            self.taskIdentifier = taskIdentifier
            self.startedAt = startedAt
            self.attempts = attempts
            self.nextAttemptAt = nextAttemptAt
            self.state = state
            self.lastError = lastError
            self.baseURL = baseURL
            self.credentialTag = credentialTag
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            localId = try container.decode(String.self, forKey: .localId)
            fileName = try container.decode(String.self, forKey: .fileName)
            meta = try container.decode(UploadMeta.self, forKey: .meta)
            taskIdentifier = try container.decodeIfPresent(Int.self, forKey: .taskIdentifier)
            startedAt = try container.decodeIfPresent(Date.self, forKey: .startedAt)
            attempts = try container.decodeIfPresent(Int.self, forKey: .attempts) ?? 0
            nextAttemptAt = try container.decodeIfPresent(Date.self, forKey: .nextAttemptAt)
            state = try container.decodeIfPresent(State.self, forKey: .state) ?? .waiting
            lastError = try container.decodeIfPresent(String.self, forKey: .lastError)
            baseURL = try container.decodeIfPresent(String.self, forKey: .baseURL)
            credentialTag = try container.decodeIfPresent(String.self, forKey: .credentialTag)
        }
    }

    private struct Journal: Codable {
        var tasks: [PendingTask]
        var outcomes: [UploadOutcome]
    }

    /// 所有可变状态都只在 queue 上改；UI 回调统一回主线程。
    let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = BackgroundUploader.sessionIdentifier
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    private let transport: RBUploadTransport
    private let fileManager: FileManager
    private let stateFile: URL
    private let bodyDirectory: URL
    private let recordingsDirectory: URL
    private let scheduleRetry: (TimeInterval, @escaping () -> Void) -> Void
    private let now: () -> Date
    private let launchTime = Date()
    private var credentialsProvider: () -> UploadCredentials?

    private var pending: [String: PendingTask] = [:]
    private var outcomes: [UploadOutcome] = []
    /// taskIdentifier -> 请求体临时文件（传完即删）
    private var bodyFiles: [Int: URL] = [:]
    /// 系统交给我们、要在 urlSessionDidFinishEvents 里还回去的回调
    private var backgroundCompletionHandler: (() -> Void)?
    /// localId -> 退避代次，重复安排或删除时使旧的退避闭包作废
    private var retryGeneration: [String: Int] = [:]
    /// 用户主动删除而取消的 localId。
    private var deleteCancels: Set<String> = []

    init(
        transport: RBUploadTransport,
        credentials: @escaping () -> UploadCredentials?,
        stateFile: URL,
        bodyDirectory: URL,
        recordingsDirectory: URL,
        fileManager: FileManager = .default,
        scheduleRetry: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: work)
        },
        now: @escaping () -> Date = Date.init
    ) {
        self.transport = transport
        self.credentialsProvider = credentials
        self.stateFile = stateFile
        self.bodyDirectory = bodyDirectory
        self.recordingsDirectory = recordingsDirectory
        self.fileManager = fileManager
        self.scheduleRetry = scheduleRetry
        self.now = now
        try? fileManager.createDirectory(at: bodyDirectory, withIntermediateDirectories: true)
        transport.onTaskEvent = { [weak self] event in
            self?.queue.addOperation { [weak self] in self?.handle(event) }
        }
        transport.onBackgroundEventsFinished = { [weak self] in
            guard let self else { return }
            self.queue.addOperation { [weak self] in
                guard let self else { return }
                let handler = self.backgroundCompletionHandler
                self.backgroundCompletionHandler = nil
                self.saveJournal()
                if let handler { DispatchQueue.main.async { handler() } }
            }
        }
        loadJournal()
        cleanStaleBodyFiles()
    }

    // MARK: - 对外接口

    /// App 被系统唤起来处理后台会话事件时，保管系统的 completionHandler。
    func setBackgroundCompletionHandler(_ handler: @escaping () -> Void) {
        queue.addOperation { [weak self] in
            guard let self else { handler(); return }
            self.backgroundCompletionHandler = handler
            self.transport.resumeSession()
        }
    }

    /// 把一条录音交给后台队列；同一条已存在则忽略（不重复投递）。
    func submit(localId: String, fileName: String, meta: UploadMeta) {
        queue.addOperation { [weak self] in
            guard let self else { return }
            if self.pending[localId] != nil { return }
            self.deleteCancels.remove(localId)
            self.pending[localId] = PendingTask(
                localId: localId,
                fileName: fileName,
                meta: meta,
                state: .waiting
            )
            self.saveJournal()
            self.start(localId: localId)
        }
    }

    /// App 启动 / 回前台 / 登录或 token 轮换后：更新凭据来源并清点队列，
    /// 需重新登录的任务在拿到新凭据后继续，退避中的任务按计划继续。
    func resumePending(credentials: @escaping () -> UploadCredentials?) {
        queue.addOperation { [weak self] in
            guard let self else { return }
            self.credentialsProvider = credentials
            self.transport.currentTasks { [weak self] alive in
                guard let self else { return }
                self.queue.addOperation { [weak self] in
                    self?.reconcile(aliveByLocalId: alive)
                }
            }
        }
    }

    /// 等待队列清空（测试用）。
    func waitUntilIdleForTesting() {
        queue.waitUntilAllOperationsAreFinished()
    }

    /// 删除录音时取消它的排队任务（只有用户删除与永久错误会移出队列）。
    func cancel(localId: String) {
        queue.addOperation { [weak self] in
            guard let self else { return }
            if let identifier = self.pending[localId]?.taskIdentifier {
                self.deleteCancels.insert(localId)
                self.transport.cancelUpload(taskIdentifier: identifier)
                self.removeBodyFile(identifier)
            }
            self.invalidateRetry(localId)
            self.pending[localId] = nil
            self.saveJournal()
        }
    }

    /// 队列里还留着的任务（含正在传、等退避、需重新登录的）。
    func pendingLocalIds() -> Set<String> {
        var ids: Set<String> = []
        let semaphore = DispatchSemaphore(value: 0)
        queue.addOperation { [weak self] in
            if let self { ids = Set(self.pending.keys) }
            semaphore.signal()
        }
        semaphore.wait()
        return ids
    }

    /// 队列里某条任务的状态快照（测试/诊断用）。
    func pendingSnapshot(localId: String) -> PendingTask? {
        var snapshot: PendingTask?
        let semaphore = DispatchSemaphore(value: 0)
        queue.addOperation { [weak self] in
            snapshot = self?.pending[localId]
            semaphore.signal()
        }
        semaphore.wait()
        return snapshot
    }

    /// 取走已落盘的结果并清空。
    func drainOutcomes() -> [UploadOutcome] {
        var drained: [UploadOutcome] = []
        let semaphore = DispatchSemaphore(value: 0)
        queue.addOperation { [weak self] in
            defer { semaphore.signal() }
            guard let self else { return }
            drained = self.outcomes
            self.outcomes.removeAll()
            self.saveJournal()
        }
        semaphore.wait()
        return drained
    }

    /// 卡死任务的看门狗阈值。
    static let stuckThreshold: TimeInterval = 180

    /// 找出卡死的任务并强制重投（丢弃旧 task，用当前地址重新投递）。
    @discardableResult
    func restartStuckTasks() -> Set<String> {
        var restarted = Set<String>()
        let semaphore = DispatchSemaphore(value: 0)
        queue.addOperation { [weak self] in
            guard let self else {
                semaphore.signal()
                return
            }
            let current = self.now()
            for (localId, task) in self.pending {
                guard task.state != .needsLogin else { continue }
                guard let startedAt = task.startedAt else { continue }
                guard current.timeIntervalSince(startedAt) >= Self.stuckThreshold else { continue }
                if let next = task.nextAttemptAt, next > current { continue }
                if let identifier = task.taskIdentifier {
                    self.transport.cancelUpload(taskIdentifier: identifier)
                    self.removeBodyFile(identifier)
                }
                self.invalidateRetry(localId)
                self.pending[localId]?.taskIdentifier = nil
                self.pending[localId]?.startedAt = nil
                self.pending[localId]?.attempts = 0
                self.pending[localId]?.nextAttemptAt = nil
                self.pending[localId]?.state = .waiting
                self.start(localId: localId)
                restarted.insert(localId)
            }
            self.saveJournal()
            semaphore.signal()
        }
        semaphore.wait()
        return restarted
    }

    // MARK: - 对账与投递

    private func reconcile(aliveByLocalId: [String: Int]) {
        let credentials = credentialsProvider()
        let currentTag = credentials.map(RBRecordingCredentialFingerprint.tag(for:))
        for localId in Array(pending.keys) {
            guard var task = pending[localId] else { continue }
            let aliveIdentifier = aliveByLocalId[localId]
            let credentialsChanged: Bool = {
                guard let credentials else { return false }
                if let oldTag = task.credentialTag, oldTag != currentTag { return true }
                if let oldURL = task.baseURL, oldURL != credentials.baseURL.absoluteString { return true }
                return false
            }()

            if let aliveIdentifier {
                if credentialsChanged {
                    // token 轮换或地址变化：放弃旧 task，立刻用新凭据重投。
                    transport.cancelUpload(taskIdentifier: aliveIdentifier)
                    removeBodyFile(aliveIdentifier)
                    task.taskIdentifier = nil
                    task.startedAt = nil
                    task.nextAttemptAt = nil
                    pending[localId] = task
                    start(localId: localId)
                } else {
                    // 系统还在替我们传（或重启后 taskIdentifier 变）：按 taskDescription 认领。
                    task.taskIdentifier = aliveIdentifier
                    pending[localId] = task
                }
                continue
            }

            // 本次启动后才投递的：可能只是快照拍早了，交给它自己完成。
            if task.taskIdentifier != nil, let startedAt = task.startedAt, startedAt >= launchTime {
                continue
            }

            // 任务已不在系统手里（强杀 / 系统丢弃）。
            if task.taskIdentifier != nil {
                task.taskIdentifier = nil
                task.startedAt = nil
                pending[localId] = task
            }

            switch task.state {
            case .needsLogin:
                if credentials != nil {
                    task.state = .waiting
                    task.attempts = 0
                    task.nextAttemptAt = nil
                    task.lastError = nil
                    pending[localId] = task
                    start(localId: localId)
                }
            case .waiting:
                start(localId: localId)
            case .retrying:
                if let next = task.nextAttemptAt, next > now() {
                    schedule(localId: localId, after: next.timeIntervalSince(now()))
                } else {
                    start(localId: localId)
                }
            }
        }
        saveJournal()
    }

    private func start(localId: String) {
        guard var task = pending[localId] else { return }
        // 已经在传了就不再发一份。
        guard task.taskIdentifier == nil else { return }

        guard let credentials = credentialsProvider(),
              !credentials.sessionToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            markNeedsLogin(localId, message: RBRecordingLocalization.notSignedIn, statusCode: nil)
            return
        }

        guard let fileURL = Self.audioFileURL(fileName: task.fileName, in: recordingsDirectory),
              fileManager.fileExists(atPath: fileURL.path) else {
            finishPermanent(localId, message: "本地音频文件不存在", statusCode: nil)
            return
        }

        let bodyURL = bodyDirectory.appendingPathComponent("\(task.localId)-\(UUID().uuidString).multipart")
        let request: URLRequest
        do {
            request = try RecordingAPI.makeBackgroundUploadRequest(
                fileURL: fileURL,
                fileName: task.fileName,
                meta: task.meta,
                baseURL: credentials.baseURL,
                sessionToken: credentials.sessionToken,
                bodyFileURL: bodyURL
            )
        } catch let error as RecordingAPIError {
            try? fileManager.removeItem(at: bodyURL)
            if error.needsRelogin {
                markNeedsLogin(localId, message: error.localizedDescription, statusCode: nil)
            } else if case .cannotReadFile = error {
                finishPermanent(localId, message: error.localizedDescription, statusCode: nil)
            } else {
                retryTransient(localId, message: error.localizedDescription, statusCode: nil, proxyUnavailable: false)
            }
            return
        } catch {
            try? fileManager.removeItem(at: bodyURL)
            retryTransient(localId, message: error.localizedDescription, statusCode: nil, proxyUnavailable: false)
            return
        }

        task.attempts += 1
        task.startedAt = now()
        task.nextAttemptAt = nil
        task.state = .waiting
        task.baseURL = credentials.baseURL.absoluteString
        task.credentialTag = RBRecordingCredentialFingerprint.tag(for: credentials)
        pending[localId] = task

        let identifier = transport.startUpload(request, bodyFileURL: bodyURL, localId: localId)
        bodyFiles[identifier] = bodyURL
        pending[localId]?.taskIdentifier = identifier
        saveJournal()
    }

    // MARK: - 结果处理

    private func handle(_ event: RBUploadTaskEvent) {
        let identifier = event.taskIdentifier
        removeBodyFile(identifier)
        guard let localId = event.localId, let current = pending[localId] else { return }
        guard current.taskIdentifier == identifier || current.taskIdentifier == nil else { return }

        if let error = event.error {
            if let urlError = error as? URLError, urlError.code == .cancelled {
                if deleteCancels.remove(localId) != nil {
                    invalidateRetry(localId)
                    pending[localId] = nil
                    saveJournal()
                    return
                }
                guard pending[localId]?.state != .needsLogin else { return }
                pending[localId]?.taskIdentifier = nil
                pending[localId]?.startedAt = nil
                retryTransient(localId, message: "上传任务被系统中断", statusCode: nil, proxyUnavailable: false)
                return
            }
            pending[localId]?.taskIdentifier = nil
            pending[localId]?.startedAt = nil
            retryTransient(localId, message: error.localizedDescription, statusCode: nil, proxyUnavailable: false)
            return
        }

        pending[localId]?.taskIdentifier = nil
        pending[localId]?.startedAt = nil

        guard let http = event.response else {
            retryTransient(localId, message: "服务器响应格式不正确", statusCode: nil, proxyUnavailable: false)
            return
        }

        let statusCode = http.statusCode
        if (200..<300).contains(statusCode) {
            guard let decoded = try? JSONDecoder().decode(UploadResponse.self, from: event.data) else {
                retryTransient(localId, message: "服务器响应格式不正确", statusCode: statusCode, proxyUnavailable: false)
                return
            }
            finishUploaded(localId, serverId: decoded.id)
            return
        }

        let message = RecordingAPILocalization.describeHTTPFailure(
            status: statusCode,
            message: RecordingAPI.serverMessage(from: event.data)
        )
        switch RecordingAPI.classifyFailure(status: statusCode) {
        case .needsLogin:
            markNeedsLogin(localId, message: message, statusCode: statusCode)
        case .transient:
            retryTransient(
                localId,
                message: message,
                statusCode: statusCode,
                proxyUnavailable: RecordingAPI.isProxyUnavailable(status: statusCode)
            )
        case .permanent:
            finishPermanent(localId, message: message, statusCode: statusCode)
        }
    }

    private func markNeedsLogin(_ localId: String, message: String, statusCode: Int?) {
        guard var task = pending[localId] else { return }
        let wasNeedsLogin = task.state == .needsLogin
        invalidateRetry(localId)
        task.taskIdentifier = nil
        task.startedAt = nil
        task.nextAttemptAt = nil
        task.state = .needsLogin
        task.lastError = message
        pending[localId] = task
        if !wasNeedsLogin {
            appendOutcome(UploadOutcome(
                localId: localId,
                kind: .needsLogin,
                serverId: nil,
                error: message,
                statusCode: statusCode,
                proxyUnavailable: false
            ))
        }
        saveJournal()
    }

    /// 瞬时失败：保留 pending，capped backoff 自动重试；即使尝试次数超过 maxAttempts 也不移出队列。
    private func retryTransient(
        _ localId: String,
        message: String,
        statusCode: Int?,
        proxyUnavailable: Bool
    ) {
        guard var task = pending[localId] else { return }
        invalidateRetry(localId)
        task.taskIdentifier = nil
        task.startedAt = nil
        task.state = .retrying
        task.lastError = message
        let delay = Self.backoffDelay(attempts: task.attempts)
        task.nextAttemptAt = now().addingTimeInterval(delay)
        pending[localId] = task
        appendOutcome(UploadOutcome(
            localId: localId,
            kind: .transient,
            serverId: nil,
            error: message,
            statusCode: statusCode,
            proxyUnavailable: proxyUnavailable
        ))
        saveJournal()
        schedule(localId: localId, after: delay)
    }

    /// 永久错误：移出上传队列并写结果，本地音频由 RecordingStore 保留。
    private func finishPermanent(_ localId: String, message: String, statusCode: Int?) {
        invalidateRetry(localId)
        if let identifier = pending[localId]?.taskIdentifier {
            removeBodyFile(identifier)
        }
        pending[localId] = nil
        appendOutcome(UploadOutcome(
            localId: localId,
            kind: .permanent,
            serverId: nil,
            error: message,
            statusCode: statusCode,
            proxyUnavailable: false
        ))
        saveJournal()
    }

    private func finishUploaded(_ localId: String, serverId: String) {
        invalidateRetry(localId)
        if let identifier = pending[localId]?.taskIdentifier {
            removeBodyFile(identifier)
        }
        pending[localId] = nil
        appendOutcome(UploadOutcome(
            localId: localId,
            kind: .uploaded,
            serverId: serverId,
            error: nil,
            statusCode: 201,
            proxyUnavailable: false
        ))
        saveJournal()
    }

    private func appendOutcome(_ outcome: UploadOutcome) {
        outcomes.append(outcome)
        DispatchQueue.main.async { [weak self] in
            self?.onOutcomesReady?()
        }
    }

    static func backoffDelay(attempts: Int) -> TimeInterval {
        let capped = min(max(attempts, 1), maxAttempts)
        return min(pow(2, Double(capped)) * 2, maxBackoff)
    }

    // MARK: - 退避调度

    private func schedule(localId: String, after delay: TimeInterval) {
        let generation = (retryGeneration[localId] ?? 0) + 1
        retryGeneration[localId] = generation
        scheduleRetry(max(0, delay)) { [weak self] in
            guard let self else { return }
            self.queue.addOperation { [weak self] in
                guard let self else { return }
                guard self.retryGeneration[localId] == generation else { return }
                guard let task = self.pending[localId], task.taskIdentifier == nil else { return }
                if let next = task.nextAttemptAt, next > self.now() {
                    self.schedule(localId: localId, after: next.timeIntervalSince(self.now()))
                    return
                }
                self.start(localId: localId)
            }
        }
    }

    private func invalidateRetry(_ localId: String) {
        retryGeneration[localId] = (retryGeneration[localId] ?? 0) + 1
    }

    // MARK: - 落盘

    private func loadJournal() {
        guard let data = try? Data(contentsOf: stateFile) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let journal = try? decoder.decode(Journal.self, from: data) else {
            try? fileManager.removeItem(at: stateFile)
            return
        }
        pending = Dictionary(uniqueKeysWithValues: journal.tasks.map { ($0.localId, $0) })
        outcomes = journal.outcomes
    }

    private func saveJournal() {
        let journal = Journal(tasks: Array(pending.values), outcomes: outcomes)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(journal) else { return }
        try? data.write(to: stateFile, options: [.atomic])
    }

    private func removeBodyFile(_ identifier: Int) {
        guard let url = bodyFiles[identifier] else { return }
        bodyFiles[identifier] = nil
        try? fileManager.removeItem(at: url)
    }

    /// 清掉上次异常退出残留的请求体（1 天前的）；仍在传的文件不动。
    private func cleanStaleBodyFiles() {
        guard let files = try? fileManager.contentsOfDirectory(
            at: bodyDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }
        let cutoff = Date().addingTimeInterval(-24 * 60 * 60)
        for file in files {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if modified < cutoff {
                try? fileManager.removeItem(at: file)
            }
        }
    }

    /// 文件名来自本地索引，只接受最后一段，避免路径穿越。
    private static func audioFileURL(fileName: String, in directory: URL) -> URL? {
        guard !fileName.isEmpty, URL(fileURLWithPath: fileName).lastPathComponent == fileName else { return nil }
        return directory.appendingPathComponent(fileName)
    }
}
