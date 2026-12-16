//
//  RBAudioRecorder.swift
//  Conduit
//
// AVAudioRecorder 封装：m4a / AAC / 44.1kHz / 单声道 / 64kbps。
// 从 ios/RecorderBean/Services/AudioRecorder.swift 移植，去掉旧设置页/Endpoint
// 依赖，音频会话统一交给 RBAudioSessionManager（它再委托协调器）。
//

import AVFoundation
import Combine
import Foundation
import OSLog
import os

// MARK: - Recorder backend seam

/// 记录器的可注入内核，测试不碰麦克风。
@MainActor
protocol RBAudioRecordingBackend: AnyObject {
    var isMeteringEnabled: Bool { get set }
    var currentTime: TimeInterval { get }
    func prepareToRecord() -> Bool
    func record() -> Bool
    func pause()
    func stop()
    func updateMeters()
    func averagePower(forChannel channelNumber: Int) -> Float
}

extension AVAudioRecorder: RBAudioRecordingBackend {}

@MainActor
final class RBAudioRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    @Published private(set) var elapsed: TimeInterval = 0
    /// 0…1 的输入电平，只用于界面波形（不做录音逻辑）。
    @Published private(set) var level: CGFloat = 0
    /// 原始 averagePower（-160…0 dB）。
    @Published private(set) var inputDB: Float = -160
    @Published private(set) var finished: FinishedRecording?
    @Published var alertMessage: String?
    @Published private(set) var inputPortName: String?
    @Published private(set) var inputPortType: AVAudioSession.Port?
    @Published private(set) var inputDevice: RecordingInputDevice = .unknown
    @Published private(set) var inputLevelOffsetDB: Float = 0

    private var recorder: RBAudioRecordingBackend?
    private let chime: RBRecordingChimePlaying
    private let sessionManager: RBAudioSessionManaging
    private let fileManager: FileManager
    /// 起录等待蓝牙端口的 sleep 可注入：测试里不真等 0.8s。
    private let sleep: (TimeInterval) -> Void
    private let makeRecorder: (URL, [String: Any]) throws -> RBAudioRecordingBackend
    private var inputPreference: RBAudioInputPreference? { sessionManager as? RBAudioInputPreference }
    private var routeSnapshot: RouteSnapshot?

    private var timer: Timer?
    private var startedAt: Date?
    private var currentLocalId: UUID?
    private var currentURL: URL?
    private var clock = RecordingClock()
    private var watchdog = CaptureWatchdog()
    private var routeLost = false
    private var observers: [NSObjectProtocol] = []

    /// 停录/中断完成事件（文件过小被丢弃时 finished 为 nil）。同步回调。
    var onFinished: ((FinishedRecording?, RBRecordingStopReason) -> Void)?
    /// 停录瞬间先按临时时长发布；后台解析出文件真实时长且差 >0.25s 时回调校正索引。
    var onDurationCorrected: ((UUID, TimeInterval) -> Void)?

    private static let log = Logger(subsystem: "com.milim.relay", category: "RBRecording")

    init(
        sessionManager: RBAudioSessionManaging? = nil,
        fileManager: FileManager = .default,
        chime: RBRecordingChimePlaying? = nil,
        sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        makeRecorder: ((URL, [String: Any]) throws -> RBAudioRecordingBackend)? = nil
    ) {
        self.sessionManager = sessionManager ?? RBAudioSessionManager.shared
        self.fileManager = fileManager
        self.chime = chime ?? RBRecordingChime()
        self.sleep = sleep
        self.makeRecorder = makeRecorder ?? { url, settings in
            try AVAudioRecorder(url: url, settings: settings)
        }
        registerObservers()
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    static func requestRecordPermission() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            return await AVAudioApplication.requestRecordPermission()
        @unknown default:
            return false
        }
    }

    // MARK: - 开始 / 停止

    func start(localId: UUID, fileURL: URL) throws {
        guard recorder == nil, !isRecording else { return }

        // 顺序：先拿到会话，再通知播放器让路，最后才播提示音并建 recorder。
        do {
            try sessionManager.beginRecording()
        } catch {
            alertMessage = Self.startFailureMessage(error)
            isRecording = false
            try? fileManager.removeItem(at: fileURL)
            throw error
        }

        let beginDate = Date()
        startedAt = beginDate
        clock.begin(at: beginDate)
        watchdog.reset()
        routeLost = false
        routeSnapshot = nil
        // 先按偏好钉输入，再等蓝牙端口就绪（最多 0.8s），最后才播提示音起录。
        inputPreference?.applyPreferredInput()
        refreshInputPort()
        waitForHeadsetRoute()
        Self.log.info("起录 input=\(self.inputPortName ?? "none", privacy: .public)")

        NotificationCenter.default.post(name: .rbRecorderWillStart, object: nil)
        do {
            if chime.play(.start) {
                sleep(RBRecordingChime.startDuration + 0.05)
            }

            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44100.0,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64000,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]

            let newRecorder = try makeRecorder(fileURL, settings)
            newRecorder.isMeteringEnabled = true
            guard newRecorder.prepareToRecord(), newRecorder.record() else {
                throw NSError(
                    domain: "RBRecording",
                    code: -100,
                    userInfo: [NSLocalizedDescriptionKey: "录音器无法启动"]
                )
            }

            recorder = newRecorder
            currentLocalId = localId
            currentURL = fileURL
            elapsed = 0
            level = 0
            inputDB = -160
            isRecording = true
            isPaused = false
            alertMessage = nil
            startTimer()
        } catch {
            alertMessage = Self.startFailureMessage(error)
            sessionManager.endRecording()
            recorder = nil
            isRecording = false
            isPaused = false
            startedAt = nil
            currentLocalId = nil
            currentURL = nil
            clock.reset()
            try? fileManager.removeItem(at: fileURL)
            throw error
        }
    }

    /// 返回是否真的落了一条 finished（文件过小被丢弃时为 false）。
    @discardableResult
    func stop(reason: RBRecordingStopReason = .userStop) -> Bool {
        guard let activeRecorder = recorder else { return false }

        // 先取 captured，再取墙钟，然后才 stop() —— stop 之后 currentTime 会归零。
        let captured = activeRecorder.currentTime
        let now = Date()
        let activeWall = clock.activeWall(now: now)
        let localId = currentLocalId
        let url = currentURL
        let recordedAt = startedAt

        activeRecorder.stop()
        timer?.invalidate()
        timer = nil
        recorder = nil
        isRecording = false
        isPaused = false
        elapsed = clock.displaySeconds(now: now, captured: captured)
        level = 0
        inputDB = -160
        sessionManager.endRecording()
        routeLost = false
        // 停录提示音：麦克风已关，不会被录进去；会话由适配器延迟 0.45s 释放。
        if reason != .mediaServicesReset {
            chime.play(.stop)
        }

        currentURL = nil
        currentLocalId = nil
        startedAt = nil

        guard let url, let localId, let recordedAt else {
            onFinished?(nil, reason)
            return false
        }
        let fileSize = Self.fileSize(at: url)
        return publishFinished(
            localId: localId,
            url: url,
            recordedAt: recordedAt,
            captured: captured,
            activeWall: activeWall,
            fileSize: fileSize,
            reason: reason
        )
    }

    /// 暂停只停麦克风采集，不结束文件；计时冻结在暂停那一刻。
    func pause() {
        guard let activeRecorder = recorder, isRecording, !isPaused else { return }
        activeRecorder.pause()
        let now = Date()
        clock.pause(at: now)
        isPaused = true
        elapsed = clock.displaySeconds(now: now, captured: activeRecorder.currentTime)
        level = 0
        inputDB = -160
    }

    func resume() {
        guard let activeRecorder = recorder, isRecording, isPaused else { return }
        guard activeRecorder.record() else {
            _ = stop(reason: .userStop)
            alertMessage = "继续录音失败，已保存前段"
            return
        }
        clock.resume(at: Date())
        isPaused = false
    }

    /// 由界面消费完事件后调用，避免重复处理。
    func clearFinished() {
        finished = nil
    }

    // MARK: - 观察者

    private func registerObservers() {
        let center = NotificationCenter.default

        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                self?.handleInterruption(notification)
            }
        })

        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                self?.handleRouteChange(notification)
            }
        })

        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                self?.handleMediaServicesReset(notification)
            }
        })
    }

    private func handleInterruption(_ notification: Notification) {
        guard
            let info = notification.userInfo,
            let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: rawType)
        else { return }

        switch type {
        case .began:
            if isRecording {
                let saved = stop(reason: .interrupted)
                alertMessage = saved
                    ? RBRecordingLocalization.systemInterrupted
                    : RBRecordingLocalization.emptyRecordingDiscarded
            }
        case .ended:
            // 不自动续录，避免在用户无感知的情况下继续录音。
            break
        @unknown default:
            break
        }
    }

    /// 路由变化只负责「输入还在不在」。输出变化（插拔耳机）不能停录音。
    private func handleRouteChange(_ notification: Notification) {
        refreshInputPort()
        let reason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
            .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
        let outputs = sessionManager.currentRoute.outputs.map(\.portType.rawValue).joined(separator: ",")
        Self.log.info(
            "routeChange reason=\(reason?.rawValue.description ?? "?", privacy: .public) input=\(self.sessionManager.inputPortName ?? "none", privacy: .public) outputs=\(outputs, privacy: .public)"
        )

        guard sessionManager.isRecordingActive, isRecording else { return }

        let mapped: RouteReason
        switch reason {
        case .oldDeviceUnavailable:
            mapped = .oldDeviceUnavailable
        case .newDeviceAvailable:
            mapped = .newDeviceAvailable
        default:
            mapped = .other
        }

        applyRoute(currentRouteSnapshot(), reason: mapped)
    }

    // MARK: - 路由快照 / 判定

    /// 音频服务被系统重启：旧 AVAudioRecorder 已失效，不能走正常 stop()。
    private func handleMediaServicesReset(_ notification: Notification) {
        _ = notification
        guard isRecording || recorder != nil else { return }
        Self.log.error("mediaServicesWereReset：音频服务重启，保存前段")

        let url = currentURL
        let localId = currentLocalId
        let recordedAt = startedAt
        let activeWall = clock.activeWall(now: Date())

        // 不碰旧 recorder（它可能已经失效）。
        recorder = nil
        timer?.invalidate()
        timer = nil
        isRecording = false
        isPaused = false
        level = 0
        inputDB = -160
        routeLost = false
        clock.reset()
        // 释放 recordingCapture 租约、复位协调器 appliedPolicy、取消 0.45s 定时器，
        // 且不调用已失效的 setActive。
        sessionManager.resetAfterMediaServicesReset()

        currentURL = nil
        currentLocalId = nil
        startedAt = nil

        guard let url, let localId, let recordedAt else {
            onFinished?(nil, .mediaServicesReset)
            return
        }
        let fileSize = Self.fileSize(at: url)
        alertMessage = RBRecordingLocalization.mediaServicesReset
        if fileSize <= 1024 {
            try? fileManager.removeItem(at: url)
            onFinished?(nil, .mediaServicesReset)
            return
        }
        _ = publishFinished(
            localId: localId,
            url: url,
            recordedAt: recordedAt,
            captured: 0,
            activeWall: activeWall,
            fileSize: fileSize,
            reason: .mediaServicesReset
        )
    }

    // MARK: - 计时 / 看门狗

    private func startTimer() {
        timer?.invalidate()
        let newTimer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func tick() {
        guard isRecording, let recorder else { return }
        let now = Date()
        let captured = recorder.currentTime
        let fileSize = Self.fileSize(at: currentURL)

        if let issue = watchdog.tick(
            now: now.timeIntervalSinceReferenceDate,
            fileSize: fileSize,
            isPaused: isPaused,
            routeLost: routeLost
        ) {
            handleWatchdogIssue(issue)
            return
        }

        guard !isPaused else { return }

        elapsed = clock.displaySeconds(now: now, captured: captured)
        recorder.updateMeters()
        let power = recorder.averagePower(forChannel: 0)
        inputDB = power
        let normalized = max(0, min(1, (power + 55) / 55))
        level = level * 0.55 + CGFloat(normalized) * 0.45
    }

    private func handleWatchdogIssue(_ issue: CaptureWatchdog.Issue) {
        guard isRecording else { return }
        Self.log.error("看门狗命中 \(String(describing: issue), privacy: .public)")
        let reason: RBRecordingStopReason = issue == .inputRouteLost ? .routeLost : .watchdogStalled
        let saved = stop(reason: reason)
        switch issue {
        case .inputRouteLost:
            alertMessage = saved
                ? RBRecordingLocalization.routeLost
                : RBRecordingLocalization.emptyRecordingDiscarded
        case .stalled:
            alertMessage = saved
                ? RBRecordingLocalization.watchdogStalled
                : RBRecordingLocalization.emptyRecordingDiscarded
        }
    }

    // MARK: - 时长

    @discardableResult
    private func publishFinished(
        localId: UUID,
        url: URL,
        recordedAt: Date,
        captured: TimeInterval,
        activeWall: TimeInterval,
        fileSize: Int,
        reason: RBRecordingStopReason
    ) -> Bool {
        let resolution = resolveDuration(
            captured: captured,
            fileDuration: nil,
            activeWall: activeWall,
            fileSize: fileSize
        )
        guard let duration = resolution.duration else {
            Self.log.error("录音文件为空/过小，丢弃 size=\(fileSize, privacy: .public)")
            try? fileManager.removeItem(at: url)
            alertMessage = RBRecordingLocalization.emptyRecordingDiscarded
            onFinished?(nil, reason)
            return false
        }
        Self.log.info("时长临时值 source=\(String(describing: resolution), privacy: .public) duration=\(duration, privacy: .public) size=\(fileSize, privacy: .public)")
        let finished = FinishedRecording(
            localId: localId,
            fileURL: url,
            recordedAt: recordedAt,
            duration: duration
        )
        self.finished = finished
        correctDurationLater(localId: localId, url: url, provisional: duration)
        onFinished?(finished, reason)
        return true
    }

    private func correctDurationLater(localId: UUID, url: URL, provisional: TimeInterval) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let real = await Self.fileDuration(of: url)
            guard let real, real.isFinite, real > 0.05, real <= 24 * 60 * 60 else { return }
            guard abs(real - provisional) > 0.25 else { return }
            Self.log.info("时长校正 localId=\(localId.uuidString, privacy: .public) provisional=\(provisional, privacy: .public) real=\(real, privacy: .public)")
            self.onDurationCorrected?(localId, real)
        }
    }

    /// ≤1s 超时；超时/失败返回 nil，由调用方降级。
    nonisolated private static func fileDuration(of url: URL) async -> TimeInterval? {
        await withTaskGroup(of: TimeInterval?.self) { group in
            group.addTask {
                let asset = AVURLAsset(url: url)
                if let value = try? await asset.load(.duration) {
                    let seconds = CMTimeGetSeconds(value)
                    if seconds.isFinite, seconds > 0 { return seconds }
                }
                if let player = try? AVAudioPlayer(contentsOf: url) {
                    let seconds = player.duration
                    if seconds.isFinite, seconds > 0 { return seconds }
                }
                return nil
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private static func fileSize(at url: URL?) -> Int {
        guard let url,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else { return 0 }
        return size.intValue
    }

    private static func startFailureMessage(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return "开始录音失败：\(error.localizedDescription)"
    }

    // MARK: - 会话端口

    private func refreshInputPort() {
        sessionManager.refreshInputPort()
        inputPortName = sessionManager.inputPortName
        inputPortType = sessionManager.inputPortType
        inputDevice = RecordingInputDevice(portType: inputPortType, portName: inputPortName)
        inputLevelOffsetDB = inputPreference?.inputLevelOffsetDB ?? 0
    }

    /// 偏好开、有耳机、但当前端口还没切到耳机时，等系统把路由切过来。
    /// 上限 0.8s（16 × 50ms）；超时继续用当前端口录，绝不因为等不到耳机而起录失败。
    private func waitForHeadsetRoute() {
        guard let preference = inputPreference,
              preference.preferHeadsetInput,
              preference.hasHeadsetInput else { return }
        guard !RecordingInputDevice(portType: inputPortType, portName: inputPortName).isHeadset else { return }
        let interval: TimeInterval = 0.05
        let maxPolls = 16
        for _ in 0..<maxPolls {
            sleep(interval)
            refreshInputPort()
            if RecordingInputDevice(portType: inputPortType, portName: inputPortName).isHeadset {
                return
            }
        }
        Self.log.info("起录等待耳机端口超时，继续用当前输入")
    }

    // MARK: - 路由跟随

    func currentRouteSnapshot() -> RouteSnapshot {
        let available = inputPreference?.availableInputPorts ?? []
        guard let type = inputPortType else {
            return RouteSnapshot(current: nil, available: available)
        }
        let matched = available.first { port in
            InputSelection.sameType(port.portType, type.rawValue)
                && (inputPortName == nil || port.name == inputPortName)
        }
        let current = matched ?? InputPort(
            uid: "current:" + type.rawValue + ":" + (inputPortName ?? ""),
            portType: type.rawValue,
            name: inputPortName ?? ""
        )
        return RouteSnapshot(current: current, available: available)
    }

    /// 只选内置麦的兜底：绝不按偏好重选，避免又把刚掉线的耳机选回来。
    func fallbackToBuiltIn() {
        inputPreference?.applyBuiltInInput()
        refreshInputPort()
    }

    func applyRoute(_ snapshot: RouteSnapshot, reason: RouteReason, sinceStart: TimeInterval? = nil) {
        refreshInputPort()
        let elapsed = sinceStart ?? startedAt.map { Date().timeIntervalSince($0) } ?? 0
        let action = Self.decideRoute(
            snapshot,
            reason: reason,
            previous: routeSnapshot,
            preferHeadset: inputPreference?.preferHeadsetInput ?? false,
            sinceStart: elapsed,
            isRecording: isRecording
        )
        routeSnapshot = snapshot

        switch action {
        case .none:
            routeLost = false
        case .reapplyPreference:
            Self.log.info("route change: reapply headset preference")
            inputPreference?.applyPreferredInput()
            refreshInputPort()
            routeLost = false
        case .fallbackToBuiltIn:
            Self.log.info("route change: fallback to builtIn")
            fallbackToBuiltIn()
            if currentRouteSnapshot().current == nil {
                scheduleRouteLossConfirm(reason: reason)
            }
        case .confirmStop:
            scheduleRouteLossConfirm(reason: reason)
        }
    }

    static func decideRoute(
        _ snapshot: RouteSnapshot,
        reason: RouteReason,
        previous: RouteSnapshot?,
        preferHeadset: Bool,
        sinceStart: TimeInterval,
        isRecording: Bool
    ) -> RouteAction {
        if sinceStart < 0.5 { return .none }
        guard isRecording else { return .none }

        let current = snapshot.current
        let available = snapshot.available

        if let current, !available.contains(where: { $0.uid == current.uid }) {
            return .fallbackToBuiltIn
        }
        if current == nil {
            return available.isEmpty ? .confirmStop : .fallbackToBuiltIn
        }
        if reason == .oldDeviceUnavailable, current?.isBuiltIn == true {
            return .fallbackToBuiltIn
        }
        if preferHeadset,
           available.contains(where: { $0.isHeadset }),
           current?.isHeadset != true,
           reason == .newDeviceAvailable || previous?.available.contains(where: { $0.isHeadset }) != true {
            return .reapplyPreference
        }
        return .none
    }

    /// 0.3s 复查：切换路由的瞬间经常先报空，立刻停会误杀。绑定本轮 localId。
    private func scheduleRouteLossConfirm(reason: RouteReason) {
        guard let capturedLocalId = currentLocalId else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            Task { @MainActor in
                guard let self, self.isRecording, self.sessionManager.isRecordingActive else { return }
                guard self.currentLocalId == capturedLocalId else { return }
                let fresh = self.currentRouteSnapshot()
                let action = Self.decideRoute(
                    fresh,
                    reason: reason,
                    previous: self.routeSnapshot,
                    preferHeadset: self.inputPreference?.preferHeadsetInput ?? false,
                    sinceStart: 1,
                    isRecording: true
                )
                guard action == .confirmStop || fresh.current == nil else { return }
                self.routeLost = true
                let saved = self.stop(reason: .routeLost)
                self.alertMessage = saved
                    ? RBRecordingLocalization.routeLost
                    : RBRecordingLocalization.emptyRecordingDiscarded
            }
        }
    }
}

extension Notification.Name {
    /// 起录前广播，让所有本机播放器先停播并释放会话。
    static let rbRecorderWillStart = Notification.Name("rb.recorder.willStart")
}
