//
//  RecordingStore.swift
//  Conduit
//
// 录音本地索引 + 文件 + 上传队列衔接。索引写在 Documents/index.json（原子写），
// 音频在 Documents/recordings/；上传交给 BackgroundUploader。
// Phase 0 最小核心：不提供完整 25 屏功能，但保留旧 App 的索引/队列语义与
// 「本地音频绝不因瞬时或永久上传失败被删除」的约束。
//

import AVFoundation
import Combine
import Foundation

/// 队列侧健康提示，控制器据此区分未登录/需重新登录/代理不可用/离线。
struct RBRecordingQueueHealth: Equatable {
    var hasNeedsLogin: Bool
    var proxyUnavailable: Bool
    var networkUnavailable: Bool

    static let clean = RBRecordingQueueHealth(hasNeedsLogin: false, proxyUnavailable: false, networkUnavailable: false)
}

@MainActor
final class RecordingStore: ObservableObject {
    @Published private(set) var recordings: [Recording] = []
    @Published private(set) var pendingCount: Int = 0
    /// 上传失败、队列变化时回调（控制器据此刷新 pendingCount/health）。
    var onChange: (@MainActor () -> Void)?

    /// 刚失败过的录音先冷却一会儿再自动补投。
    private static let failureCooldown: TimeInterval = 60
    /// 本机音频没写完（刚建文件就被杀 / 缺 moov atom）时的错误文案。
    static let incompleteAudioMessage = "音频文件不完整（未收尾），可删除后重录/尝试导出"
    nonisolated static let incompleteAudioBytesThreshold = 1024
    nonisolated static let incompleteAudioDurationThreshold: TimeInterval = 0.2

    private let fileManager: FileManager
    private let documents: URL
    private let directory: URL
    private let indexFile: URL
    private let indexWriter: RecordingIndexWriting
    private let uploader: BackgroundUploader
    private let credentials: () -> UploadCredentials?
    private var watchImporter: WatchInboxImporter?
    private var lastFailedAt: [UUID: Date] = [:]
    private var needsLoginIds: Set<UUID> = []
    private var lastTransientProxyUnavailable = false
    private var lastTransientNetworkUnavailable = false

    /// Watch 落正式 index 后的上传回调；启动时已落库的记录由 refreshPending 接管。
    var onWatchRecordingIngested: ((UUID) -> Void)?

    init(
        documents: URL? = nil,
        fileManager: FileManager = .default,
        uploader: BackgroundUploader? = nil,
        credentials: @escaping () -> UploadCredentials? = { RBRecordingCredentialStore.loadUploadCredentials() },
        configureUploaderCallback: Bool = true,
        indexWriter: RecordingIndexWriting = AtomicRecordingIndexWriter(),
        watchStaging: WatchInboxStaging? = nil,
        configureWatchReceiver: Bool = true,
        watchAckHandler: ((WatchAudioAck) -> Void)? = nil,
        watchDurationHandler: ((URL) throws -> Double)? = nil,
        onWatchRecordingIngested: ((UUID) -> Void)? = nil
    ) {
        self.onWatchRecordingIngested = onWatchRecordingIngested
        let documents = documents ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.documents = documents
        self.directory = documents.appendingPathComponent("recordings", isDirectory: true)
        self.indexFile = documents.appendingPathComponent("index.json", isDirectory: false)
        self.fileManager = fileManager
        self.indexWriter = indexWriter
        self.uploader = uploader ?? BackgroundUploader.shared
        self.credentials = credentials
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        // 固定恢复顺序：正式 index → Watch journal/staging → 通用 orphan。
        loadIndex()
        let staging = watchStaging ?? WatchInboxStaging.makeDefault()
        let importer = WatchInboxImporter(
            staging: staging,
            recordingDirectory: directory,
            fileManager: fileManager,
            currentRecordings: { [weak self] in self?.recordings ?? [] },
            commit: { [weak self] recording in
                guard let self else { throw WatchProtocolError(code: "store_unavailable") }
                try self.commitWatchRecording(recording)
            },
            onCommitted: { [weak self] localId in
                self?.onWatchRecordingIngested?(localId)
            },
            ackHandler: { ack in
                if let watchAckHandler {
                    watchAckHandler(ack)
                } else if configureWatchReceiver {
                    WatchInboxReceiver.shared.sendAck(ack)
                }
            },
            durationHandler: watchDurationHandler
        )
        watchImporter = importer
        if configureWatchReceiver {
            WatchInboxReceiver.shared.onStaged = { [weak self] _ in
                Task { @MainActor in self?.recoverWatchInbox() }
            }
        }
        recoverWatchInbox()
        if let excluded = importer.excludedRecordingFileNames {
            recoverOrphanFiles(excluding: excluded)
        }
        // journal 不可读时 fail-closed：宁可留下 orphan，也绝不认领/覆盖 Watch 登记的文件。
        recomputePendingCount()
        if configureUploaderCallback {
            self.uploader.onOutcomesReady = { [weak self] in
                Task { @MainActor in
                    self?.applyPendingOutcomes()
                }
            }
            // 上一次进程可能留下未领取的落盘结果（例如上传成功后被杀）。
            applyPendingOutcomes()
        }
    }

