//
//  RBAudioSessionManager.swift
//  Conduit
//
// 录音豆 AudioSessionManager 的适配器：保留输入偏好、起录等待蓝牙端口、
// 停录后 0.45s 延迟释放、路由/输入端口快照与媒体服务重置行为；
// 所有 setCategory / setActive / setPreferredInput 都委托给
// VoiceAudioSessionCoordinator 的 recordingCapture lease，适配器内绝不
// 直接抓会话（旧 acquirePlayback 也改为走协调器）。
//

import AVFAudio
import Foundation
import OSLog
import os

// MARK: - 配置

extension VoiceAudioSessionConfiguration {
    /// 录音采集策略：沿用旧 AudioSessionManager.beginRecording() 的稳定配置
    /// （.playAndRecord + .default + .defaultToSpeaker/.allowBluetoothA2DP，
    /// 耳机优先时再加 .allowBluetooth 即 HFP）。
    static func recordingCapture(preferHeadsetInput: Bool) -> Self {
        var options: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetoothA2DP]
        if preferHeadsetInput {
            options.insert(.allowBluetooth)
        }
        return Self(
            category: .playAndRecord,
            mode: .default,
            options: options,
            outputSampleRate: 44_100,
            outputChannelCount: 1
        )
    }
}

// MARK: - Seams

/// 适配器需要的只读路由与输入端口能力；写操作只有 setPreferredInput 且也走协调器。
@MainActor
protocol RBAudioSessionControlling: AnyObject {
    var currentRoute: AVAudioSessionRouteDescription { get }
    var availableInputs: [AVAudioSessionPortDescription]? { get }
    var preferredInput: AVAudioSessionPortDescription? { get }
    /// 仅作为回落供协调器调用；适配器不直接调用它。
    func setPreferredInput(_ port: AVAudioSessionPortDescription?) throws
}

extension AVAudioSession: RBAudioSessionControlling {}

/// 输入偏好窄协议。
@MainActor
protocol RBAudioInputPreference: AnyObject {
    var preferHeadsetInput: Bool { get set }
    var hasHeadsetInput: Bool { get }
    var inputLevelOffsetDB: Float { get }
    /// 当前可用输入端口快照：路由判定需要知道「有哪些可选」。
    var availableInputPorts: [InputPort] { get }
    /// 按偏好把输入钉到首选端口；目标不在 availableInputs 时不 set。
    func applyPreferredInput()
    /// 只选内置麦（掉设备后的兜底），绝不按偏好重选。
    func applyBuiltInInput()
}

/// 会话管理器的对外契约：录音器与回放只依赖这几个问题，不直接持有 AVAudioSession。
@MainActor
protocol RBAudioSessionManaging: AnyObject {
    var isRecordingActive: Bool { get }
    var currentRoute: AVAudioSessionRouteDescription { get }
    var inputPortName: String? { get }
    var inputPortType: AVAudioSession.Port? { get }
    var canStartCaption: Bool { get }
    func beginRecording() throws
    func endRecording()
    func acquirePlayback() -> Bool
    func releasePlayback()
    func refreshInputPort()
    /// 音频服务被系统重启：旧会话已失效，只释放租约/复位内存状态，不再碰旧 session。
    func resetAfterMediaServicesReset()
}

extension RBAudioSessionManaging {
    var inputPortType: AVAudioSession.Port? { nil }
}

// MARK: - Adapter

@MainActor
final class RBAudioSessionManager: RBAudioSessionManaging, RBAudioInputPreference {
    static let shared = RBAudioSessionManager()

    /// 停录后延迟释放录音 lease：盖住停录提示音（约 0.31s）。
    static let deactivationDelay: TimeInterval = 0.45
    /// 与旧 App 设置页共用的 key（新 App 默认开）。
    static let preferHeadsetInputKey = "settings.preferHeadsetInput"

