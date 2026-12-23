//
//  RBWatchInboxTests.swift
//  ConduitTests
//
//  Phase 3 包 A：Apple Watch 录音 staging → journal → RecordingStore 入库链路。
//  全部使用临时 Documents / 临时 WatchInbox 根目录，不写真实 Documents，不触发上传。
//

import XCTest
@testable import Conduit

private final class WatchInboxEvents {
    var acks: [WatchAudioAck] = []
    var ingested: [UUID] = []
}

@MainActor
final class RBWatchInboxTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RBWatchInboxTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    // MARK: - 夹具

    private var documents: URL { root.appendingPathComponent("App", isDirectory: true) }
    private var recordings: URL { documents.appendingPathComponent("recordings", isDirectory: true) }
    private var indexFile: URL { documents.appendingPathComponent("index.json") }

    private func idString(_ id: UUID) -> String { id.uuidString.lowercased() }

    private func makeStaging() -> WatchInboxStaging {
        WatchInboxStaging(rootDirectory: root.appendingPathComponent("WatchInbox", isDirectory: true))
    }

    private func incoming(
        id: UUID = UUID(),
        data: Data = Data(repeating: 0x31, count: 4096),
        durationMs: Int = 1000,
        appVersion: String = "watch-1.0"
    ) throws -> (url: URL, metadata: WatchAudioMetadata) {
        let directory = root.appendingPathComponent("incoming", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(UUID().uuidString).m4a")
        try data.write(to: url, options: .atomic)
        let metadata = WatchAudioMetadata(
            localId: idString(id),
            conversationId: idString(UUID()),
            recordedAt: "2026-11-18T00:00:00Z",
            durationMs: durationMs,
            fileName: "\(idString(id)).m4a",
            fileSize: Int64(data.count),
            sha256: try WatchAudioDigest.sha256(fileURL: url),
            appVersion: appVersion
        )
        return (url, metadata)
    }

    @discardableResult
    private func stageValid(
        _ staging: WatchInboxStaging,
        id: UUID = UUID(),
        data: Data = Data(repeating: 0x31, count: 4096)
    ) throws -> WatchAudioMetadata {
        let value = try incoming(id: id, data: data)
        _ = try staging.stage(fileURL: value.url, propertyList: value.metadata.propertyList)
        return value.metadata
    }

    private func makeStore(
        staging: WatchInboxStaging,
        events: WatchInboxEvents
    ) -> RecordingStore {
        RecordingStore(
            documents: documents,
            configureUploaderCallback: false,
            watchStaging: staging,
            configureWatchReceiver: false,
            watchAckHandler: { events.acks.append($0) },
            watchDurationHandler: { _ in 1.0 },
            onWatchRecordingIngested: { events.ingested.append($0) }
        )
    }

    private func decodeIndex() throws -> [Recording] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([Recording].self, from: Data(contentsOf: indexFile))
    }

    // MARK: - 用例

    func testValidWatchRecordingStagesRecoversCommitsAndAcksStored() throws {
        let inbox = makeStaging()
        let id = UUID()
        let metadata = try stageValid(inbox, id: id)

        let events = WatchInboxEvents()
        let store = makeStore(staging: inbox, events: events)

        XCTAssertEqual(store.recordings.count, 1)
        let recording = try XCTUnwrap(store.recordings.first)
        XCTAssertEqual(recording.localId, id)
        XCTAssertEqual(recording.fileName, metadata.fileName)
        XCTAssertEqual(recording.durationMs, 1000)
        XCTAssertEqual(recording.source, "appleWatch")
        XCTAssertEqual(recording.deviceName, "Apple Watch")
        XCTAssertEqual(recording.appVersion, "watch-1.0")
        XCTAssertEqual(recording.status, .pending)
        XCTAssertEqual(store.pendingCount, 1)

        // 索引原子落盘，内容与内存一致。
        let onDisk = try decodeIndex()
        XCTAssertEqual(onDisk.map(\.localId), [id])
        XCTAssertEqual(onDisk.first?.durationMs, 1000)
        XCTAssertEqual(onDisk.first?.source, "appleWatch")
        XCTAssertEqual(onDisk.first?.deviceName, "Apple Watch")

        // 正式音频文件已从 staging 移入 recordings/，digest 保持一致。
        let formal = recordings.appendingPathComponent(metadata.fileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: formal.path))
        XCTAssertEqual(try WatchAudioDigest.sha256(fileURL: formal), metadata.sha256)

        // 提交后回调通知上传；ack 为 stored。
        XCTAssertEqual(events.ingested, [id])
        XCTAssertEqual(events.acks.map(\.result), [.stored])
        XCTAssertEqual(events.acks.first?.localId, idString(id))
        XCTAssertEqual(events.acks.first?.sha256, metadata.sha256)
        XCTAssertEqual(events.acks.first?.reason, "stored")
    }

    func testDuplicateLocalIdAndDigestIsIdempotent() throws {
        let inbox = makeStaging()
        let id = UUID()
        let data = Data(repeating: 0x44, count: 4096)
        _ = try stageValid(inbox, id: id, data: data)

        let firstEvents = WatchInboxEvents()
        let first = makeStore(staging: inbox, events: firstEvents)
        XCTAssertEqual(first.recordings.count, 1)
        XCTAssertEqual(firstEvents.ingested, [id])
        XCTAssertEqual(firstEvents.acks.map(\.result), [.stored])

        // 同一 localId/digest 再次投递：不新增索引条目，不重复触发上传回调。
        _ = try stageValid(inbox, id: id, data: data)
        let secondEvents = WatchInboxEvents()
        let second = makeStore(staging: inbox, events: secondEvents)

        XCTAssertEqual(second.recordings.count, 1)
        XCTAssertEqual(second.recordings.first?.localId, id)
        XCTAssertTrue(secondEvents.ingested.isEmpty, "重复投递不得再次触发入库回调")
        XCTAssertFalse(secondEvents.acks.contains { $0.result == .retryLater })
        XCTAssertTrue(secondEvents.acks.allSatisfy { $0.result == .stored })
        XCTAssertTrue(secondEvents.acks.contains { $0.reason == "already_stored" })
        XCTAssertEqual(try decodeIndex().count, 1)
    }

    func testInvalidMetadataIsQuarantinedAndAckedRejected() throws {
        let inbox = makeStaging()
        let id = UUID()
        let value = try incoming(id: id)
        var plist = value.metadata.propertyList
        plist["token"] = "secret-token-must-not-persist"

        let outcome = try inbox.stage(fileURL: value.url, propertyList: plist)
        XCTAssertEqual(outcome.immediateAck?.result, .rejected)
        XCTAssertEqual(outcome.immediateAck?.reason, "invalid_metadata")
        XCTAssertEqual(outcome.immediateAck?.localId, idString(id))
        XCTAssertEqual(outcome.journal.state, .quarantined)

        // staging 原件被移入 Quarantine，journal 标记为 quarantined 且不残留未知字段。
        let journals = try inbox.journalFiles()
        XCTAssertEqual(journals.count, 1)
        let journal = try inbox.readJournal(at: journals[0])
        XCTAssertEqual(journal.state, .quarantined)
        XCTAssertNil(journal.metadata)
        let quarantinedFiles = try FileManager.default.contentsOfDirectory(
            at: inbox.quarantineDirectory,
            includingPropertiesForKeys: nil
        )
        XCTAssertEqual(quarantinedFiles.count, 1)
        let journalText = String(decoding: try Data(contentsOf: journals[0]), as: UTF8.self)
        XCTAssertFalse(journalText.contains("secret-token"))

        // Store 恢复时同样产生 rejected ack，不产生任何录音条目或入库回调。
        let events = WatchInboxEvents()
        let store = makeStore(staging: inbox, events: events)
        XCTAssertTrue(store.recordings.isEmpty)
        XCTAssertTrue(events.ingested.isEmpty)
        XCTAssertEqual(events.acks.map(\.result), [.rejected])
        XCTAssertEqual(events.acks.first?.reason, "invalid_metadata")
        XCTAssertEqual(events.acks.first?.sha256, value.metadata.sha256)
    }

    func testIndexedRecordingWithMissingFileAcksRetryLater() throws {
        let inbox = makeStaging()
        let id = UUID()
        let metadata = try stageValid(inbox, id: id)

        let firstEvents = WatchInboxEvents()
        let first = makeStore(staging: inbox, events: firstEvents)
        XCTAssertEqual(first.recordings.count, 1)
        XCTAssertEqual(firstEvents.acks.map(\.result), [.stored])

        // 模拟索引已存在但正式音频文件丢失。
        let formal = recordings.appendingPathComponent(metadata.fileName)
        try FileManager.default.removeItem(at: formal)

        let secondEvents = WatchInboxEvents()
        let second = makeStore(staging: inbox, events: secondEvents)

        XCTAssertEqual(second.recordings.count, 1)
        XCTAssertTrue(secondEvents.ingested.isEmpty)
        XCTAssertFalse(secondEvents.acks.contains { $0.result == .stored }, "文件缺失绝不能误判 stored")
        XCTAssertEqual(secondEvents.acks.map(\.result), [.retryLater])
        XCTAssertEqual(secondEvents.acks.first?.reason, "indexed_file_missing")
        XCTAssertEqual(secondEvents.acks.first?.localId, idString(id))
        XCTAssertEqual(secondEvents.acks.first?.sha256, metadata.sha256)
    }
}
