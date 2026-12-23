import Combine
import Foundation

@MainActor
protocol WatchRecorderControlling: AnyObject {
    var isRecording: Bool { get }
    func requestPermission() async -> Bool
    func start(fileURL: URL) throws
    func stop() throws
}

@MainActor
protocol WatchFileTransferring: AnyObject {
    var outstandingLocalIds: Set<String> { get }
    func activate()
    func enqueue(fileURL: URL, metadata: WatchAudioMetadata) throws
}

enum WatchDeletionError: Error, Equatable {
    case unsafeConfirmationRequired
    case originalChanged
}

/// 仅管理 Watch 原件与私有同步状态；不触碰 iPhone 的 Mac 上传设置。
@MainActor
final class WatchRecordingStore: ObservableObject {
    @Published private(set) var manifest: WatchManifest
    @Published private(set) var lastError: String?
    @Published private(set) var isRecorderRunning = false
    @Published private(set) var isFinalizing = false
    @Published private(set) var connectivityActivated = false
    /// 打断后自动续录的状态（方案 43 §6-M2）；首屏那一行状态只看它。
    @Published private(set) var autoResumeStatus: WatchAutoResumeStatus = .idle
    private(set) var autoResumeStatusChangedAt: Date?
    /// 用户最后一次自己停止录音的时间（界面按钮 / 撤销胶囊 / 意图）。打断续录靠它让路。
    @Published private(set) var lastUserStopAt: Date?

    let manifestStore: WatchManifestStore
    private let recorder: WatchRecorderControlling
    private let transfer: WatchFileTransferring
    private let durationInspector: (URL) throws -> TimeInterval
    private let haptic: (Bool) -> Void
    private let now: () -> Date
    private let appVersion: String
    private var manifestWritable = true
    private var isStarting = false
    private var retryTasks: [String: Task<Void, Never>] = [:]

    /// 表盘复杂功能的快照发布（方案 43 §6 M1）。默认写 App Group；
    /// 单测可换成空闭包，断言它既不影响 manifest 落盘、也不读真实容器。
    var complicationPublisher: (WatchManifest, Date) -> Void = { manifest, now in
        WatchComplicationBridge.publish(manifest: manifest, now: now)
    }

    /// 供故障注入测试确认退避不是只写时间而没有后续调度。
    var scheduledRetryLocalIds: Set<String> { Set(retryTasks.keys) }

    var recordings: [WatchRecording] {
        manifest.recordings.sorted { $0.recordedAt > $1.recordedAt }
    }

    var activeRecording: WatchActiveRecording? { manifest.activeRecording }

    var storageBytes: Int64 {
        manifest.recordings.reduce(Int64(0)) { $0 + $1.fileSize }
    }

    init(
        manifestStore: WatchManifestStore = .defaultStore(),
        recorder: WatchRecorderControlling,
        transfer: WatchFileTransferring,
        appVersion: String = "0.1",
        durationInspector: @escaping (URL) throws -> TimeInterval,
        haptic: @escaping (Bool) -> Void = { _ in },
        now: @escaping () -> Date = Date.init
    ) {
        self.manifestStore = manifestStore
        self.recorder = recorder
        self.transfer = transfer
        self.appVersion = appVersion
        self.durationInspector = durationInspector
        self.haptic = haptic
        self.now = now
        do {
            self.manifest = try manifestStore.load()
        } catch {
            self.manifest = WatchManifest()
            self.manifestWritable = false
            self.lastError = "manifest_load_failed"
        }
        self.isRecorderRunning = recorder.isRecording
        recover()
    }

    func activate() {
        transfer.activate()
    }

    func connectivityDidActivate() {
        connectivityActivated = true
        reconcileTransfers()
        queueEligible()
    }

    func reachabilityDidChange() {
        reconcileTransfers()
        queueEligible()
    }

    func connectivityDidFail() {
        connectivityActivated = false
        lastError = "watchconnectivity_activation_failed"
    }