    private let session: RBAudioSessionControlling
    private let coordinator: VoiceAudioSessionCoordinator
    private let schedule: (TimeInterval, @escaping @MainActor () -> Void) -> Void
    private let defaults: UserDefaults
    private static let log = Logger(subsystem: "com.milim.relay", category: "RBRecording")

    private(set) var isRecordingActive = false
    private(set) var playbackCount = 0
    private(set) var recordingStartedAt: Date?
    private(set) var inputPortName: String?
    private(set) var inputPortType: AVAudioSession.Port?

    /// 每次起录 / 停录 +1：延迟释放闭包捕获旧 generation 时自动作废。
    private var generation = 0
    /// 本适配器持有的录音采集租约（0.45s 延迟结束才 release）。
    private var recordingLease: VoiceAudioLease?
    /// 本适配器持有的回放租约（走协调器 .standalonePlayback）。
    private var playbackLease: VoiceAudioLease?

    init(
        coordinator: VoiceAudioSessionCoordinator? = nil,
        session: RBAudioSessionControlling? = nil,
        defaults: UserDefaults = .standard,
        schedule: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, body in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                MainActor.assumeIsolated { body() }
            }
        }
    ) {
        self.coordinator = coordinator ?? .shared
        self.session = session ?? AVAudioSession.sharedInstance()
        self.defaults = defaults
        self.schedule = schedule
        self.coordinator.onMediaServicesWereReset = { [weak self] in
            self?.handleCoordinatorMediaServicesReset()
        }
    }

    var canStartCaption: Bool { isRecordingActive }

    var currentRoute: AVAudioSessionRouteDescription { session.currentRoute }

    // MARK: - 录音

    func beginRecording() throws {
        generation += 1
        let start = Date()
        let configuration = VoiceAudioSessionConfiguration.recordingCapture(
            preferHeadsetInput: preferHeadsetInput
        )
        let existingLease = recordingLease
        do {
            if let existing = existingLease, coordinator.owns(existing) {
                // 停录后 0.45s 内又起录：复用租约（不中途失活掐断提示音），只更新配置。
                try coordinator.recordingReconfigure(existing, configuration: configuration)
            } else {
                recordingLease = nil
                recordingLease = try coordinator.acquire(.recordingCapture, configuration: configuration)
            }
        } catch {
            // A failed reconfigure leaves the existing recordingCapture lease
            // owned by the coordinator; release it so later acquire calls are
            // not permanently refused with audioBusy.
            if let existing = existingLease, coordinator.owns(existing) {
                coordinator.release(existing)
            }
            isRecordingActive = false
            recordingStartedAt = nil
            recordingLease = nil
            Self.log.error("起录会话失败: \(LogRedaction.message(error), privacy: .public)")
            throw error
        }

        recordingStartedAt = start
        isRecordingActive = true
        // 不再无条件钉内置麦：按偏好选，偏好关时才落到内置麦。
        applyPreferredInput()
        refreshInputPort()
        Self.log.info("起录会话就绪 input=\(self.inputPortType?.rawValue ?? "none", privacy: .public)")
    }

    func endRecording() {
        isRecordingActive = false
        recordingStartedAt = nil
        generation += 1
        let endingGeneration = generation
        schedule(Self.deactivationDelay) { [weak self] in
            guard let self else { return }
            // 0.45s 内又起录：不能释放。
            guard self.generation == endingGeneration, !self.isRecordingActive, self.playbackCount == 0 else { return }
            self.releaseRecordingLease()
        }
    }

    /// CallKit 来电路径：同步停录后取消尚未触发的 0.45s 延迟释放，租约由协调器直接清除。
    func cancelPendingDeactivation() {
        generation += 1
        isRecordingActive = false
        recordingStartedAt = nil
    }

    /// 协调器已在 configureForIncomingCall / mediaServicesWereReset 中清除租约，
    /// 适配器只丢弃本地引用，不再重复 release。
    func discardRecordingLeaseAfterCoordinatorRelease() {
        generation += 1
        isRecordingActive = false
        recordingStartedAt = nil
        recordingLease = nil
    }

    private func releaseRecordingLease() {
        guard let lease = recordingLease else { return }
        recordingLease = nil
        coordinator.release(lease)
        Self.log.info("录音采集租约已释放")
    }

    // MARK: - 回放（委托协调器）

    func acquirePlayback() -> Bool {
        // 录音优先：绝不让回放把 .playAndRecord 抢走。
        guard !isRecordingActive else { return false }
        if playbackLease == nil {
            guard let lease = try? coordinator.acquire(.standalonePlayback) else { return false }
            playbackLease = lease
        }
        playbackCount += 1
        return true
    }

    func releasePlayback() {
        // 没持有就 release 必须是 no-op：teardown 与起录通知会重复调用它。
        guard playbackCount > 0 else { return }
        playbackCount -= 1
        guard playbackCount == 0, !isRecordingActive else { return }
        guard let lease = playbackLease else { return }
        playbackLease = nil
        coordinator.release(lease)
    }

    func resetAfterMediaServicesReset() {
        // 系统重启音频服务后旧会话对象已不可用，任何 setActive 都没有意义：
        // 取消延迟定时器、清本地状态，并让协调器清租约与 appliedPolicy（不调用 setActive）。
        coordinator.handleMediaServicesWereReset()
        handleCoordinatorMediaServicesReset()
    }

    /// 协调器监听 mediaServicesWereReset 后同步回调：取消 0.45s 延迟释放定时器、
    /// 清掉本地租约引用，绝不调用已失效的 setActive。
    private func handleCoordinatorMediaServicesReset() {
        generation += 1
        isRecordingActive = false
        playbackCount = 0
        recordingStartedAt = nil
        recordingLease = nil
        playbackLease = nil
    }

    // MARK: - 输入偏好

    var preferHeadsetInput: Bool {
        get {
            guard defaults.object(forKey: Self.preferHeadsetInputKey) != nil else { return true }
            return defaults.bool(forKey: Self.preferHeadsetInputKey)
        }
        set { defaults.set(newValue, forKey: Self.preferHeadsetInputKey) }
    }

    var availableInputPorts: [InputPort] {
        (session.availableInputs ?? []).map(InputPort.init)
    }

    var hasHeadsetInput: Bool {
        InputSelection.hasHeadset(availableInputPorts)
    }

    var inputLevelOffsetDB: Float {
        InputLevelOffset.offset(for: inputPortType)
    }

    func applyPreferredInput() {
        let candidates = session.availableInputs ?? []
        let ports = candidates.map(InputPort.init)
        guard let target = InputSelection.select(ports, preferHeadset: preferHeadsetInput) else {
            Self.log.info("输入偏好无可选端口，保持系统默认")
            return
        }
        guard let selected = candidates.first(where: { $0.uid == target.uid }) else { return }
        // 已经钉在这个端口上就不重复 set，避免每次起录都触发一次路由变化。
        if session.preferredInput?.uid == selected.uid { return }
        do {
            try coordinator.setPreferredInput(selected, intent: .recordingCapture)
            Self.log.info("输入已钉到 \(selected.portType.rawValue, privacy: .public)")
        } catch {
            Self.log.error("钉输入失败: \(LogRedaction.message(error), privacy: .public)")
        }
        refreshInputPort()
    }

    func applyBuiltInInput() {
        let candidates = session.availableInputs ?? []
        guard let builtIn = candidates.first(where: { $0.portType == .builtInMic }) else { return }
        if session.preferredInput?.uid == builtIn.uid { return }
        do {
            try coordinator.setPreferredInput(builtIn, intent: .recordingCapture)
            Self.log.info("输入回落到内置麦")
        } catch {
            Self.log.error("回落内置麦失败: \(LogRedaction.message(error), privacy: .public)")
        }
        refreshInputPort()
    }

    // MARK: - 路由

    func refreshInputPort() {
        let input = session.currentRoute.inputs.first
        inputPortName = input?.portName
        inputPortType = input?.portType
    }
}
