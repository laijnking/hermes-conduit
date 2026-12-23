//
//  RBRecordingController.swift
//  Conduit
//
// Phase 0 冻结接口：P0-4b 的最小界面只依赖这里的
//   RBRecordingController.shared / phase / pendingCount / start() / stop() / refreshPending()
// 录音采集、音频会话租约、本地索引与后台上传全部由本模块内部衔接。
//

import Combine
import Foundation

@MainActor
final class RBRecordingController: ObservableObject {
    enum Phase: Equatable {
        case idle
        case recording(elapsed: TimeInterval)
        case saving
    }

    static let shared: RBRecordingController = {
        let coordinator = VoiceAudioSessionCoordinator.shared
        let sessionManager = RBAudioSessionManager(coordinator: coordinator)
        let recorder = RBAudioRecorder(sessionManager: sessionManager)
        let store = RecordingStore()
        return RBRecordingController(
            coordinator: coordinator,
            sessionManager: sessionManager,
            recorder: recorder,
            store: store,
            credentialProvider: { RBRecordingCredentialStore.loadUploadCredentials() },
            healthProbe: RBRecordingController.defaultHealthProbe,
            permissionProvider: RBAudioRecorder.requestRecordPermission
        )
    }()

    @Published var phase: Phase = .idle
    /// 当前是否处于手机录音阶段（扩展桥接 / 后台意图据此判断起停幂等）。
    var isRecording: Bool {
        if case .recording = phase { return true }
        return false
    }
    @Published private(set) var isPaused: Bool = false
    @Published var pendingCount: Int = 0
    /// 连接/队列健康态：明确区分未登录 / 需重新登录 / 代理不可用 / 离线。
    @Published private(set) var health: RBRecordingHealth = .unknown
    @Published var alertMessage: String?

    private let coordinator: VoiceAudioSessionCoordinator
    private let sessionManager: RBAudioSessionManager
    private let recorder: RBAudioRecorder
    private let store: RecordingStore
    private let credentialProvider: () -> UploadCredentials?
    private let healthProbe: (UploadCredentials) async -> RBRecordingHealth
    private let permissionProvider: () async -> Bool

    /// A5 录音卡（方案 51）：连接/卡录音/取回/入库；字幕不接入。
    private(set) var card: CardStore!

    private var elapsedCancellable: AnyCancellable?
    private var stoppingForIncomingCall = false

    init(
        coordinator: VoiceAudioSessionCoordinator,
        sessionManager: RBAudioSessionManager,
        recorder: RBAudioRecorder,
        store: RecordingStore,
        credentialProvider: @escaping () -> UploadCredentials?,
        healthProbe: @escaping (UploadCredentials) async -> RBRecordingHealth,
        permissionProvider: @escaping () async -> Bool
    ) {
        self.coordinator = coordinator
        self.sessionManager = sessionManager
        self.recorder = recorder
        self.store = store
        self.credentialProvider = credentialProvider
        self.healthProbe = healthProbe
        self.permissionProvider = permissionProvider
        self.pendingCount = store.pendingCount

        recorder.onFinished = { [weak self] finished, reason in
            self?.handleFinished(finished, reason: reason)
        }
        recorder.onDurationCorrected = { [weak self] localId, duration in
            self?.store.updateDuration(localId: localId, duration: duration)
        }
        store.onChange = { [weak self] in
            self?.syncFromStore()
        }

        let card = CardStore()
        self.card = card
        card.canStartCardRecording = { [weak self] in
            guard let self else { return false }
            return !self.recorder.isRecording && !self.coordinator.hasRecordingOwner
        }
        card.ingestCardFile = { [weak self] artifact in
            guard let self else { throw CardIngestError.indexWriteFailed("录音控制器不可用") }
            let localId = try self.store.ingestCardOgg(artifact)
            self.store.enqueueUpload(localId: localId)
            self.applyLocalOutcomes()
            return localId
        }
        card.startupRecoveryFactory = { [weak self, weak card] in
            guard let self, let card else { throw CardIngestError.indexWriteFailed("录音控制器不可用") }
            try self.store.recoverCardIngest()
            await card.recoverRawOnlyTasks()
        }
        store.onCardRecordingIngested = { [weak self] localId in
            guard let self else { return }
            self.store.enqueueUpload(localId: localId)
            self.applyLocalOutcomes()
        }
        store.onWatchRecordingIngested = { [weak self] localId in
            guard let self else { return }
            self.store.enqueueUpload(localId: localId)
            self.applyLocalOutcomes()
        }
        card.startupRecoveryTask = Task { @MainActor [weak card] in
            guard let card, let factory = card.startupRecoveryFactory else { return }
            try await factory()
        }
        coordinator.recordingInterruptionHandler = { [weak self] in
            self?.interruptRecordingForIncomingCall()
        }
    }

