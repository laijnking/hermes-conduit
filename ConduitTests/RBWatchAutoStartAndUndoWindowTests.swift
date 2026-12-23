import XCTest
@testable import Conduit

@MainActor
private final class AutoStartFakeRecorder: WatchRecorderControlling {
    var permission = true
    var isRecording = false
    var startCount = 0
    var stopCount = 0
    var payload = Data(repeating: 0x42, count: 2048)

    func requestPermission() async -> Bool { permission }

    func start(fileURL: URL) throws {
        startCount += 1
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try payload.write(to: fileURL, options: .atomic)
        isRecording = true
    }

    func stop() throws {
        stopCount += 1
        isRecording = false
    }
}

@MainActor
private final class AutoStartFakeTransfer: WatchFileTransferring {
    var outstandingLocalIds: Set<String> = []
    var enqueueCount = 0

    func activate() {}

    func enqueue(fileURL: URL, metadata: WatchAudioMetadata) throws {
        enqueueCount += 1
        outstandingLocalIds.insert(metadata.localId)
    }
}

/// 方案 43 §6-S2：打开即录的判定与 3 秒撤销窗口都是纯函数，这里锁住边界；
/// 撤销的落盘行为（不留文件、不入队、不动历史）用真实临时目录验证。
@MainActor
final class RBWatchAutoStartAndUndoWindowTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1_000)
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("watch-autostart-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    // MARK: - 3 秒撤销窗口

    func testUndoWindowStaysOpenForThreeSecondsThenCloses() {
        XCTAssertTrue(WatchUndoWindow.isOpen(openedAt: epoch, now: epoch), "刚起录那一瞬间必须开着")
        XCTAssertTrue(WatchUndoWindow.isOpen(openedAt: epoch, now: epoch.addingTimeInterval(0.5)))
        XCTAssertTrue(WatchUndoWindow.isOpen(openedAt: epoch, now: epoch.addingTimeInterval(2.99)))
        XCTAssertFalse(WatchUndoWindow.isOpen(openedAt: epoch, now: epoch.addingTimeInterval(3)), "满 3 秒即关闭")
        XCTAssertFalse(WatchUndoWindow.isOpen(openedAt: epoch, now: epoch.addingTimeInterval(30)))
        XCTAssertTrue(
            WatchUndoWindow.isOpen(openedAt: epoch, now: epoch.addingTimeInterval(-0.2)),
            "界面时钟还没推进时（now 比 openedAt 早）窗口不能提前关掉"
        )
    }

    func testUndoWindowRemainingSecondsCountsDownToZero() {
        XCTAssertEqual(WatchUndoWindow.remainingSeconds(openedAt: epoch, now: epoch), 3)
        XCTAssertEqual(WatchUndoWindow.remainingSeconds(openedAt: epoch, now: epoch.addingTimeInterval(0.4)), 3)
        XCTAssertEqual(WatchUndoWindow.remainingSeconds(openedAt: epoch, now: epoch.addingTimeInterval(1.0)), 2)
        XCTAssertEqual(WatchUndoWindow.remainingSeconds(openedAt: epoch, now: epoch.addingTimeInterval(2.2)), 1)
        XCTAssertEqual(WatchUndoWindow.remainingSeconds(openedAt: epoch, now: epoch.addingTimeInterval(3.0)), 0)
        XCTAssertEqual(WatchUndoWindow.remainingSeconds(openedAt: epoch, now: epoch.addingTimeInterval(9.0)), 0)
    }

    // MARK: - 是否应自动起录

    func testAutoStartOnlyWhenIdleAndPermissionNotDenied() {
        XCTAssertTrue(makeAutoStartDecision())
        XCTAssertFalse(makeAutoStartDecision(isRecorderRunning: true), "已在录（后台抢救回来）不得重复起录")
        XCTAssertFalse(makeAutoStartDecision(isFinalizing: true), "保存中不得起录")
        XCTAssertFalse(makeAutoStartDecision(hasActiveRecording: true), "还有未完成的段（恢复中）不得起录")
        XCTAssertFalse(
            makeAutoStartDecision(lastError: WatchAutoStartPolicy.permissionDeniedErrorCode),
            "权限被拒后不再自动起录，避免每次抬手都撞系统询问"
        )
        XCTAssertTrue(makeAutoStartDecision(lastError: "recorder_start_failed"), "其它历史错误不阻断下次打开即录")
    }

    func testAutoStartYieldsToRecentStopIntent() {
        let stopJustNow = epoch.addingTimeInterval(-2)
        XCTAssertFalse(
            makeAutoStartDecision(lastStopIntentAt: stopJustNow),
            "刚点过「停止录音」意图又打开 App，不能反过来起录"
        )
        let stopLongAgo = epoch.addingTimeInterval(-WatchAutoStartPolicy.stopIntentSuppression - 1)
        XCTAssertTrue(makeAutoStartDecision(lastStopIntentAt: stopLongAgo), "压制窗口外恢复正常打开即录")
        XCTAssertTrue(makeAutoStartDecision(lastStopIntentAt: nil))
    }

    private func makeAutoStartDecision(
        isRecorderRunning: Bool = false,
        isFinalizing: Bool = false,
        hasActiveRecording: Bool = false,
        lastError: String? = nil,
        lastStopIntentAt: Date? = nil
    ) -> Bool {
        WatchAutoStartPolicy.shouldAutoStart(
            isRecorderRunning: isRecorderRunning,
            isFinalizing: isFinalizing,
            hasActiveRecording: hasActiveRecording,
            lastError: lastError,
            lastStopIntentAt: lastStopIntentAt,
            now: epoch
        )
    }

    // MARK: - 撤销：停止并丢弃这一段

    func testDiscardLeavesNoFileAndNeverQueuesForUpload() async throws {
        let recorder = AutoStartFakeRecorder()
        let transfer = AutoStartFakeTransfer()
        let store = makeStore(recorder: recorder, transfer: transfer)
        let id = UUID()
        await store.start(localId: id)
        XCTAssertTrue(store.isRecorderRunning)
        let url = store.manifestStore.recordingsDirectory.appendingPathComponent("\(id.uuidString.lowercased()).m4a")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        XCTAssertTrue(store.discardActiveRecording())

        XCTAssertFalse(store.isRecorderRunning)
        XCTAssertEqual(recorder.stopCount, 1)
        XCTAssertNil(store.activeRecording, "撤销后不能留下未完成的段")
        XCTAssertTrue(store.recordings.isEmpty, "撤销的段不写进历史录音")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "撤销必须删掉音频文件")
        XCTAssertNil(store.lastError)
        XCTAssertNil(try store.manifestStore.load().activeRecording, "manifest 里的 activeRecording 也要清掉")

        store.connectivityDidActivate()
        XCTAssertEqual(transfer.enqueueCount, 0, "撤销的段不排队上传")
        XCTAssertTrue(transfer.outstandingLocalIds.isEmpty)
    }

    func testDiscardKeepsExistingRecordingsAndOnlyQueuesThem() async throws {
        let recorder = AutoStartFakeRecorder()
        let transfer = AutoStartFakeTransfer()
        let store = makeStore(recorder: recorder, transfer: transfer)
        let kept = UUID()
        await store.start(localId: kept)
        store.stop()
        XCTAssertEqual(store.recordings.count, 1)

        let discarded = UUID()
        await store.start(localId: discarded)
        XCTAssertTrue(store.discardActiveRecording())

        XCTAssertEqual(store.recordings.map(\.localId), [kept.uuidString.lowercased()], "已有历史录音不受影响")
        store.connectivityDidActivate()
        XCTAssertEqual(transfer.enqueueCount, 1)
        XCTAssertEqual(transfer.outstandingLocalIds, [kept.uuidString.lowercased()], "只有历史录音进上传队列")
    }

    func testDiscardWithoutActiveRecordingIsNoOp() {
        let recorder = AutoStartFakeRecorder()
        let store = makeStore(recorder: recorder, transfer: AutoStartFakeTransfer())
        XCTAssertFalse(store.discardActiveRecording())
        XCTAssertEqual(recorder.stopCount, 0)
        XCTAssertTrue(store.recordings.isEmpty)
    }

    // MARK: - helpers

    private func makeStore(recorder: AutoStartFakeRecorder, transfer: AutoStartFakeTransfer) -> WatchRecordingStore {
        WatchRecordingStore(
            manifestStore: WatchManifestStore(
                fileURL: root.appendingPathComponent("watch-index.json"),
                recordingsDirectory: root.appendingPathComponent("recordings", isDirectory: true)
            ),
            recorder: recorder,
            transfer: transfer,
            appVersion: "watch-test",
            durationInspector: { _ in 1.0 },
            now: { Date(timeIntervalSince1970: 1_000) }
        )
    }
}