    // MARK: - 路径与纯函数

    nonisolated static func idString(_ localId: UUID) -> String {
        localId.uuidString.lowercased()
    }

    func newFileURL(for localId: UUID) -> URL {
        directory.appendingPathComponent("\(Self.idString(localId)).m4a")
    }

    func fileURL(for recording: Recording) -> URL {
        directory.appendingPathComponent((recording.fileName as NSString).lastPathComponent)
    }

    func hasLocalAudio(_ recording: Recording) -> Bool {
        fileManager.fileExists(atPath: fileURL(for: recording).path)
    }

    nonisolated static func isIncompleteAudio(fileSize: Int, duration: TimeInterval) -> Bool {
        fileSize <= incompleteAudioBytesThreshold || !(duration > incompleteAudioDurationThreshold)
    }

    nonisolated static func isBlockedFromUpload(_ recording: Recording) -> Bool {
        recording.localFailure != nil
    }

    func recordingsSnapshot() -> [Recording] { recordings }

    // MARK: - 崩溃恢复

    /// 扫描 recordings/ 里没有索引条目的音频（录音中途被杀、电量耗尽、强退）。
    /// 完整文件登记为待上传；过小/读不出时长的登记为失败态（不上传、不静默删除）。
    private func recoverOrphanFiles(excluding excluded: Set<String> = []) {
        let indexed = Set(recordings.map(\.fileName))
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.creationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var recovered: [Recording] = []
        for url in urls where url.pathExtension.lowercased() == "m4a" {
            let name = url.lastPathComponent
            guard Self.shouldRecoverOrphan(fileName: name, indexed: indexed, excluded: excluded) else { continue }
            let values = try? url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey])
            let fileSize = values?.fileSize ?? 0
            let duration = (try? AVAudioPlayer(contentsOf: url))?.duration ?? 0
            let incomplete = Self.isIncompleteAudio(fileSize: fileSize, duration: duration)
            var recording = Recording(
                localId: UUID(uuidString: String(name.dropLast(4))) ?? UUID(),
                fileName: name,
                recordedAt: values?.creationDate ?? Date(),
                durationMs: incomplete ? 0 : max(0, Int((duration * 1000).rounded())),
                conversationId: nil,
                status: incomplete ? .failed : .pending,
                serverId: nil,
                lastError: incomplete ? Self.incompleteAudioMessage : nil,
                localFailure: incomplete ? Self.incompleteAudioMessage : nil,
                interrupted: nil,
                source: "iphone",
                deviceName: RecordingAPI.deviceName,
                appVersion: RecordingAPI.appVersion
            )
            recording.lastError = incomplete ? Self.incompleteAudioMessage : nil
            recovered.append(recording)
        }

        guard !recovered.isEmpty else { return }
        recordings.append(contentsOf: recovered)
        recordings.sort { $0.recordedAt > $1.recordedAt }
        saveIndex()
    }

    /// Watch journal/quarantine 登记的文件永不进入通用 orphan 恢复。
    static func shouldRecoverOrphan(fileName: String, indexed: Set<String>, excluded: Set<String>) -> Bool {
        !indexed.contains(fileName) && !excluded.contains(fileName)
    }

    // MARK: - 录音写入

    /// 录音停止后登记一条元数据（已存在则忽略）。
    func upsertFinished(_ finished: FinishedRecording, interrupted: Bool = false) {
        guard !recordings.contains(where: { $0.localId == finished.localId }) else { return }
        let durationMs = max(0, Int((finished.duration * 1000).rounded()))
        let recording = Recording(
            localId: finished.localId,
            fileName: finished.fileURL.lastPathComponent,
            recordedAt: finished.recordedAt,
            durationMs: durationMs,
            conversationId: nil,
            status: .pending,
            serverId: nil,
            lastError: nil,
            localFailure: nil,
            interrupted: interrupted ? true : nil,
            source: "iphone",
            deviceName: RecordingAPI.deviceName,
            appVersion: RecordingAPI.appVersion
        )
        recordings.insert(recording, at: 0)
        saveIndex()
        recomputePendingCount()
        onChange?()
    }

    /// 停录时先发布的时长可能来自 captured/墙钟；异步解析出文件真实时长后只校正索引。
    func updateDuration(localId: UUID, duration: TimeInterval) {
        guard duration.isFinite, duration > 0 else { return }
        let durationMs = max(0, Int((duration * 1000).rounded()))
        guard let index = recordings.firstIndex(where: { $0.localId == localId }) else { return }
        guard recordings[index].durationMs != durationMs else { return }
        recordings[index].durationMs = durationMs
        saveIndex()
    }

    /// 删除一条录音（同时删除本地文件、取消排队中的上传）。
    func delete(_ recording: Recording) {
        uploader.cancel(localId: Self.idString(recording.localId))
        try? fileManager.removeItem(at: fileURL(for: recording))
        recordings.removeAll { $0.localId == recording.localId }
        lastFailedAt.removeValue(forKey: recording.localId)
        needsLoginIds.remove(recording.localId)
        saveIndex()
        recomputePendingCount()
        onChange?()
    }

    // MARK: - 上传

    /// 把一条录音交给后台上传队列。凭据由 BackgroundUploader 每次从 Keychain 解析；
    /// 无会话时任务保留并标「需重新登录」。
    func enqueueUpload(localId: UUID) {
        guard let index = recordings.firstIndex(where: { $0.localId == localId }) else { return }
        let recording = recordings[index]
        guard recording.status != .uploaded else { return }
        guard !Self.isBlockedFromUpload(recording) else { return }
        let fileURL = fileURL(for: recording)
        guard fileManager.fileExists(atPath: fileURL.path) else {
            recordings[index].status = .failed
            recordings[index].lastError = "本地音频文件不存在"
            saveIndex()
            recomputePendingCount()
            onChange?()
            return
        }
        recordings[index].status = .uploading
        recordings[index].lastError = nil
        saveIndex()
        let meta = UploadMeta(recording: recordings[index])
        uploader.submit(
            localId: Self.idString(localId),
            fileName: (recordings[index].fileName as NSString).lastPathComponent,
            meta: meta
        )
        applyPendingOutcomes()
        recomputePendingCount()
        onChange?()
    }

    /// 手动重试一条失败/需重新登录的录音：重置状态并重新入队，随后由 resumePending 续传。
    func retry(localId: UUID) {
        guard let index = recordings.firstIndex(where: { $0.localId == localId }) else { return }
        guard recordings[index].status != .uploaded else { return }
        guard !Self.isBlockedFromUpload(recordings[index]) else { return }
        recordings[index].status = .pending
        recordings[index].lastError = nil
        lastFailedAt.removeValue(forKey: localId)
        needsLoginIds.remove(localId)
        saveIndex()
        enqueueUpload(localId: localId)
    }

    /// 启动 / 回前台 / 登录或 token 轮换后调用：接管后台会话没传完的任务，
    /// 需重新登录的任务在凭据恢复后续传，补投「待上传」的录音。
    func refreshPending() {
        uploader.resumePending(credentials: credentials)
        uploader.restartStuckTasks()
        applyPendingOutcomes()
        let queued = uploader.pendingLocalIds()
        var changed = false

        // 索引写着「上传中」但队列里已经没有它：清掉陈旧标记，下面才会重新投递。
        for index in recordings.indices where recordings[index].status == .uploading {
            if !queued.contains(Self.idString(recordings[index].localId)) {
                recordings[index].status = .pending
                changed = true
            }
        }
        // 需要重新登录且凭据已恢复：把索引状态改回待上传（队列任务由 resumePending 重启）。
        let credentialsAvailable = credentials() != nil
        if credentialsAvailable {
            for index in recordings.indices where recordings[index].status == .needsLogin {
                recordings[index].status = .pending
                recordings[index].lastError = nil
                needsLoginIds.remove(recordings[index].localId)
                changed = true
            }
        }
        if changed {
            saveIndex()
        }

        let now = Date()
        let ids = recordings
            .filter { recording in
                guard !Self.isBlockedFromUpload(recording) else { return false }
                switch recording.status {
                case .pending:
                    return !queued.contains(Self.idString(recording.localId))
                case .failed:
                    // 永久失败不自动重发，交给用户主动重试。
                    return false
                case .needsLogin:
                    return false
                case .uploading, .uploaded:
                    return false
                }
            }
            .map(\.localId)
        for id in ids {
            enqueueUpload(localId: id)
        }
        applyPendingOutcomes()
        recomputePendingCount()
        onChange?()
    }

    /// 领取后台上传结果并写回索引：保留本地音频（绝不因失败删除）。
    func applyPendingOutcomes() {
        let drained = uploader.drainOutcomes()
        guard !drained.isEmpty else {
            recomputePendingCount()
            return
        }
        var changed = false
        for outcome in drained {
            guard let localId = UUID(uuidString: outcome.localId),
                  let index = recordings.firstIndex(where: { $0.localId == localId }) else { continue }
            changed = true
            switch outcome.kind {
            case .uploaded:
                recordings[index].status = .uploaded
                recordings[index].serverId = outcome.serverId
                recordings[index].lastError = nil
                needsLoginIds.remove(localId)
                lastTransientProxyUnavailable = false
                lastTransientNetworkUnavailable = false
            case .needsLogin:
                recordings[index].status = .needsLogin
                recordings[index].lastError = outcome.error ?? RBRecordingLocalization.needsRelogin
                needsLoginIds.insert(localId)
                lastFailedAt[localId] = Date()
                lastTransientProxyUnavailable = false
                lastTransientNetworkUnavailable = false
            case .transient:
                // 瞬时失败保留 pending，不标失败，也不移出队列。
                recordings[index].status = .pending
                recordings[index].lastError = outcome.error
                lastFailedAt[localId] = Date()
                let isProxy = outcome.proxyUnavailable == true || (outcome.statusCode.map(RecordingAPI.isProxyUnavailable) ?? false)
                lastTransientProxyUnavailable = isProxy
                lastTransientNetworkUnavailable = !isProxy
            case .permanent:
                recordings[index].status = .failed
                recordings[index].lastError = outcome.error ?? "上传失败"
                lastFailedAt[localId] = Date()
                needsLoginIds.remove(localId)
                if recordings.allSatisfy({ $0.status == .uploaded || $0.status == .failed }) {
                    lastTransientProxyUnavailable = false
                    lastTransientNetworkUnavailable = false
                }
            }
        }
        saveIndex()
        recomputePendingCount()
        onChange?()
    }

    /// 队列健康提示。
    var queueHealth: RBRecordingQueueHealth {
        RBRecordingQueueHealth(
            hasNeedsLogin: needsLoginIds.isEmpty ? recordings.contains(where: { $0.status == .needsLogin }) : true,
            proxyUnavailable: lastTransientProxyUnavailable,
            networkUnavailable: lastTransientNetworkUnavailable
        )
    }

    /// 有待上传/失败/需重新登录的本机录音。
    var hasUnfinishedRecordings: Bool {
        pendingCount > 0
    }

    /// 已上传但还保留在本机的录音数（Phase 0 不自动删本地音频）。
    var localAudioCount: Int {
        recordings.filter { hasLocalAudio($0) }.count
    }

    // MARK: - 索引落盘

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexFile) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode([Recording].self, from: data) else { return }
        recordings = decoded.sorted { $0.recordedAt > $1.recordedAt }
    }

    private func saveIndex() {
        do {
            try indexWriter.writeIndex(recordings, to: indexFile)
        } catch {
            print("写入 index.json 失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Watch 录音接收（Phase 3）

    /// Watch journal 登记后需要一条正式录音记录时由 WatchInboxImporter 调用。
    /// candidate 完整索引原子写成功后才更新 @Published 可见内存。
    private func commitWatchRecording(_ recording: Recording) throws {
        guard !recordings.contains(where: { $0.localId == recording.localId }) else { return }
        var candidate = recordings
        candidate.append(recording)
        candidate.sort { $0.recordedAt > $1.recordedAt }
        do {
            try indexWriter.writeIndex(candidate, to: indexFile)
        } catch {
            throw WatchProtocolError(code: "index_write_failed")
        }
        recordings = candidate
        recomputePendingCount()
    }

    func recoverWatchInbox() {
        watchImporter?.recover()
    }

    // MARK: - A5 录音卡入库（方案 51）

    /// 卡片录音入库后通知控制器入队上传（与手机录音同一条后台队列）。
    var onCardRecordingIngested: ((UUID) -> Void)?

    /// 卡片取回的 Ogg 入库：commit → stub=ingested → 删 sidecar → 通知上传。
    /// 幂等：同 localId 且文件已在就只对账 stub，不重复通知上传。
    @discardableResult
    func ingestCardOgg(_ artifact: CardIngestArtifact) throws -> UUID {
        let localId = artifact.localId
        if let existing = recordings.first(where: { $0.localId == localId }),
           fileManager.fileExists(atPath: fileURL(for: existing).path) {
            try reconcileCardStub(artifact: artifact, status: .ingested)
            try? fileManager.removeItem(at: artifact.sidecarURL)
            return localId
        }

        var stub = artifact.stub
        stub.status = .ingested
        stub.localId = localId.uuidString
        stub.frameSize = artifact.frameSize
        stub.byteCount = artifact.byteCount
        stub.rawSHA256 = artifact.rawSHA256
        if stub.rawFileName.isEmpty { stub.rawFileName = artifact.rawURL.lastPathComponent }

        let recording = Recording(
            localId: localId,
            fileName: artifact.fileName,
            recordedAt: artifact.recordedAt,
            durationMs: artifact.durationMs,
            conversationId: nil,
            status: .pending,
            serverId: nil,
            lastError: nil,
            source: artifact.sourceLabel,
            deviceName: artifact.deviceName
        )
        try commitCardRecording(recording)
        try CardIngestService.writeStub(stub, documents: documents)
        try? fileManager.removeItem(at: artifact.sidecarURL)
        onCardRecordingIngested?(localId)
        return localId
    }

    private func commitCardRecording(_ recording: Recording) throws {
        guard !recordings.contains(where: { $0.localId == recording.localId }) else { return }
        var candidate = recordings
        candidate.append(recording)
        candidate.sort { $0.recordedAt > $1.recordedAt }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(candidate) else {
            throw CardIngestError.indexWriteFailed("无法编码录音索引")
        }
        do {
            try data.write(to: indexFile, options: [.atomic])
        } catch {
            throw CardIngestError.indexWriteFailed(error.localizedDescription)
        }
        recordings = candidate
        recomputePendingCount()
    }

    private func reconcileCardStub(artifact: CardIngestArtifact, status: CardMetaStub.Status) throws {
        var stub = CardIngestService.readStub(forRawFileName: artifact.stub.rawFileName, documents: documents)
            ?? CardIngestService.readStub(forRawFileName: artifact.rawURL.lastPathComponent, documents: documents)
            ?? artifact.stub
        stub.status = status
        stub.localId = artifact.localId.uuidString
        stub.frameSize = artifact.frameSize
        stub.byteCount = artifact.byteCount
        stub.rawSHA256 = artifact.rawSHA256
        if stub.rawFileName.isEmpty { stub.rawFileName = artifact.rawURL.lastPathComponent }
        stub.aliases = Array(Set(stub.aliases + artifact.stub.aliases)).sorted()
        try CardIngestService.writeStub(stub, documents: documents)
    }

    /// 启动恢复（卡阶段）：只处理 sidecar/索引，并对账 stub。
    func recoverCardIngest() throws {
        let sidecars: [URL]
        do {
            sidecars = try fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ).filter { $0.lastPathComponent.hasSuffix(".card.json") }
        } catch {
            return
        }
        var firstError: Error?
        for url in sidecars {
            do { try recoverOneCardSidecar(url) } catch { if firstError == nil { firstError = error } }
        }
        if let firstError { throw firstError }
    }

    private func recoverOneCardSidecar(_ url: URL) throws {
        guard let sidecar = CardIngestService.readSidecar(at: url),
              let localId = UUID(uuidString: sidecar.localId) else {
            return
        }
        let oggURL = directory.appendingPathComponent((sidecar.fileName as NSString).lastPathComponent)
        let stub = CardIngestService.stub(from: sidecar, status: .ingested)
        let stubMissing = CardIngestService.readStub(forRawFileName: sidecar.rawFileName, documents: documents) == nil

        if let existing = recordings.first(where: { $0.localId == localId }),
           fileManager.fileExists(atPath: fileURL(for: existing).path) {
            if stubMissing {
                try CardIngestService.writeStub(stub, documents: documents)
            } else {
                try CardIngestService.updateStub(forRawFileName: sidecar.rawFileName, documents: documents) { current in
                    current.status = .ingested
                    current.localId = localId.uuidString
                    current.frameSize = current.frameSize ?? sidecar.frameSize
                    current.byteCount = sidecar.byteCount
                    current.rawSHA256 = sidecar.sha256
                    current.aliases = Array(Set(current.aliases + sidecar.aliases)).sorted()
                }
            }
            try? fileManager.removeItem(at: url)
            return
        }

        guard fileManager.fileExists(atPath: oggURL.path) else { return }
        let recording = Recording(
            localId: localId,
            fileName: sidecar.fileName,
            recordedAt: sidecar.recordedAt,
            durationMs: sidecar.durationMs,
            conversationId: nil,
            status: .pending,
            serverId: nil,
            lastError: nil,
            source: "A5录音卡",
            deviceName: sidecar.deviceName
        )
        try commitCardRecording(recording)
        try CardIngestService.writeStub(stub, documents: documents)
        try? fileManager.removeItem(at: url)
        onCardRecordingIngested?(localId)
    }


    private func recomputePendingCount() {
        pendingCount = recordings.filter { $0.status != .uploaded }.count
    }
}