    /// 返回这一段是否真的开始了。打断续录的重试循环靠返回值决定要不要再来一次；
    /// `announceHaptic = false` 供续录链路自己播「续上/重试」触觉，避免与 `.success/.failure` 叠两次。
    @discardableResult
    func start(
        localId: UUID = UUID(),
        conversationId: UUID = UUID(),
        announceHaptic: Bool = true
    ) async -> Bool {
        guard manifestWritable else {
            lastError = "manifest_load_failed"
            if announceHaptic { haptic(false) }
            return false
        }
        guard !isStarting, !isFinalizing, !isRecorderRunning, manifest.activeRecording == nil else { return false }
        isStarting = true
        defer { isStarting = false }
        guard await recorder.requestPermission() else {
            lastError = "microphone_permission_denied"
            if announceHaptic { haptic(false) }
            return false
        }
        guard !isRecorderRunning, manifest.activeRecording == nil else { return false }
        let id = localId.uuidString.lowercased()
        let fileName = "\(id).m4a"
        let active = WatchActiveRecording(
            localId: id,
            conversationId: conversationId.uuidString.lowercased(),
            recordedAt: now(),
            fileName: fileName
        )
        var candidate = manifest
        candidate.activeRecording = active
        do {
            try commit(candidate)
        } catch {
            lastError = "manifest_write_failed"
            if announceHaptic { haptic(false) }
            return false
        }
        do {
            try recorder.start(fileURL: fileURL(for: active))
            isRecorderRunning = true
            lastError = nil
            autoResumeStatus = .idle
            autoResumeStatusChangedAt = nil
            if announceHaptic { haptic(true) }
            return true
        } catch {
            isRecorderRunning = false
            var cleanup = manifest
            cleanup.activeRecording = nil
            do {
                try commit(cleanup)
                lastError = "recorder_start_failed"
            } catch {
                lastError = "recorder_start_and_manifest_failed"
            }
            if announceHaptic { haptic(false) }
            return false
        }
    }

    /// 用户自己按的停止（界面按钮 / 意图）：先记下时间，打断续录在 15 秒内不得把录音接回去。
    func stop() {
        lastUserStopAt = now()
        resetAutoResumeStatus()
        finishActive(interrupted: false)
    }

    /// 「打开即录」的 3 秒撤销：停止并丢弃当前这一段，不留文件、不入队、不动已有历史录音。
    /// 与 `stop()` 的差别全在最后一步——不生成 `WatchRecording`、不写 manifest 历史、不触发上传。
    /// 返回是否真的丢弃了一段。
    @discardableResult
    func discardActiveRecording() -> Bool {
        lastUserStopAt = now()
        resetAutoResumeStatus()
        guard !isFinalizing, let active = manifest.activeRecording else { return false }
        isFinalizing = true
        defer { isFinalizing = false }
        var stopFailed = false
        do {
            try recorder.stop()
        } catch {
            stopFailed = true
        }
        isRecorderRunning = false
        // 先删音频再落 manifest：即使 manifest 写失败，也只会留下一条指向已删文件的
        // `recording_file_missing` 永久失败记录，绝不会把"撤销掉的这一段"排队上传。
        let url = fileURL(for: active)
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
        var candidate = manifest
        candidate.activeRecording = nil
        candidate.recordings.removeAll { $0.localId == active.localId }
        do {
            try commit(candidate)
            lastError = stopFailed ? "recorder_stop_failed" : nil
            haptic(!stopFailed)
            return true
        } catch {
            lastError = "manifest_write_failed"
            haptic(false)
            return false
        }
    }

    func handleInterruption() {
        guard isRecorderRunning, manifest.activeRecording != nil else { return }
        finishActive(interrupted: true)
    }

    /// 打断续录的状态由 `WatchAutoResumeRunner` 写；界面上那一行只读它。
    func setAutoResumeStatus(_ status: WatchAutoResumeStatus) {
        guard autoResumeStatus != status else { return }
        autoResumeStatus = status
        autoResumeStatusChangedAt = now()
    }

    private func resetAutoResumeStatus() {
        autoResumeStatus = .idle
        autoResumeStatusChangedAt = nil
    }

