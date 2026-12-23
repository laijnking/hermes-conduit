import AVFoundation
import Foundation

enum WatchJournalState: String, Codable {
    case staging
    case imported
    case quarantined
}

/// 只保存严格解码后的协议字段。无效 plist 不原样落盘，避免把未知内容带入 journal。
struct WatchInboxJournal: Codable {
    var schemaVersion = 1
    var receiptId: UUID
    var fileName: String
    var state: WatchJournalState
    var metadata: WatchAudioMetadata?
    var invalidLocalId: UUID?
    var invalidSHA256: String?
    var reason: String?
}

struct WatchStageOutcome {
    var journal: WatchInboxJournal
    var immediateAck: WatchAudioAck?
}

enum WatchInboxStagingError: Error {
    case sourceMissing
    case stagedFileMissing
}

/// WC 回调里的同步落盘边界：先 move 原件，再原子写 journal；任一步失败都不 ack。
/// staging 无 sidecar 时永远不认领、不删除，等 Watch 用同一原件补投后收敛。
final class WatchInboxStaging {
    let rootDirectory: URL
    let stagingDirectory: URL
    let quarantineDirectory: URL
    let journalDirectory: URL

    private let fileManager: FileManager
    private let moveHandler: (URL, URL) throws -> Void
    private let atomicWriteHandler: (Data, URL) throws -> Void
    private let makeReceiptId: () -> UUID

    init(
        rootDirectory: URL,
        fileManager: FileManager = .default,
        moveHandler: ((URL, URL) throws -> Void)? = nil,
        atomicWriteHandler: ((Data, URL) throws -> Void)? = nil,
        makeReceiptId: @escaping () -> UUID = { UUID() }
    ) {
        self.rootDirectory = rootDirectory
        self.stagingDirectory = rootDirectory.appendingPathComponent("Staging", isDirectory: true)
        self.quarantineDirectory = rootDirectory.appendingPathComponent("Quarantine", isDirectory: true)
        self.journalDirectory = rootDirectory.appendingPathComponent("Journal", isDirectory: true)
        self.fileManager = fileManager
        self.moveHandler = moveHandler ?? { source, destination in
            try fileManager.moveItem(at: source, to: destination)
        }
        self.atomicWriteHandler = atomicWriteHandler ?? { data, destination in
            try data.write(to: destination, options: [.atomic])
        }
        self.makeReceiptId = makeReceiptId
    }

    static func makeDefault(fileManager: FileManager = .default) -> WatchInboxStaging {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return WatchInboxStaging(
            rootDirectory: support.appendingPathComponent("WatchInbox", isDirectory: true),
            fileManager: fileManager
        )
    }

    func stage(fileURL: URL, propertyList: [String: Any]) throws -> WatchStageOutcome {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            throw WatchInboxStagingError.sourceMissing
        }
        try createDirectories()
        let receiptId = makeReceiptId()
        let stagedURL = stagingDirectory.appendingPathComponent("\(receiptId.uuidString.lowercased()).m4a")

        // 顺序不可交换：didReceive 返回前必须先取得自有路径，再尝试 journal。
        try moveHandler(fileURL, stagedURL)

