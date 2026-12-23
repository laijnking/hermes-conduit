import XCTest
@testable import Conduit

private enum WatchStoreTestError: Error {
    case injected
}

@MainActor
private final class FakeWatchRecorder: WatchRecorderControlling {
    var permission = true
    var isRecording = false
    var startError: Error?
    var stopError: Error?
    var startCount = 0
    var stopCount = 0
    var onStart: ((URL) throws -> Void)?
    var onStop: (() -> Void)?
    var payload = Data(repeating: 0x42, count: 4096)

    func requestPermission() async -> Bool { permission }

    func start(fileURL: URL) throws {
        startCount += 1
        try onStart?(fileURL)
        if let startError { throw startError }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try payload.write(to: fileURL, options: .atomic)
        isRecording = true
    }

    func stop() throws {
        stopCount += 1
        onStop?()
        if let stopError { throw stopError }
        isRecording = false
    }
}

@MainActor
private final class FakeWatchTransfer: WatchFileTransferring {
    var outstandingLocalIds: Set<String> = []
    var activateCount = 0
    var enqueueCount = 0
    var enqueueError: Error?
    var enqueuedMetadata: [WatchAudioMetadata] = []

    func activate() { activateCount += 1 }

    func enqueue(fileURL: URL, metadata: WatchAudioMetadata) throws {
        enqueueCount += 1
        if let enqueueError { throw enqueueError }
        enqueuedMetadata.append(metadata)
        outstandingLocalIds.insert(metadata.localId)
    }
}