    func handleRecordingEnded() {
        // AVAudioRecorder 自己结束时不在这里重启；若仍报告 recording 则交给显式停止。
        guard !recorder.isRecording else { return }
        finishActive(interrupted: true)
    }

    private func finishActive(interrupted: Bool) {
        guard !isFinalizing, let active = manifest.activeRecording else { return }
        isFinalizing = true
        defer { isFinalizing = false }
        var finalizing = manifest
        finalizing.activeRecording?.phase = .finalizing
        do {
            try commit(finalizing)
        } catch {
            // 即使 finalizing 标记写失败也先关闭硬件，不声称仍在录音。
            lastError = "manifest_write_failed"
        }
        do {
            try recorder.stop()
        } catch {
            lastError = "recorder_stop_failed"
        }
        isRecorderRunning = false
        let record = inspect(
            active: active,
            preferredState: interrupted ? .interrupted : .pendingSync
        )
        var candidate = manifest
        candidate.activeRecording = nil
        candidate.recordings.removeAll { $0.localId == active.localId }
        candidate.recordings.append(record)
        do {
            try commit(candidate)
            if record.state != .syncFailed { lastError = nil }
            haptic(record.state != .syncFailed)
        } catch {
            lastError = "manifest_write_failed"
            haptic(false)
        }
        queueEligible()
    }

    /// 恢复 active、finalizing 以及 manifest 丢失后仍存在的 uuid.m4a；永不自动续录。
    func recover() {
        guard !isRecorderRunning, !isFinalizing else { return }
        var candidate = manifest
        var changed = false
        if let active = candidate.activeRecording {
            let record = inspect(active: active, preferredState: .pendingSync)
            candidate.recordings.removeAll { $0.localId == active.localId }
            candidate.recordings.append(record)
            candidate.activeRecording = nil
            changed = true
        }
        let known = Set(candidate.recordings.map(\.fileName))
        if let names = try? FileManager.default.contentsOfDirectory(atPath: manifestStore.recordingsDirectory.path) {
            for name in names.sorted() where !known.contains(name) {
                guard name.hasSuffix(".m4a"),
                      let uuid = UUID(uuidString: String(name.dropLast(4))),
                      name == "\(uuid.uuidString.lowercased()).m4a" else { continue }
                let id = uuid.uuidString.lowercased()
                let url = manifestStore.recordingsDirectory.appendingPathComponent(name)
                let values = try? url.resourceValues(forKeys: [.creationDateKey])
                let active = WatchActiveRecording(
                    localId: id,
                    conversationId: UUID().uuidString.lowercased(),
                    recordedAt: values?.creationDate ?? now(),
                    fileName: name
                )
                candidate.recordings.append(inspect(active: active, preferredState: .pendingSync))
                changed = true
            }
        }
        if changed {
            do { try commit(candidate) } catch { lastError = "manifest_write_failed" }
        }
        reconcileTransfers()
        for record in manifest.recordings where record.state == .syncFailed && !record.failureIsPermanent {
            scheduleRetry(localId: record.localId)
        }
    }

    private func inspect(active: WatchActiveRecording, preferredState: WatchRecordingState) -> WatchRecording {
        let url = fileURL(for: active)
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let duration = (try? durationInspector(url)) ?? 0
        let digest = (try? WatchAudioDigest.sha256(fileURL: url)) ?? ""
        let durationMs = duration > 0 ? Int((duration * 1000).rounded()) : 0
        let valid = size > 0 && durationMs > 200 && durationMs <= WatchAudioMetadata.maximumDurationMs && !digest.isEmpty
        return WatchRecording(
            localId: active.localId,
            conversationId: active.conversationId,
            recordedAt: active.recordedAt,
            fileName: active.fileName,
            fileSize: size,
            durationMs: durationMs,
            sha256: digest,
            state: valid ? preferredState : .syncFailed,
            retryAttempt: 0,
            nextRetryAt: nil,
            lastError: valid ? nil : (size == 0 ? "recording_file_missing" : "invalid_audio"),
            failureIsPermanent: !valid
        )
    }

