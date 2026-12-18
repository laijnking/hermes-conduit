import XCTest
@testable import Conduit

/// 卡片取回的本地链路：确定性 Ogg、原子入库、stub/aliases 对账、raw-only 恢复与不发下载。
@MainActor
final class CardIngestTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CardIngestTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    // MARK: - 夹具

    private var documents: URL { root.appendingPathComponent("App", isDirectory: true) }
    private var recordings: URL { documents.appendingPathComponent("recordings", isDirectory: true) }

    private func makeStore() -> RecordingStore {
        RecordingStore(documents: documents)
    }

    private func bootstrappedConnect(_ store: CardStore, _ descriptor: CardDescriptor) async {
        if !store.hasBootstrapped {
            store.startupRecoveryTask = Task {}
            store.bootstrap()
            _ = await waitUntil { store.hasBootstrapped }
        }
        await store.connect(descriptor)
        // linkState 在 BLE 就绪后立即变 connected；status/list 在后台任务里查询，
        // 必须等第一次查询落地，否则后面的断言/录音会被晚到的空列表覆盖。
        _ = await waitUntil(timeout: 5) { store.status != nil }
    }

    private func makeDefaults(_ name: String = UUID().uuidString) -> UserDefaults {
        let suite = "CardIngestTests-\(name)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        defaults.set(false, forKey: CardFetchEngine.enabledKey)
        return defaults
    }

    private func makeEnvironment() -> CardFetchEnvironment {
        CardFetchEnvironment(
            isCharging: true,
            freeDiskBytes: 100_000_000_000,
            now: Date.init,
            sleep: { _ in },
            refresh: { _ in }
        )
    }

    private func writeRaw(_ name: String, data: Data) throws -> URL {
        let dir = CardRawStorage.directory(documents: documents)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try data.write(to: url, options: [.atomic])
        return url
    }

    private func makeStub(
        serial: String = "SL5A2026A1234",
        cardName: String,
        rawFileName: String,
        byteCount: Int64,
        status: CardMetaStub.Status = .complete,
        sha: String? = nil,
        frameSize: Int? = 40
    ) -> CardMetaStub {
        CardMetaStub(
            serial: serial,
            cardName: cardName,
            byteCount: byteCount,
            rawSHA256: sha,
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
            status: status,
            nameSource: .card,
            aliases: [],
            rawFileName: rawFileName,
            frameSize: frameSize
        )
    }

    /// 40 字节一个合法 Opus 包（config=15 → 480 采样，code=0 → 1 帧）。
    private let validRaw = Data(repeating: 0x78, count: 40)

    private func realRawURL() -> URL? {
        let path = "/Users/liuaj/Documents/Project/录音豆-card-v0/work/card-real/gatt-raw"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return nil }
        guard let name = names.filter({ $0.hasSuffix(".opus") }).sorted().first else { return nil }
        return URL(fileURLWithPath: path).appendingPathComponent(name)
    }

    // MARK: - 确定性 Ogg

    func testOggIsDeterministicForSameRawAndFrameSize() throws {
        let rawURL = try writeRaw("CARD_A.opus", data: validRaw)
        let stub = makeStub(cardName: "CARD_A.opus", rawFileName: "CARD_A.opus", byteCount: 40)

        let first = try CardIngestService.makeArtifact(
            rawURL: rawURL, stub: stub, frameSize: 40, recordingsDirectory: recordings
        )
        let firstBytes = try Data(contentsOf: first.oggURL)
        let second = try CardIngestService.makeArtifact(
            rawURL: rawURL, stub: stub, frameSize: 40, recordingsDirectory: recordings
        )
        let secondBytes = try Data(contentsOf: second.oggURL)

        XCTAssertEqual(first.localId, second.localId)
        XCTAssertEqual(firstBytes, secondBytes)
        XCTAssertTrue(first.fileName.hasSuffix(".ogg"))
        XCTAssertEqual(first.rawSHA256, CardIngestService.sha256Hex(validRaw))
    }

    func testRealRawProducesStableOggBytes() throws {
        guard let source = realRawURL() else {
            throw XCTSkip("真实 raw 目录不存在，跳过真机字节回归")
        }
        let data = try Data(contentsOf: source)
        XCTAssertEqual(data.count % 40, 0)
        let rawURL = try writeRaw("CARD_REAL.opus", data: data)
        let stub = makeStub(
            cardName: "CARD_REAL.opus",
            rawFileName: "CARD_REAL.opus",
            byteCount: Int64(data.count),
            sha: CardIngestService.sha256Hex(data)
        )
        let first = try CardIngestService.makeArtifact(
            rawURL: rawURL, stub: stub, frameSize: 40, recordingsDirectory: recordings
        )
        let firstBytes = try Data(contentsOf: first.oggURL)
        let second = try CardIngestService.makeArtifact(
            rawURL: rawURL, stub: stub, frameSize: 40, recordingsDirectory: recordings
        )
        let secondBytes = try Data(contentsOf: second.oggURL)
        XCTAssertEqual(firstBytes, secondBytes)
        XCTAssertEqual(CardIngestService.sha256Hex(firstBytes), CardIngestService.sha256Hex(secondBytes))
    }

    func testLocalIdIsUUIDv5AndIncludesFrameSize() {
        let sha = CardIngestService.sha256Hex(validRaw)
        let id = CardIngestService.localId(
            serial: "SL5A", cardName: "CARD_A.opus", byteCount: 40, rawSHA256: sha, frameSize: 40
        )
        XCTAssertEqual(id.uuidString.count, 36)
        // version nibble = 5，variant 10xx → 8/9/a/b。
        let chars = Array(id.uuidString)
        XCTAssertEqual(chars[14], "5")
        XCTAssertTrue(["8", "9", "a", "b", "A", "B"].contains(String(chars[19])))
        let again = CardIngestService.localId(
            serial: "SL5A", cardName: "CARD_A.opus", byteCount: 40, rawSHA256: sha, frameSize: 40
        )
        XCTAssertEqual(id, again)
        let otherFrame = CardIngestService.localId(
            serial: "SL5A", cardName: "CARD_A.opus", byteCount: 40, rawSHA256: sha, frameSize: 80
        )
        XCTAssertNotEqual(id, otherFrame)
    }

    // MARK: - 原子索引与幂等入库

    // MARK: - localState / 本地命中

    func testApplyCardFilesMapsCompleteAndIngested() async throws {
        let store = CardStore(
            stepDelay: 1_000_000,
            defaults: makeDefaults(),
            fetchEnvironment: makeEnvironment(),
            isMock: true,
            documents: documents
        )
        // 收紧后 .complete 的 stub 必须同卡（serial 对得上）才认领。
        await bootstrappedConnect(store, MockCardDevice.defaultDescriptor)
        try CardIngestService.writeStub(
            makeStub(cardName: "CARD_READY.opus", rawFileName: "CARD_READY.opus", byteCount: 40),
            documents: documents
        )
        try CardIngestService.writeStub(
            makeStub(cardName: "CARD_DONE.opus", rawFileName: "CARD_DONE.opus", byteCount: 40, status: .ingested),
            documents: documents
        )
        let files = [
            CardFile(id: "a", name: "CARD_READY.opus", recordedAt: Date(), durationMs: 20, byteCount: 40, state: .onCard, progress: 0),
            CardFile(id: "b", name: "CARD_DONE.opus", recordedAt: Date(), durationMs: 20, byteCount: 40, state: .onCard, progress: 0),
            CardFile(id: "c", name: "CARD_NEW.opus", recordedAt: Date(), durationMs: 20, byteCount: 40, state: .onCard, progress: 0)
        ]
        let mapped = store.applyCardFiles(files)
        XCTAssertEqual(mapped[0].localState, .rawReady)
        XCTAssertEqual(mapped[0].displayTitle, "已在本机，待入库")
        XCTAssertFalse(mapped[0].isSelectable)
        XCTAssertEqual(mapped[1].localState, .ingested)
        XCTAssertEqual(mapped[1].displayTitle, "已入库")
        XCTAssertEqual(mapped[2].localState, .none)
        XCTAssertTrue(mapped[2].isSelectable)
    }

    func testFetchSkipsLocalHitsWithoutEnqueuing() async throws {
        let store = CardStore(
            stepDelay: 1_000_000,
            defaults: makeDefaults(),
            fetchEnvironment: makeEnvironment(),
            isMock: true,
            documents: documents
        )
        // mock-31s 是卡片上的文件（62_000 字节）；先把 raw 元数据落在本机，再连接。
        try CardIngestService.writeStub(
            makeStub(
                cardName: "CARD_20261123_104210.opus",
                rawFileName: "CARD_20261123_104210.opus",
                byteCount: 62_000
            ),
            documents: documents
        )
        await bootstrappedConnect(store, MockCardDevice.defaultDescriptor)
        XCTAssertTrue(store.linkState.isConnected)

        let refreshed = try XCTUnwrap(store.files.first(where: { $0.id == "mock-31s" }))
        XCTAssertEqual(refreshed.localState, .rawReady)
        // filesOnCardCount 只数还没在本机的文件：mock-1204 一个。
        XCTAssertEqual(store.filesOnCardCount, 1)

        let pendingBefore = store.fetch.pending.count
        await store.fetch("mock-31s")
        XCTAssertEqual(store.fetch.pending.count, pendingBefore)
        XCTAssertEqual(store.errorMessage, "这个文件已在本机，无需重新取回。")

        await store.fetchAll()
        // 全部取回只会补上真正还没在本机的 mock-1204，不会再排本地命中的 mock-31s。
        XCTAssertFalse(store.fetch.pending.contains { $0.name == "CARD_20261123_104210.opus" })
    }

    // MARK: - retryIngest 绝不下载

    @MainActor
    private final class CountingDevice: CardDevice {
        let descriptor: CardDescriptor
        var downloadCount = 0
        var files: [CardFile]
        var stopFile: CardFile?

        init(descriptor: CardDescriptor, files: [CardFile], stopFile: CardFile? = nil) {
            self.descriptor = descriptor
            self.files = files
            self.stopFile = stopFile
        }

        func connect() async throws {}
        func status() async throws -> CardDeviceStatus {
            CardDeviceStatus(
                name: descriptor.name,
                serial: descriptor.serial,
                firmware: "1.0",
                battery: 80,
                freeBytes: 1_000_000
            )
        }
        func listFiles() async throws -> [CardFile] { files }
        func startRecord() async throws {}
        func pauseRecord() async throws {}
        func resumeRecord() async throws {}
        func stopRecord() async throws -> CardFile {
            guard let stopFile else { throw CardDeviceError.failed("未实现") }
            files.insert(stopFile, at: 0)
            return stopFile
        }
        func download(fileId: String, progress: @escaping @MainActor (Double) -> Void) async throws -> Int64 {
            downloadCount += 1
            return 0
        }
        func delete(fileId: String) async throws {}
        func disconnect() {}
    }

    func testRetryIngestNeverDownloads() async throws {
        let rawName = "CARD_RETRY.opus"
        let rawURL = try writeRaw(rawName, data: validRaw)
        let sha = CardIngestService.sha256Hex(validRaw)
        try CardIngestService.writeStub(
            makeStub(cardName: rawName, rawFileName: rawName, byteCount: 40, sha: sha),
            documents: documents
        )
        let file = CardFile(
            id: "retry-1",
            name: rawName,
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
            durationMs: 20,
            byteCount: 40,
            state: .onCard,
            progress: 0
        )
        let descriptor = CardDescriptor(
            id: "00008110-001A01903661801E",
            name: "A5 录音卡",
            serial: "SL5A2026A1234",
            rssi: -40
        )
        let device = CountingDevice(descriptor: descriptor, files: [file])
        let store = CardStore(
            stepDelay: 1_000_000,
            defaults: makeDefaults(),
            fetchEnvironment: makeEnvironment(),
            isMock: false,
            deviceFactory: { _ in device },
            documents: documents
        )
        var ingested: [UUID] = []
        var artifacts: [CardIngestArtifact] = []
        var armed = false
        var autoAttempts = 0
        store.ingestCardFile = { artifact in
            if !armed {
                autoAttempts += 1
                throw CardIngestError.indexWriteFailed("test not armed")
            }
            ingested.append(artifact.localId)
            artifacts.append(artifact)
            return artifact.localId
        }
        store.fetch.setForeground(true)
        await bootstrappedConnect(store, descriptor)
        XCTAssertTrue(store.linkState.isConnected)
        // absorbCardFiles 会在连接后自动重试 rawReady 行一次；先让它落空（不影响本地 raw），
        // 再开闸手动 retryIngest，确保计数只来自手动重试。
        _ = await waitUntil(timeout: 3) { autoAttempts >= 1 }
        let ready = try XCTUnwrap(store.files.first(where: { $0.id == "retry-1" }))
        XCTAssertEqual(ready.localState, .rawReady)
        armed = true

        await store.retryIngest(ready)

        XCTAssertEqual(device.downloadCount, 0)
        XCTAssertEqual(ingested.count, 1)
        XCTAssertEqual(ingested.first, CardIngestService.localId(
            serial: "SL5A2026A1234",
            cardName: rawName,
            byteCount: 40,
            rawSHA256: sha,
            frameSize: 40
        ))
        XCTAssertEqual(try Data(contentsOf: rawURL), validRaw)
        XCTAssertEqual(CardIngestService.sha256Hex(try Data(contentsOf: rawURL)), sha)
        // 恢复任务必须把 stub 的完整元数据带进入库 artifact，而不是只给名字/字节数。
        XCTAssertEqual(artifacts.first?.stub.serial, "SL5A2026A1234")
        XCTAssertEqual(artifacts.first?.stub.cardName, rawName)
        XCTAssertEqual(artifacts.first?.stub.rawFileName, rawName)
        XCTAssertEqual(artifacts.first?.stub.rawSHA256, sha)
        XCTAssertEqual(artifacts.first?.stub.frameSize, 40)
        XCTAssertEqual(artifacts.first?.stub.nameSource, .card)
    }

    @MainActor

    private func waitUntil(
        timeout: TimeInterval = 3,
        _ condition: @escaping @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return condition()
    }

    func testBootstrapSuccessClearsStartupRecoveryTask() async {
        let store = CardStore(
            stepDelay: 1_000_000,
            defaults: makeDefaults(),
            fetchEnvironment: makeEnvironment(),
            isMock: false,
            documents: documents
        )
        store.startupRecoveryTask = Task {}
        store.bootstrap()

        let done = await waitUntil { store.hasBootstrapped }
        XCTAssertTrue(done)
        XCTAssertNil(store.startupRecoveryTask)
        XCTAssertNil(store.bootstrapError)
        XCTAssertNil(store.startupRecoveryMessage)
    }

    func testRetryBootstrapClearsErrorAndRebuildsFromFactory() async {
        let store = CardStore(
            stepDelay: 1_000_000,
            defaults: makeDefaults(),
            fetchEnvironment: makeEnvironment(),
            isMock: false,
            documents: documents
        )
        store.startupRecoveryTask = Task {
            throw NSError(domain: "CardIngestTests", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "首次恢复失败"
            ])
        }
        store.bootstrap()
        let failed = await waitUntil { store.bootstrapError != nil }
        XCTAssertTrue(failed)
        XCTAssertFalse(store.hasBootstrapped)
        XCTAssertNotNil(store.startupRecoveryMessage)

        var factoryCalls = 0
        store.startupRecoveryFactory = { factoryCalls += 1 }
        store.retryBootstrap()
        let recovered = await waitUntil { store.hasBootstrapped }
        XCTAssertTrue(recovered)
        XCTAssertEqual(factoryCalls, 1)
        XCTAssertNil(store.bootstrapError)
        XCTAssertNil(store.startupRecoveryTask)
        XCTAssertNil(store.startupRecoveryMessage)
    }

    func testStopCaptureAppliesExistingStubWithoutRefetch() async throws {
        let newFile = CardFile(
            id: "stop-1",
            name: "CARD_STOP.opus",
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
            durationMs: 20,
            byteCount: 40,
            state: .onCard,
            progress: 0
        )
        try CardIngestService.writeStub(
            makeStub(cardName: "CARD_STOP.opus", rawFileName: "CARD_STOP.opus", byteCount: 40),
            documents: documents
        )
        let descriptor = CardDescriptor(
            id: "00008110-001A-0190-3661-801E00000000",
            name: "A5 录音卡",
            serial: "SL5A2026A1234",
            rssi: -40
        )
        let device = CountingDevice(descriptor: descriptor, files: [], stopFile: newFile)
        let store = CardStore(
            stepDelay: 1_000_000,
            defaults: makeDefaults(),
            fetchEnvironment: makeEnvironment(),
            isMock: false,
            deviceFactory: { _ in device },
            documents: documents
        )
        await bootstrappedConnect(store, descriptor)
        await store.startCapture()
        await store.stopCapture()

        let stopped = try XCTUnwrap(store.files.first(where: { $0.id == "stop-1" }))
        XCTAssertEqual(stopped.localState, .rawReady)
        XCTAssertEqual(store.filesOnCardCount, 0)
        XCTAssertFalse(store.fetch.pending.contains { $0.name == "CARD_STOP.opus" })
    }

    func testPendingStopBlocksStartAndClearsMarkerOnStop() async throws {
        let defaults = makeDefaults()
        defaults.set(true, forKey: CardStore.pendingStopKey)
        let newFile = CardFile(
            id: "pending-1",
            name: "note20261218-150000.opus",
            recordedAt: Date(timeIntervalSince1970: 1_800_000_000),
            durationMs: 20,
            byteCount: 40,
            state: .onCard,
            progress: 0
        )
        let descriptor = CardDescriptor(
            id: "00008110-001A-0190-3661-801E00000000",
            name: "A5 录音卡",
            serial: "SL5A2026A1234",
            rssi: -40
        )
        let device = CountingDevice(descriptor: descriptor, files: [], stopFile: newFile)
        let store = CardStore(
            stepDelay: 1_000_000,
            defaults: defaults,
            fetchEnvironment: makeEnvironment(),
            isMock: false,
            deviceFactory: { _ in device },
            documents: documents
        )
        XCTAssertTrue(store.cardMayStillBeRecording)
        await bootstrappedConnect(store, descriptor)
        await store.startCapture()
        XCTAssertEqual(store.captureState, .idle)
        XCTAssertEqual(store.errorMessage, RBCardText.c43)

        await store.stopPendingCapture()
        XCTAssertFalse(store.cardMayStillBeRecording)
        XCTAssertFalse(defaults.bool(forKey: CardStore.pendingStopKey))
        XCTAssertNil(store.errorMessage)
        XCTAssertTrue(store.files.contains { $0.name == newFile.name })
    }

    func testRecoverRawOnlyScansLegacyCompleteAndSkipsIngested() async throws {
        let legacyRaw = "LOCAL_CHOICE.opus"
        try writeRaw(legacyRaw, data: validRaw)
        var legacy = makeStub(cardName: legacyRaw, rawFileName: legacyRaw, byteCount: 40)
        legacy.nameSource = .legacyLocal
        legacy.aliases = ["CARD_OLD.opus"]
        try CardIngestService.writeStub(legacy, documents: documents)

        let doneRaw = "CARD_DONE_RAW.opus"
        try writeRaw(doneRaw, data: validRaw)
        try CardIngestService.writeStub(
            makeStub(
                cardName: doneRaw,
                rawFileName: doneRaw,
                byteCount: 40,
                status: .ingested
            ),
            documents: documents
        )

        let store = CardStore(
            stepDelay: 1_000_000,
            defaults: makeDefaults(),
            fetchEnvironment: makeEnvironment(),
            isMock: false,
            documents: documents
        )
        await store.recoverRawOnlyTasks()

        let legacyTask = store.fetch.pending.first {
            $0.identity == CardFetchEngine.recoveredIdentity(fileName: legacyRaw)
        }
        XCTAssertNotNil(legacyTask)
        XCTAssertEqual(legacyTask?.origin, .recoveredRaw)
        XCTAssertEqual(legacyTask?.recoveredMeta?.nameSource, .legacyLocal)
        XCTAssertEqual(legacyTask?.recoveredMeta?.aliases, ["CARD_OLD.opus"])
        XCTAssertFalse(
            store.fetch.pending.contains {
                $0.identity == CardFetchEngine.recoveredIdentity(fileName: doneRaw)
            }
        )
    }

    func testRememberBindingStoresMACWhenPeripheralIDIsUUID() async {
        let defaults = makeDefaults()
        let uuid = "00008110-001A-0190-3661-801E00000000"
        let descriptor = CardDescriptor(
            id: uuid,
            name: "A5 录音卡",
            serial: "AA:BB:CC:DD:EE:FF",
            rssi: -40
        )
        let device = CountingDevice(descriptor: descriptor, files: [])
        let store = CardStore(
            stepDelay: 1_000_000,
            defaults: defaults,
            fetchEnvironment: makeEnvironment(),
            isMock: false,
            deviceFactory: { _ in device },
            documents: documents
        )
        await bootstrappedConnect(store, descriptor)

        let binding = CardBindingStore.load(defaults)
        XCTAssertEqual(binding?.peripheralUUID, uuid)
        XCTAssertEqual(binding?.address, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(defaults.string(forKey: CardBindingStore.peripheralKey), uuid)
    }

    // MARK: - CardKit 新协议

    func testDescriptorRecognizesMACAndPeripheralUUID() {
        let mac = CardDescriptor(id: "AA:BB:CC:DD:EE:FF", name: "A5", serial: "SL5A", rssi: -40)
        XCTAssertTrue(mac.isMACAddress)
        XCTAssertFalse(mac.isPeripheralUUID)
        let uuid = CardDescriptor(
            id: "00008110-001A-0190-3661-801E00000000", name: "A5", serial: "SL5A", rssi: -40
        )
        XCTAssertTrue(uuid.isPeripheralUUID)
        XCTAssertFalse(uuid.isMACAddress)
    }

    func testMockDeviceConnectIsNoOpAndDownloadOnlyReportsProgress() async throws {
        let device = MockCardDevice(descriptor: MockCardDevice.defaultDescriptor, stepDelay: 1_000_000)
        try await device.connect()
        let files = try await device.listFiles()
        let target = try XCTUnwrap(files.first(where: { $0.state.isOnCard }))
        var progress: [Double] = []
        try await device.download(fileId: target.id) { progress.append($0) }
        XCTAssertFalse(progress.isEmpty)
        XCTAssertEqual(progress.last, 1)
    }
}