    // MARK: - 起录 / 停录

    func start() async throws {
        switch phase {
        case .recording, .saving:
            throw RBRecordingError.alreadyRecording
        case .idle:
            break
        }
        if card.captureState.isActive {
            alertMessage = "录音卡正在录音，请先停止卡录音再录手机。"
            throw RBRecordingError.alreadyRecording
        }
        alertMessage = nil
        let granted = await permissionProvider()
        guard granted else {
            alertMessage = RBRecordingError.microphonePermissionDenied.localizedDescription
            throw RBRecordingError.microphonePermissionDenied
        }

        let localId = UUID()
        let fileURL = store.newFileURL(for: localId)
        do {
            try recorder.start(localId: localId, fileURL: fileURL)
        } catch {
            alertMessage = recorder.alertMessage ?? error.localizedDescription
            throw error
        }
        phase = .recording(elapsed: recorder.elapsed)
        isPaused = false
        elapsedCancellable = recorder.$elapsed
            .receive(on: DispatchQueue.main)
            .sink { [weak self] elapsed in
                MainActor.assumeIsolated {
                    self?.handleElapsed(elapsed)
                }
            }
    }

    /// 暂停/继续：只停/恢复麦克风采集，录音文件不结束，计时冻结/继续。
    func togglePause() {
        guard case .recording = phase else { return }
        if recorder.isPaused {
            recorder.resume()
            isPaused = recorder.isPaused
        } else {
            recorder.pause()
            isPaused = recorder.isPaused
        }
    }

    func pause() {
        guard case .recording = phase, !recorder.isPaused else { return }
        recorder.pause()
        isPaused = recorder.isPaused
    }

    func resume() {
        guard case .recording = phase, recorder.isPaused else { return }
        recorder.resume()
        isPaused = recorder.isPaused
    }

    func stop() async {
        guard recorder.isRecording else {
            if case .recording = phase { phase = .idle }
            elapsedCancellable?.cancel()
            elapsedCancellable = nil
            return
        }
        phase = .saving
        isPaused = false
        _ = recorder.stop(reason: .userStop)
        // recorder.onFinished 已同步写入索引并提交上传队列。
        applyLocalOutcomes()
        phase = .idle
    }

    /// Phase 0 最小录音页的连接表单：保存 Hermes 地址与部署 session-token，随后刷新健康态并续传。
    @discardableResult
    func saveHermesConnection(baseURL: String, sessionToken: String) async -> Bool {
        let saved = RBRecordingCredentialStore.saveConnection(baseURL: baseURL, sessionToken: sessionToken)
        alertMessage = saved ? nil : RBRecordingLocalization.connectionSaveFailed
        await refreshPending()
        return saved
    }

    /// 启动 / 回前台 / 登录或轮换后刷新本机待传队列与连接健康态。
    func refreshPending() async {
        store.refreshPending()
        applyLocalOutcomes()
        health = await evaluateHealth()
    }

    // MARK: - 本机队列读取 / 重试 / 删除 / 文件路径（屏 12）

    /// 本机索引里的全部录音（含 pending / failed / uploaded 本机副本）。
    func localRecordings() -> [Recording] {
        store.recordingsSnapshot()
    }

    /// 系统后台上传队列里仍在排队的本机 id（小写 uuid 字符串）。
    func queuedLocalIds() -> Set<String> {
        BackgroundUploader.shared.pendingLocalIds()
    }

    func localFileURL(for recording: Recording) -> URL {
        store.fileURL(for: recording)
    }

    func hasLocalAudio(_ recording: Recording) -> Bool {
        store.hasLocalAudio(recording)
    }

    /// 已入库卡片文件对应本机录音的服务端 id；只有已上传成功才可打开录音详情。
    func detailRecordingId(forCardFile file: CardFile) -> String? {
        guard let card = card,
              let localId = card.ingestedLocalId(for: file),
              let recording = store.recordingsSnapshot().first(where: { $0.localId == localId }),
              let serverId = recording.serverId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !serverId.isEmpty else { return nil }
        return serverId
    }

    var localQueueHealth: RBRecordingQueueHealth {
        store.queueHealth
    }

    var localAudioCount: Int {
        store.localAudioCount
    }