    func reconcileTransfers() {
        let outstanding = transfer.outstandingLocalIds
        var candidate = manifest
        var changed = false
        for index in candidate.recordings.indices {
            let record = candidate.recordings[index]
            if record.state == .queued && !outstanding.contains(record.localId) {
                candidate.recordings[index].state = .pendingSync
                changed = true
            }
        }
        if changed {
            do { try commit(candidate) } catch { lastError = "manifest_write_failed" }
        }
    }

    func queueEligible() {
        guard connectivityActivated, !isRecorderRunning, !isFinalizing else { return }
        let outstanding = transfer.outstandingLocalIds
        let current = now()
        for record in recordings {
            let eligible: Bool
            switch record.state {
            case .pendingSync, .interrupted:
                eligible = true
            case .queued:
                eligible = !outstanding.contains(record.localId)
            case .syncFailed:
                eligible = !record.failureIsPermanent && (record.nextRetryAt.map { $0 <= current } ?? true)
            case .recording, .finalizing, .storedOnPhone:
                eligible = false
            }
            guard eligible, !outstanding.contains(record.localId) else { continue }
            enqueue(record)
        }
    }

    private func enqueue(_ record: WatchRecording) {
        do {
            let metadata = try record.metadata(appVersion: appVersion)
            try transfer.enqueue(fileURL: manifestStore.recordingsDirectory.appendingPathComponent(record.fileName), metadata: metadata)
            update(record.localId) { value in
                value.state = .queued
                value.lastError = nil
            }
        } catch {
            markTransientFailure(localId: record.localId, reason: "transfer_enqueue_failed")
        }
    }

    func applyAck(_ ack: WatchAudioAck) {
        guard let record = manifest.recordings.first(where: { $0.localId == ack.localId }),
              record.sha256 == ack.sha256 else { return }
        // stored 是安全删除依据；迟到的 retry/rejected 不得把已确认原件降级。
        if record.state == .storedOnPhone, ack.result != .stored { return }
        switch ack.result {
        case .stored:
            retryTasks[record.localId]?.cancel()
            retryTasks.removeValue(forKey: record.localId)
            update(record.localId) { value in
                value.state = .storedOnPhone
                value.nextRetryAt = nil
                value.lastError = nil
                value.failureIsPermanent = false
            }
        case .retryLater:
            markTransientFailure(localId: record.localId, reason: ack.reason ?? "retry_later")
        case .rejected:
            retryTasks[record.localId]?.cancel()
            retryTasks.removeValue(forKey: record.localId)
            update(record.localId) { value in
                value.state = .syncFailed
                value.nextRetryAt = nil
                value.lastError = ack.reason ?? "rejected"
                value.failureIsPermanent = true
            }
        }
    }

    func markTransientFailure(localId: String, reason: String) {
        guard let record = manifest.recordings.first(where: { $0.localId == localId }),
              record.state != .storedOnPhone, !record.failureIsPermanent else { return }
        update(localId) { value in
            value.retryAttempt += 1
            let exponent = min(value.retryAttempt, 8)
            value.nextRetryAt = now().addingTimeInterval(min(300, pow(2.0, Double(exponent))))
            value.state = .syncFailed
            value.lastError = reason
            value.failureIsPermanent = false
        }
        scheduleRetry(localId: localId)
    }

    private func scheduleRetry(localId: String) {
        retryTasks[localId]?.cancel()
        retryTasks.removeValue(forKey: localId)
        guard let record = manifest.recordings.first(where: { $0.localId == localId }),
              record.state == .syncFailed, !record.failureIsPermanent else { return }
        let delay = max(0, record.nextRetryAt?.timeIntervalSince(now()) ?? 0)
        retryTasks[localId] = Task { @MainActor [weak self] in
            if delay > 0 {
                do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
            }
            guard !Task.isCancelled, let self else { return }
            self.retryTasks.removeValue(forKey: localId)
            if let next = self.manifest.recordings.first(where: { $0.localId == localId })?.nextRetryAt,
               next > self.now() {
                self.scheduleRetry(localId: localId)
            } else {
                self.queueEligible()
            }
        }
    }