        do {
            let metadata = try WatchAudioMetadata(propertyList: propertyList)
            let journal = WatchInboxJournal(
                receiptId: receiptId,
                fileName: stagedURL.lastPathComponent,
                state: .staging,
                metadata: metadata,
                invalidLocalId: nil,
                invalidSHA256: nil,
                reason: nil
            )
            try writeJournal(journal)
            return WatchStageOutcome(journal: journal, immediateAck: nil)
        } catch {
            // 仅提取类型正确的 ack 身份；原始无效 plist 和其他未知字段不落盘。
            let localId = (propertyList["localId"] as? String).flatMap(UUID.init(uuidString:))
            let digest = (propertyList["sha256"] as? String).flatMap { value in
                value.range(of: "^[0-9a-f]{64}$", options: .regularExpression) == nil ? nil : value
            }
            var journal = WatchInboxJournal(
                receiptId: receiptId,
                fileName: stagedURL.lastPathComponent,
                state: .staging,
                metadata: nil,
                invalidLocalId: localId,
                invalidSHA256: digest,
                reason: "invalid_metadata"
            )
            try writeJournal(journal)
            try? quarantineInvalid(&journal)
            let ack: WatchAudioAck?
            if let localId, let digest {
                ack = WatchAudioAck(
                    localId: localId.uuidString.lowercased(),
                    sha256: digest,
                    result: .rejected,
                    reason: "invalid_metadata"
                )
            } else {
                ack = nil
            }
            return WatchStageOutcome(journal: journal, immediateAck: ack)
        }
    }

    func journalFiles() throws -> [URL] {
        try createDirectories()
        return try fileManager.contentsOfDirectory(
            at: journalDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func readJournal(at url: URL) throws -> WatchInboxJournal {
        let journal = try JSONDecoder().decode(WatchInboxJournal.self, from: Data(contentsOf: url))
        guard journal.schemaVersion == 1 else { throw WatchProtocolError(code: "unsupported_schema") }
        guard !journal.fileName.isEmpty,
              journal.fileName == URL(fileURLWithPath: journal.fileName).lastPathComponent,
              URL(fileURLWithPath: journal.fileName).pathExtension.lowercased() == "m4a" else {
            throw WatchProtocolError(code: "unsafe_journal_path")
        }
        if let metadata = journal.metadata {
            guard metadata.fileName == "\(metadata.localId).m4a" else {
                throw WatchProtocolError(code: "journal_identity_mismatch")
            }
        }
        return journal
    }

    func writeJournal(_ journal: WatchInboxJournal) throws {
        try createDirectories()
        let data = try JSONEncoder().encode(journal)
        try atomicWriteHandler(data, journalURL(for: journal.receiptId))
    }

    func journalURL(for receiptId: UUID) -> URL {
        journalDirectory.appendingPathComponent("\(receiptId.uuidString.lowercased()).json")
    }

    func stagedURL(for journal: WatchInboxJournal) -> URL {
        stagingDirectory.appendingPathComponent(journal.fileName)
    }

    func quarantineURL(for journal: WatchInboxJournal) -> URL {
        quarantineDirectory.appendingPathComponent(journal.fileName)
    }

    func quarantinedDestination(for receiptId: UUID) -> URL {
        quarantineDirectory.appendingPathComponent("\(receiptId.uuidString.lowercased()).m4a")
    }

    func markImported(_ journal: WatchInboxJournal) throws {
        var updated = journal
        updated.state = .imported
        if let metadata = journal.metadata {
            updated.fileName = metadata.fileName
        }
        updated.reason = nil
        try writeJournal(updated)
    }

    func removeStagedDuplicate(_ journal: WatchInboxJournal) throws {
        let url = stagedURL(for: journal)
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
        try markImported(journal)
    }

    /// 冲突只处置 staging 来件，绝不覆盖或删除正式索引文件。
    func quarantine(_ journal: WatchInboxJournal, reason: String) throws {
        var updated = journal
        if journal.state != .quarantined {
            try createDirectories()
            let source = stagedURL(for: journal)
            let destination = quarantinedDestination(for: journal.receiptId)
            if fileManager.fileExists(atPath: source.path) {
                if fileManager.fileExists(atPath: destination.path) {
                    try fileManager.removeItem(at: source)
                } else {
                    try moveHandler(source, destination)
                }
            } else if !fileManager.fileExists(atPath: destination.path) {
                throw WatchInboxStagingError.stagedFileMissing
            }
            updated.fileName = destination.lastPathComponent
        }
        updated.state = .quarantined
        updated.reason = reason
        try writeJournal(updated)
    }

    /// 通用 orphan 恢复必须排除 journal 指向的正式名与隔离名，包括 move 后尚未回写 journal 的窗口。
    /// 返回 nil 表示任一 journal 不可读；调用方必须跳过本轮通用 orphan 恢复。
    func excludedRecordingFileNames() -> Set<String>? {
        guard let files = try? journalFiles() else { return nil }
        var names = Set<String>()
        for file in files {
            guard let journal = try? readJournal(at: file) else { return nil }
            if let metadata = journal.metadata {
                names.insert(metadata.fileName)
            }
            if let localId = journal.invalidLocalId {
                names.insert("\(localId.uuidString.lowercased()).m4a")
            }
            names.insert(journal.fileName)
        }
        return names
    }

    private func quarantineInvalid(_ journal: inout WatchInboxJournal) throws {
        try quarantine(journal, reason: "invalid_metadata")
        journal.state = .quarantined
        journal.fileName = quarantinedDestination(for: journal.receiptId).lastPathComponent
    }

    private func createDirectories() throws {
        for url in [rootDirectory, stagingDirectory, quarantineDirectory, journalDirectory] {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }
}

protocol RecordingIndexWriting {
    func writeIndex(_ recordings: [Recording], to url: URL) throws
}

struct AtomicRecordingIndexWriter: RecordingIndexWriting {
    func writeIndex(_ recordings: [Recording], to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(recordings)
        try data.write(to: url, options: [.atomic])
    }
}

/// 在 RecordingStore 的 MainActor 上串行执行，恢复与实时 didReceive 共用同一事务。
@MainActor
final class WatchInboxImporter {
    private let staging: WatchInboxStaging
    private let recordingDirectory: URL
    private let fileManager: FileManager
    private let currentRecordings: () -> [Recording]
    private let commit: (Recording) throws -> Void
    private let onCommitted: (UUID) -> Void
    private let ackHandler: (WatchAudioAck) -> Void
    private let durationHandler: (URL) throws -> Double
    private var isRecovering = false
    private var recoverAgain = false

    init(
        staging: WatchInboxStaging,
        recordingDirectory: URL,
        fileManager: FileManager = .default,
        currentRecordings: @escaping () -> [Recording],
        commit: @escaping (Recording) throws -> Void,
        onCommitted: @escaping (UUID) -> Void,
        ackHandler: @escaping (WatchAudioAck) -> Void,
        durationHandler: ((URL) throws -> Double)? = nil
    ) {
        self.staging = staging
        self.recordingDirectory = recordingDirectory
        self.fileManager = fileManager
        self.currentRecordings = currentRecordings
        self.commit = commit
        self.onCommitted = onCommitted
        self.ackHandler = ackHandler
        self.durationHandler = durationHandler ?? { url in
            let audio = try AVAudioFile(forReading: url)
            return Double(audio.length) / audio.fileFormat.sampleRate
        }
    }

    var excludedRecordingFileNames: Set<String>? {
        staging.excludedRecordingFileNames()
    }

    func recover() {
        if isRecovering {
            recoverAgain = true
            return
        }
        isRecovering = true
        defer { isRecovering = false }
        repeat {
            recoverAgain = false
            guard let files = try? staging.journalFiles() else { continue }
            for file in files {
                do {
                    try process(journal: staging.readJournal(at: file))
                } catch {
                    // 单条损坏不阻塞其他 journal；原件与 journal 均保留，下次启动继续。
                }
            }
        } while recoverAgain
    }

    private func process(journal: WatchInboxJournal) throws {
        guard let metadata = journal.metadata else {
            try staging.quarantine(journal, reason: journal.reason ?? "invalid_metadata")
            if let localId = journal.invalidLocalId, let digest = journal.invalidSHA256 {
                send(.rejected, localId: localId.uuidString.lowercased(), sha256: digest, reason: "invalid_metadata")
            }
            return
        }
        if journal.state == .quarantined {
            send(.rejected, metadata: metadata, reason: journal.reason ?? "quarantined")
            return
        }

        let formalURL = recordingDirectory.appendingPathComponent(metadata.fileName)
        let indexed = currentRecordings().first { $0.localId.uuidString.lowercased() == metadata.localId }
        let formalExists = fileManager.fileExists(atPath: formalURL.path)

        // 唯一允许直接 stored 的重复：正式索引已有，且正式文件 digest 匹配。
        if indexed != nil && formalExists {
            let digest = try WatchAudioDigest.sha256(fileURL: formalURL)
            if digest == metadata.sha256 {
                try? staging.removeStagedDuplicate(journal)
                send(.stored, metadata: metadata, reason: "already_stored")
                return
            }
            try reject(journal, reason: "local_id_digest_conflict")
            return
        }
        if indexed != nil && !formalExists {
            send(.retryLater, metadata: metadata, reason: "indexed_file_missing")
            return
        }

        if formalExists {
            // 正式文件已 move 但 index 尚未提交：绝不因 journal 写成就直接 stored。
            let digest = try WatchAudioDigest.sha256(fileURL: formalURL)
            guard digest == metadata.sha256 else {
                try reject(journal, reason: "local_id_digest_conflict")
                return
            }
        } else {
            guard journal.state == .staging else {
                send(.retryLater, metadata: metadata, reason: "committed_file_missing")
                return
            }
            let source = staging.stagedURL(for: journal)
            guard fileManager.fileExists(atPath: source.path) else {
                send(.retryLater, metadata: metadata, reason: "staged_file_missing")
                return
            }
            do {
                try validate(metadata: metadata, fileURL: source)
            } catch {
                try reject(journal, reason: (error as? WatchProtocolError)?.code ?? "invalid_audio")
                return
            }
            try fileManager.moveItem(at: source, to: formalURL)
        }

        do {
            try validate(metadata: metadata, fileURL: formalURL)
        } catch {
            // 已 move 到正式路径但未写 index；保留文件与 journal，隔离 staging 来件，不覆盖。
            try? staging.quarantine(journal, reason: "invalid_committed_audio")
            send(.retryLater, metadata: metadata, reason: "formal_validation_failed")
            return
        }

        let recording = Recording(
            localId: UUID(uuidString: metadata.localId)!,
            fileName: metadata.fileName,
            recordedAt: WatchAudioTime.date(from: metadata.recordedAt)!,
            durationMs: metadata.durationMs,
            conversationId: metadata.conversationId,
            status: .pending,
            source: "appleWatch",
            deviceName: metadata.deviceName,
            appVersion: metadata.appVersion
        )
        do {
            // 唯一会修改可见内存的入口；完整 candidate index 原子写成功后才返回。
            try commit(recording)
        } catch {
            send(.retryLater, metadata: metadata, reason: "index_write_failed")
            return
        }
        try? staging.markImported(journal)
        onCommitted(UUID(uuidString: metadata.localId)!)
        send(.stored, metadata: metadata, reason: "stored")
    }

    private func validate(metadata: WatchAudioMetadata, fileURL: URL) throws {
        _ = try WatchAudioMetadata(propertyList: metadata.propertyList)
        let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
        guard let size = attributes[.size] as? NSNumber, size.int64Value == metadata.fileSize else {
            throw WatchProtocolError(code: "fileSize")
        }
        let seconds = try durationHandler(fileURL)
        let tolerance = max(1.5, Double(metadata.durationMs) / 1000 * 0.05)
        guard seconds.isFinite, abs(seconds * 1000 - Double(metadata.durationMs)) <= tolerance * 1000 else {
            throw WatchProtocolError(code: "durationMs")
        }
        guard try WatchAudioDigest.sha256(fileURL: fileURL) == metadata.sha256 else {
            throw WatchProtocolError(code: "sha256")
        }
    }

    private func reject(_ journal: WatchInboxJournal, reason: String) throws {
        guard let metadata = journal.metadata else { return }
        try staging.quarantine(journal, reason: reason)
        send(.rejected, metadata: metadata, reason: reason)
    }

    private func send(_ status: WatchAudioAckResult, metadata: WatchAudioMetadata, reason: String) {
        send(status, localId: metadata.localId, sha256: metadata.sha256, reason: reason)
    }

    private func send(_ status: WatchAudioAckResult, localId: String, sha256: String, reason: String) {
        ackHandler(WatchAudioAck(localId: localId, sha256: sha256, result: status, reason: reason))
    }
}