    /// 手动重试一条本机录音：重置状态并重新入队，随后可调用 `refreshPending()` 刷新健康态。
    func retryLocal(localId: UUID) {
        store.retry(localId: localId)
        applyLocalOutcomes()
    }

    /// 全部重试：跳过已上传与本机文件不完整的记录。
    @discardableResult
    func retryAllLocal() async -> Int {
        let candidates = store.recordingsSnapshot().filter {
            $0.status != .uploaded && !RecordingStore.isBlockedFromUpload($0)
        }
        for recording in candidates {
            store.retry(localId: recording.localId)
        }
        applyLocalOutcomes()
        await refreshPending()
        return candidates.count
    }

    /// 删除本机录音（音频文件 + 本机索引 + 排队任务）；不影响服务端已上传记录。
    func deleteLocal(recording: Recording) {
        store.delete(recording)
        applyLocalOutcomes()
    }

    // MARK: - 录音卡（方案 51）

    /// App 前台/启动：卡片启动恢复 + 自动重连（幂等）。
    func cardActivated() {
        card.setForeground(true)
        card.bootstrap()
    }

    func cardDeactivated() {
        card.setForeground(false)
    }

    // MARK: - 内部衔接

    private func handleElapsed(_ elapsed: TimeInterval) {
        guard case .recording = phase else { return }
        phase = .recording(elapsed: elapsed)
    }

    private func handleFinished(_ finished: FinishedRecording?, reason: RBRecordingStopReason) {
        elapsedCancellable?.cancel()
        elapsedCancellable = nil
        isPaused = false
        if stoppingForIncomingCall {
            alertMessage = RBRecordingLocalization.incomingCallInterrupted
        } else if let message = recorder.alertMessage, !message.isEmpty {
            alertMessage = message
        }
        if let finished {
            store.upsertFinished(finished, interrupted: reason.isInterruption)
            store.updateDuration(localId: finished.localId, duration: finished.duration)
            store.enqueueUpload(localId: finished.localId)
        }
        applyLocalOutcomes()
        if reason != .userStop {
            phase = .idle
        }
    }

    /// CallKit 来电 / 通话开始：在 configureForIncomingCall() 内同步停录保存并
    /// 释放录音租约，不自动续录。租约由协调器随后清除，适配器只取消延迟定时器。
    private func interruptRecordingForIncomingCall() {
        guard recorder.isRecording || coordinator.hasRecordingOwner else { return }
        stoppingForIncomingCall = true
        defer { stoppingForIncomingCall = false }
        if recorder.isRecording {
            _ = recorder.stop(reason: .interrupted)
        }
        sessionManager.cancelPendingDeactivation()
        sessionManager.discardRecordingLeaseAfterCoordinatorRelease()
        elapsedCancellable?.cancel()
        elapsedCancellable = nil
        isPaused = false
        phase = .idle
        applyLocalOutcomes()
    }

    private func applyLocalOutcomes() {
        store.applyPendingOutcomes()
        syncFromStore()
    }

    private func syncFromStore() {
        pendingCount = store.pendingCount
    }

    private func evaluateHealth() async -> RBRecordingHealth {
        guard let credentials = credentialProvider() else {
            return .notSignedIn
        }
        if store.queueHealth.hasNeedsLogin {
            // 有凭据但上次被 401/403 拒绝：提示重新登录；refreshPending 已重新投递验证。
            let probed = await healthProbe(credentials)
            return probed == .ready ? .ready : .needsRelogin
        }
        return await healthProbe(credentials)
    }

    static func defaultHealthProbe(_ credentials: UploadCredentials) async -> RBRecordingHealth {
        do {
            _ = try await RecordingAPI.health(
                baseURL: credentials.baseURL,
                sessionToken: credentials.sessionToken
            )
            return .ready
        } catch let error as RecordingAPIError {
            switch error {
            case .unauthorized, .forbidden, .notSignedIn:
                return .needsRelogin
            case .proxyUnavailable, .healthNotOK, .invalidResponse, .cannotReadFile:
                return .proxyUnavailable
            case .network:
                return .offline
            case let .http(status, _):
                // 只有 2xx 且 ok==true 才算 ready（RecordingAPI.health 已校验）；
                // 其余 4xx（404/405/400 等）都说明代理/插件没就绪，不能判 ready。
                if status == 401 || status == 403 { return .needsRelogin }
                return .proxyUnavailable
            case .invalidBaseURL:
                return .notSignedIn
            }
        } catch {
            return .offline
        }
    }
}