@MainActor
final class RBWatchRecordingStoreTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("watch-store-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func manifestStore(writer: ((Data, URL) throws -> Void)? = nil) -> WatchManifestStore {
        WatchManifestStore(
            fileURL: root.appendingPathComponent("watch-index.json"),
            recordingsDirectory: root.appendingPathComponent("recordings", isDirectory: true),
            writer: writer
        )
    }

    private func makeStore(
        recorder: FakeWatchRecorder,
        transfer: FakeWatchTransfer,
        manifestStore: WatchManifestStore? = nil,
        now: @escaping () -> Date = { Date(timeIntervalSince1970: 1000) }
    ) -> WatchRecordingStore {
        WatchRecordingStore(
            manifestStore: manifestStore ?? self.manifestStore(),
            recorder: recorder,
            transfer: transfer,
            appVersion: "watch-test",
            durationInspector: { _ in 1.0 },
            now: now
        )
    }

    private func idString(_ id: UUID) -> String { id.uuidString.lowercased() }

    private func validRecord(id: UUID, state: WatchRecordingState, data: Data) throws -> WatchRecording {
        let name = "\(idString(id)).m4a"
        let directory = root.appendingPathComponent("recordings", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        return WatchRecording(
            localId: idString(id),
            conversationId: idString(UUID()),
            recordedAt: Date(timeIntervalSince1970: 100),
            fileName: name,
            fileSize: Int64(data.count),
            durationMs: 1000,
            sha256: try WatchAudioDigest.sha256(fileURL: directory.appendingPathComponent(name)),
            state: state,
            retryAttempt: 0,
            nextRetryAt: nil,
            lastError: nil,
            failureIsPermanent: false
        )
    }

    func testPermissionAndManifestFailuresNeverShowRecording() async {
        let deniedRecorder = FakeWatchRecorder()
        deniedRecorder.permission = false
        let denied = makeStore(recorder: deniedRecorder, transfer: FakeWatchTransfer())
        await denied.start()
        XCTAssertEqual(deniedRecorder.startCount, 0)
        XCTAssertFalse(denied.isRecorderRunning)
        XCTAssertNil(denied.activeRecording)
        XCTAssertEqual(denied.lastError, "microphone_permission_denied")

        let unwritableRecorder = FakeWatchRecorder()
        let unwritable = makeStore(
            recorder: unwritableRecorder,
            transfer: FakeWatchTransfer(),
            manifestStore: manifestStore(writer: { _, _ in throw WatchStoreTestError.injected })
        )
        await unwritable.start()
        XCTAssertEqual(unwritableRecorder.startCount, 0, "activeRecording 未持久化就不能触碰麦克风")
        XCTAssertFalse(unwritable.isRecorderRunning)
        XCTAssertNil(unwritable.activeRecording)
        XCTAssertEqual(unwritable.lastError, "manifest_write_failed")
    }

    func testActiveIsDurableBeforeRecorderStartAndRecorderFailureCleansUp() async throws {
        let recorder = FakeWatchRecorder()
        let transfer = FakeWatchTransfer()
        let store = makeStore(recorder: recorder, transfer: transfer)
        recorder.startError = WatchStoreTestError.injected
        recorder.onStart = { _ in
            let manifest = try store.manifestStore.load()
            XCTAssertNotNil(manifest.activeRecording)
        }
        await store.start()
        XCTAssertEqual(recorder.startCount, 1)
        XCTAssertFalse(store.isRecorderRunning)
        XCTAssertNil(store.activeRecording)
        XCTAssertTrue(store.recordings.isEmpty)
        XCTAssertEqual(store.lastError, "recorder_start_failed")
    }

    func testStartStopFinalizingAndActivatedQueue() async {
        let recorder = FakeWatchRecorder()
        let transfer = FakeWatchTransfer()
        let store = makeStore(recorder: recorder, transfer: transfer)
        let id = UUID()
        recorder.onStop = {
            let manifest = try? store.manifestStore.load()
            XCTAssertEqual(manifest?.activeRecording?.phase, .finalizing)
        }
        await store.start(localId: id)
        XCTAssertTrue(store.isRecorderRunning)
        XCTAssertEqual(store.activeRecording?.phase, .recording)
        store.stop()
        XCTAssertFalse(store.isRecorderRunning)
        XCTAssertEqual(store.recordings.first?.state, .pendingSync)
        XCTAssertEqual(transfer.enqueueCount, 0, "未 activated 不排队")
        store.connectivityDidActivate()
        XCTAssertEqual(transfer.enqueueCount, 1)
        XCTAssertEqual(store.recordings.first?.state, .queued)
        XCTAssertEqual(transfer.enqueuedMetadata.first?.fileName, "\(idString(id)).m4a")
        XCTAssertEqual(transfer.enqueuedMetadata.first?.deviceName, "Apple Watch")
    }

    func testRecordingAndFinalizingRecoverWithoutRestart() throws {
        for phase in [WatchRecordingState.recording, .finalizing] {
            let caseRoot = root.appendingPathComponent(phase.rawValue, isDirectory: true)
            try FileManager.default.createDirectory(at: caseRoot, withIntermediateDirectories: true)
            let previousRoot = root
            root = caseRoot
            defer { root = previousRoot }
            let id = UUID()
            let name = "\(idString(id)).m4a"
            let directory = root.appendingPathComponent("recordings", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(repeating: 7, count: 2048).write(to: directory.appendingPathComponent(name))
            let active = WatchActiveRecording(
                localId: idString(id), conversationId: idString(UUID()),
                recordedAt: Date(timeIntervalSince1970: 100), fileName: name, phase: phase
            )
            let manifests = manifestStore()
            try manifests.save(WatchManifest(activeRecording: active, recordings: []))
            let recorder = FakeWatchRecorder()
            let store = makeStore(recorder: recorder, transfer: FakeWatchTransfer(), manifestStore: manifests)
            XCTAssertEqual(recorder.startCount, 0)
            XCTAssertNil(store.activeRecording)
            XCTAssertEqual(store.recordings.count, 1)
            XCTAssertEqual(store.recordings.first?.state, .pendingSync)
        }
    }

    func testQueuedRecoveryUsesOutstandingAndPreAckCanRetry() async throws {
        let id = UUID()
        let data = Data(repeating: 9, count: 4096)
        let record = try validRecord(id: id, state: .queued, data: data)
        let manifests = manifestStore()
        try manifests.save(WatchManifest(activeRecording: nil, recordings: [record]))
        let recorder = FakeWatchRecorder()
        let transfer = FakeWatchTransfer()
        transfer.outstandingLocalIds = [idString(id)]
        let deduped = makeStore(recorder: recorder, transfer: transfer, manifestStore: manifests)
        deduped.connectivityDidActivate()
        XCTAssertEqual(transfer.enqueueCount, 0, "outstandingFileTransfers 相同 localId 不重复投递")
        XCTAssertEqual(deduped.recordings.first?.state, .queued)

        let lostTransfer = FakeWatchTransfer()
        let recovered = makeStore(recorder: recorder, transfer: lostTransfer, manifestStore: manifests)
        XCTAssertEqual(recovered.recordings.first?.state, .pendingSync, "pre-ack 且 outstanding 消失后允许补投")
        recovered.connectivityDidActivate()
        XCTAssertEqual(lostTransfer.enqueueCount, 1)
    }

    func testAckDigestAndEveryTerminalSequence() async {
        let recorder = FakeWatchRecorder()
        let transfer = FakeWatchTransfer()
        let store = makeStore(recorder: recorder, transfer: transfer)
        let id = UUID()
        await store.start(localId: id)
        store.stop()
        store.connectivityDidActivate()
        guard let digest = store.recordings.first?.sha256 else { return XCTFail("missing digest") }

        store.applyAck(WatchAudioAck(localId: idString(id), sha256: String(repeating: "0", count: 64), result: .stored))
        XCTAssertEqual(store.recordings.first?.state, .queued, "digest 不匹配不能改状态")

        store.applyAck(WatchAudioAck(localId: idString(id), sha256: digest, result: .retryLater, reason: "index_write_failed"))
        XCTAssertEqual(store.recordings.first?.state, .syncFailed)
        XCTAssertEqual(store.recordings.first?.retryAttempt, 1)
        XCTAssertEqual(store.recordings.first?.nextRetryAt, Date(timeIntervalSince1970: 1002))
        XCTAssertTrue(store.scheduledRetryLocalIds.contains(idString(id)))

        store.applyAck(WatchAudioAck(localId: idString(id), sha256: digest, result: .retryLater))
        XCTAssertEqual(store.recordings.first?.retryAttempt, 2)
        XCTAssertEqual(store.recordings.first?.nextRetryAt, Date(timeIntervalSince1970: 1004))

        store.applyAck(WatchAudioAck(localId: idString(id), sha256: digest, result: .rejected, reason: "conflict"))
        XCTAssertTrue(store.recordings.first?.failureIsPermanent == true)
        XCTAssertNil(store.recordings.first?.nextRetryAt)
        store.applyAck(WatchAudioAck(localId: idString(id), sha256: digest, result: .retryLater))
        XCTAssertTrue(store.recordings.first?.failureIsPermanent == true, "永久 rejected 不被迟到 retryLater 重新打开")
        XCTAssertNil(store.recordings.first?.nextRetryAt)

        store.applyAck(WatchAudioAck(localId: idString(id), sha256: digest, result: .stored))
        XCTAssertEqual(store.recordings.first?.state, .storedOnPhone)
        store.applyAck(WatchAudioAck(localId: idString(id), sha256: digest, result: .rejected))
        store.applyAck(WatchAudioAck(localId: idString(id), sha256: digest, result: .retryLater))
        XCTAssertEqual(store.recordings.first?.state, .storedOnPhone, "stored 后迟到失败 ack 不降级")
        store.applyAck(WatchAudioAck(localId: idString(id), sha256: digest, result: .stored))
        XCTAssertEqual(store.recordings.first?.state, .storedOnPhone)
    }

    func testTransientEnqueueFailureSchedulesAutomaticRetry() async {
        let recorder = FakeWatchRecorder()
        let transfer = FakeWatchTransfer()
        transfer.enqueueError = WatchStoreTestError.injected
        let store = makeStore(recorder: recorder, transfer: transfer)
        await store.start()
        store.stop()
        store.connectivityDidActivate()
        XCTAssertEqual(store.recordings.first?.state, .syncFailed)
        XCTAssertEqual(store.recordings.first?.failureIsPermanent, false)
        XCTAssertEqual(store.scheduledRetryLocalIds.count, 1)
    }

    func testSafeDeleteRequiresMatchingStoredDigestOrExplicitUnsafeConfirmation() async throws {
        let recorder = FakeWatchRecorder()
        let store = makeStore(recorder: recorder, transfer: FakeWatchTransfer())
        let id = UUID()
        await store.start(localId: id)
        store.stop()
        guard let record = store.recordings.first else { return XCTFail("missing record") }
        XCTAssertThrowsError(try store.delete(localId: idString(id), confirmUnsafe: false))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.manifestStore.recordingsDirectory.appendingPathComponent(record.fileName).path))

        store.applyAck(WatchAudioAck(localId: idString(id), sha256: record.sha256, result: .stored))
        try store.delete(localId: idString(id), confirmUnsafe: false)
        XCTAssertTrue(store.recordings.isEmpty)

        let second = UUID()
        await store.start(localId: second)
        store.stop()
        guard let pending = store.recordings.first else { return XCTFail("missing pending") }
        store.applyAck(WatchAudioAck(localId: idString(second), sha256: pending.sha256, result: .stored))
        let url = store.manifestStore.recordingsDirectory.appendingPathComponent(pending.fileName)
        try Data("changed".utf8).write(to: url, options: .atomic)
        XCTAssertThrowsError(try store.delete(localId: idString(second), confirmUnsafe: false))
        try store.delete(localId: idString(second), confirmUnsafe: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testCorruptManifestFailsClosed() async throws {
        try Data("not-json".utf8).write(to: root.appendingPathComponent("watch-index.json"), options: .atomic)
        let recorder = FakeWatchRecorder()
        let store = makeStore(recorder: recorder, transfer: FakeWatchTransfer())
        await store.start()
        XCTAssertEqual(recorder.startCount, 0)
        XCTAssertFalse(store.isRecorderRunning)
        XCTAssertEqual(store.lastError, "manifest_load_failed")
    }
}