    func manualRetry(localId: String) {
        guard let record = manifest.recordings.first(where: { $0.localId == localId }),
              record.state == .syncFailed, !record.failureIsPermanent else { return }
        retryTasks[localId]?.cancel()
        retryTasks.removeValue(forKey: localId)
        update(localId) { value in
            value.state = .pendingSync
            value.nextRetryAt = nil
            value.lastError = nil
        }
        queueEligible()
    }

    private func update(_ localId: String, mutation: (inout WatchRecording) -> Void) {
        guard let index = manifest.recordings.firstIndex(where: { $0.localId == localId }) else { return }
        var candidate = manifest
        mutation(&candidate.recordings[index])
        do { try commit(candidate) } catch { lastError = "manifest_write_failed" }
    }

    private func commit(_ candidate: WatchManifest) throws {
        guard manifestWritable else { throw WatchProtocolError(code: "manifest_load_failed") }
        try manifestStore.save(candidate)
        manifest = candidate
        // 每次真落盘后顺手刷新表盘快照：起录 / 停止 / 同步状态都在这里，不用另加调用点。
        // 发布失败（没有 App Group）不影响本方法的成功语义。
        complicationPublisher(candidate, now())
    }

    /// 打开 App、从后台回到前台时补一次快照：manifest 没变化时 `commit` 不会跑，
    /// 但表盘可能因为系统清理容器或跨天而停在旧数据上。
    func refreshComplicationSnapshot() {
        complicationPublisher(manifest, now())
    }

    func deletionNeedsUnsafeConfirmation(_ record: WatchRecording) -> Bool {
        guard record.state == .storedOnPhone else { return true }
        let url = manifestStore.recordingsDirectory.appendingPathComponent(record.fileName)
        return (try? WatchAudioDigest.sha256(fileURL: url)) != record.sha256
    }

    func delete(localId: String, confirmUnsafe: Bool) throws {
        guard let record = manifest.recordings.first(where: { $0.localId == localId }) else { return }
        retryTasks[localId]?.cancel()
        retryTasks.removeValue(forKey: localId)
        if deletionNeedsUnsafeConfirmation(record) {
            guard confirmUnsafe else { throw WatchDeletionError.unsafeConfirmationRequired }
            if record.state == .storedOnPhone, !confirmUnsafe {
                throw WatchDeletionError.originalChanged
            }
        }
        let url = manifestStore.recordingsDirectory.appendingPathComponent(record.fileName)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        var candidate = manifest
        candidate.recordings.removeAll { $0.localId == localId }
        try commit(candidate)
    }

    /// 设置页「删除已同步原件」：只删 `storedOnPhone` 且摘要校验仍一致的段。
    /// 有原件的、等待同步的、摘要对不上的一律不动（红线：原件是唯一不可再生数据）。
    /// - Returns: 真删掉几条，界面直接显示这个数。
    @discardableResult
    func deleteSyncedOriginals() -> Int {
        var removed = 0
        for record in manifest.recordings where record.state == .storedOnPhone {
            // 摘要变了说明原件被动过，不能当"已同步"删。
            guard !deletionNeedsUnsafeConfirmation(record) else { continue }
            do {
                try delete(localId: record.localId, confirmUnsafe: false)
                removed += 1
            } catch {
                lastError = "delete_failed"
            }
        }
        return removed
    }

