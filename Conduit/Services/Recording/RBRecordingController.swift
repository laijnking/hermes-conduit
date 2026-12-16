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
        elapsedCancellable = recorder.$elapsed
            .receive(on: DispatchQueue.main)
            .sink { [weak self] elapsed in
                MainActor.assumeIsolated {
                    self?.handleElapsed(elapsed)
                }
            }
    }

    func stop() async {
        guard recorder.isRecording else {
            if case .recording = phase { phase = .idle }
            elapsedCancellable?.cancel()
            elapsedCancellable = nil
            return
        }
        phase = .saving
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

    // MARK: - 内部衔接

    private func handleElapsed(_ elapsed: TimeInterval) {
        guard case .recording = phase else { return }
        phase = .recording(elapsed: elapsed)
    }

    private func handleFinished(_ finished: FinishedRecording?, reason: RBRecordingStopReason) {
        elapsedCancellable?.cancel()
        elapsedCancellable = nil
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
            case .proxyUnavailable, .healthNotOK, .invalidResponse:
                return .proxyUnavailable
            case .network:
                return .offline
            case let .http(status, _):
                if status == 401 || status == 403 { return .needsRelogin }
                if status >= 500 { return .proxyUnavailable }
                return .ready
            case .invalidBaseURL:
                return .notSignedIn
            case .cannotReadFile:
                return .offline
            }
        } catch {
            return .offline
        }
    }
}