    /// 这一段的本地文件（「听最后一条」要播它）。文件不在磁盘上返回 nil。
    func localFileURL(for record: WatchRecording) -> URL? {
        let url = manifestStore.recordingsDirectory.appendingPathComponent(record.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func fileURL(for active: WatchActiveRecording) -> URL {
        manifestStore.recordingsDirectory.appendingPathComponent(active.fileName)
    }
}

/// 「打开即录」（方案 43 §6-S2）的判定：纯函数，不依赖 AVFoundation，可被 iOS 单测目标直接验证。
enum WatchAutoStartPolicy {
    /// 权限被拒后不反复自动起录，避免每次抬手都撞一次系统询问。
    static let permissionDeniedErrorCode = "microphone_permission_denied"
    /// 刚点过「停止录音」意图的这段时间内，打开 App 不得自动起录。
    static let stopIntentSuppression: TimeInterval = 15

    /// 只有"没在录、没有未完成的段、权限没被拒、刚没点过停止"四件事同时成立才自动起录。
    static func shouldAutoStart(
        isRecorderRunning: Bool,
        isFinalizing: Bool,
        hasActiveRecording: Bool,
        lastError: String?,
        lastStopIntentAt: Date?,
        now: Date
    ) -> Bool {
        guard !isRecorderRunning, !isFinalizing, !hasActiveRecording else { return false }
        guard lastError != permissionDeniedErrorCode else { return false }
        guard !isWithinStopSuppression(lastStopIntentAt, now: now) else { return false }
        return true
    }

    /// 「刚点过停止」的判定。打开即录（S2）与打断续录（M2）共用这一套口径，
    /// 不各写一份 15 秒窗口，避免以后只改了一处。
    static func isWithinStopSuppression(_ stoppedAt: Date?, now: Date) -> Bool {
        guard let stoppedAt else { return false }
        return now.timeIntervalSince(stoppedAt) < stopIntentSuppression
    }
}

/// 「3 秒撤销」窗口：同属纯计算，便于单测。
enum WatchUndoWindow {
    static let seconds: TimeInterval = 3

    /// 从自动起录那一刻起算，3 秒内窗口开着（时钟还没推进的同一瞬间也算开着）。
    static func isOpen(openedAt: Date, now: Date) -> Bool {
        now < openedAt.addingTimeInterval(seconds)
    }

    /// 胶囊上显示的剩余秒数：3 → 2 → 1，归零即关闭。
    static func remainingSeconds(openedAt: Date, now: Date) -> Int {
        let remaining = openedAt.addingTimeInterval(seconds).timeIntervalSince(now)
        return max(0, Int(remaining.rounded(.up)))
    }
}

/// 打断后自动续录的状态；首屏那一行 `watch-auto-resume-status` 只读它。
enum WatchAutoResumeStatus: Equatable {
    case idle
    case resuming
    case resumed
    case reminder

    /// 界面文案；`idle` 不显示那一行。
    var displayText: String? {
        switch self {
        case .idle: return nil
        case .resuming: return "正在续录…"
        case .resumed: return "已自动续录"
        case .reminder: return "被打断，点一下继续"
        }
    }
}

/// 打断续录的一次决定。抽成枚举是为了让"为什么没续"在单测里可断言，而不是只看一个 Bool。
enum WatchAutoResumeDecision: Equatable {
    /// 系统说可以续、且没人拦：进入「续录中」并按退避重试。
    case resume
    /// `.ended` 没带 shouldResume：系统层面就不该续，直接提醒。
    case notRequested
    /// 电量低于阈值：不自动续（省电是硬约束），直接提醒。
    case lowBattery
    /// 用户刚点过停止（界面按钮或 `rb.watch.lastStopIntentAt`）：静默让路，不提醒。
    case stoppedByUser
    /// 已经有人在录（用户手动 / 意图）：不抢。
    case alreadyRecording
    /// 权限被拒：不反复撞系统询问，也不提醒。
    case permissionDenied
}

/// 打断后自动续录（方案 43 §6-M2）的全部判定：纯函数，不依赖 AVFoundation / WatchKit，iOS 单测目标可直接验。
enum WatchAutoResumePolicy {
    /// 退避序列：3s → 10s → 30s，共三次；第 4 次没有延迟，即"放弃并提醒"。
    static let retryBackoff: [TimeInterval] = [3, 10, 30]
    /// 低于这个电量不自动续录。
    static let minimumBatteryLevel: Double = 0.15
    /// 打断开始后一直没等到 `.ended` 的兜底：一分钟没在录就提醒，不让用户以为还在录。
    static let reminderFallbackDelay: TimeInterval = 60
    /// 「已自动续录」只在首屏留 5 秒。
    static let resumedBannerLifetime: TimeInterval = 5
    static let reminderTitle = "录音被打断了，点一下继续"
    static let reminderBody = "打断结束后自动续录没成功。点这条通知回到录音豆，再点一下开始。"

    /// 电量门：不知道电量（watchOS 返回 -1）时按"够电"处理，不能因为读不到就永远不续。
    static func batteryAllowsResume(_ level: Double?) -> Bool {
        guard let level, level >= 0 else { return true }
        return level >= minimumBatteryLevel
    }

    /// 第 `attempt` 次重试该等多久；nil 表示不该再有下一次（该提醒了）。
    static func retryDelay(forAttempt attempt: Int) -> TimeInterval? {
        guard attempt >= 1, attempt <= retryBackoff.count else { return nil }
        return retryBackoff[attempt - 1]
    }

    static func shouldAutoResume(
        interruptionCanResume: Bool,
        autoResumeEnabled: Bool = true,
        isRecorderRunning: Bool,
        isFinalizing: Bool,
        hasActiveRecording: Bool,
        lastError: String?,
        lastStopIntentAt: Date?,
        lastUserStopAt: Date?,
        batteryLevel: Double?,
        now: Date
    ) -> WatchAutoResumeDecision {
        // 设置页「自动续录」关掉时，打断只收尾、不续（方案 46 §1 屏 9）。
        guard autoResumeEnabled else { return .notRequested }
        guard interruptionCanResume else { return .notRequested }
        guard !isRecorderRunning, !isFinalizing, !hasActiveRecording else { return .alreadyRecording }
        guard lastError != WatchAutoStartPolicy.permissionDeniedErrorCode else { return .permissionDenied }
        guard !WatchAutoStartPolicy.isWithinStopSuppression(lastStopIntentAt, now: now),
              !WatchAutoStartPolicy.isWithinStopSuppression(lastUserStopAt, now: now) else {
            return .stoppedByUser
        }
        guard batteryAllowsResume(batteryLevel) else { return .lowBattery }
        return .resume
    }

    /// 「已自动续录」是否还在展示期内。
    static func resumedBannerIsVisible(changedAt: Date?, now: Date) -> Bool {
        guard let changedAt else { return false }
        return now.timeIntervalSince(changedAt) < resumedBannerLifetime
    }
}

/// 续录链路的触觉种类。Shared 层不引 WatchKit，由 Watch 端映射成 `WKHapticType`。
enum WatchAutoResumeHaptic: Equatable {
    case click
    case retry
}

/// 打断 → 收尾 → 自动续录 → 退避重试 → 提醒。判定全在 `WatchAutoResumePolicy`，
/// 触觉 / 通知 / 电量 / 时钟 / 等待都是注入的，所以 iOS 单测能整条链路跑（方案 43 §6-M2）。
@MainActor
final class WatchAutoResumeRunner {
    private let store: WatchRecordingStore
    private let haptic: (WatchAutoResumeHaptic) -> Void
    private let remindUser: () -> Void
    private let batteryLevel: () -> Double?
    private let lastStopIntentAt: () -> Date?
    /// 设置页的「自动续录」开关（默认开）。关掉时打断只收尾、不重试、不提醒。
    private let isAutoResumeEnabled: () -> Bool
    private let sleep: @MainActor (TimeInterval) async -> Void
    private let now: () -> Date
    private var retryTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?

    /// 仅供测试等待当前重试序列 / 兜底计时结束。
    var pendingRetryTask: Task<Void, Never>? { retryTask }
    var pendingWatchdogTask: Task<Void, Never>? { watchdogTask }

    init(
        store: WatchRecordingStore,
        haptic: @escaping (WatchAutoResumeHaptic) -> Void = { _ in },
        remindUser: @escaping () -> Void = {},
        batteryLevel: @escaping () -> Double? = { nil },
        lastStopIntentAt: @escaping () -> Date? = { nil },
        isAutoResumeEnabled: @escaping () -> Bool = { true },
        sleep: @escaping @MainActor (TimeInterval) async -> Void = { delay in
            guard delay > 0 else { return }
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        },
        now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.haptic = haptic
        self.remindUser = remindUser
        self.batteryLevel = batteryLevel
        self.lastStopIntentAt = lastStopIntentAt
        self.isAutoResumeEnabled = isAutoResumeEnabled
        self.sleep = sleep
        self.now = now
    }

    /// `.began`：当前段正常收尾并记成「被打断」（不是人工停止），然后等系统说能不能续。
    /// 一分钟后如果系统根本没发 `.ended`，兜底提醒一次，别让用户以为还在录。
    func interruptionBegan() {
        cancelPending()
        guard store.isRecorderRunning || store.activeRecording != nil else { return }
        store.handleInterruption()
        store.setAutoResumeStatus(.idle)
        scheduleReminderFallback()
    }

    /// `.ended`：`shouldResume` 才自动续；系统说不该续或电量不够就直接进提醒态。
    func interruptionEnded(shouldResume: Bool) {
        cancelPending()
        let decision = WatchAutoResumePolicy.shouldAutoResume(
            interruptionCanResume: shouldResume,
            autoResumeEnabled: isAutoResumeEnabled(),
            isRecorderRunning: store.isRecorderRunning,
            isFinalizing: store.isFinalizing,
            hasActiveRecording: store.activeRecording != nil,
            lastError: store.lastError,
            lastStopIntentAt: lastStopIntentAt(),
            lastUserStopAt: store.lastUserStopAt,
            batteryLevel: batteryLevel(),
            now: now()
        )
        switch decision {
        case .resume:
            startRetries()
        case .notRequested, .lowBattery:
            remind()
        case .alreadyRecording, .stoppedByUser, .permissionDenied:
            store.setAutoResumeStatus(.idle)
        }
    }

    private func startRetries() {
        let stopBaseline = store.lastUserStopAt
        store.setAutoResumeStatus(.resuming)
        retryTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            var attempt = 0
            while !Task.isCancelled {
                attempt += 1
                guard let delay = WatchAutoResumePolicy.retryDelay(forAttempt: attempt) else { break }
                await self.sleep(delay)
                if Task.isCancelled { return }
                if self.store.isRecorderRunning {
                    // 用户手动或意图已经把它续上了，不抢。
                    self.store.setAutoResumeStatus(.idle)
                    return
                }
                if self.userStoppedSince(stopBaseline) {
                    // 用户点了停止（含 rb.watch.lastStopIntentAt）：让路，不提醒。
                    self.store.setAutoResumeStatus(.idle)
                    return
                }
                let started = await self.store.start(announceHaptic: false)
                if started, self.store.isRecorderRunning {
                    self.haptic(.click)
                    self.store.setAutoResumeStatus(.resumed)
                    return
                }
                self.haptic(.retry)
            }
            guard !Task.isCancelled else { return }
            self.remind()
        }
    }

    private func scheduleReminderFallback() {
        let stopBaseline = store.lastUserStopAt
        watchdogTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            await self.sleep(WatchAutoResumePolicy.reminderFallbackDelay)
            guard !Task.isCancelled else { return }
            guard !self.store.isRecorderRunning, self.store.autoResumeStatus == .idle else { return }
            guard !self.userStoppedSince(stopBaseline) else { return }
            self.remind()
        }
    }

    private func remind() {
        retryTask = nil
        guard store.autoResumeStatus != .reminder else { return }
        store.setAutoResumeStatus(.reminder)
        remindUser()
    }

    private func cancelPending() {
        retryTask?.cancel()
        retryTask = nil
        watchdogTask?.cancel()
        watchdogTask = nil
    }

    /// 打断开始之后用户又点过一次停止（界面按钮会写 `lastUserStopAt`，意图会写 `lastStopIntentAt`）。
    private func userStoppedSince(_ baseline: Date?) -> Bool {
        guard let stoppedAt = store.lastUserStopAt else { return false }
        guard let baseline else { return true }
        return stoppedAt > baseline
    }
}
