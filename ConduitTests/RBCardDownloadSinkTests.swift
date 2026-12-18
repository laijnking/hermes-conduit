import XCTest
@testable import Conduit

/// 取回落盘/进度门/看门狗/帧状态机的纯逻辑测试（模拟器可跑，不依赖 CARD_SDK）。
@MainActor
final class CardDownloadSinkTests: XCTestCase {
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_700_000_000)
        func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
    }

    private func makeRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CardDownloadSinkTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func size(_ url: URL) -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? -1
    }

    private func pattern(_ count: Int, seed: UInt8 = 0) -> Data {
        Data((0..<count).map { UInt8(($0 + Int(seed)) % 251) })
    }

    private func makeStream(
        url: URL,
        expected: Int64,
        resumeOffset: Int64? = nil,
        frameSize: Int? = 40,
        clock: Clock
    ) throws -> CardDownloadStream {
        let stream = try CardDownloadStream(
            url: url,
            expectedBytes: expected,
            resumeOffset: resumeOffset,
            frameSize: frameSize,
            now: { clock.now }
        )
        stream.log = { _ in }
        return stream
    }

    // MARK: - Sink

    func testSinkResumesAfterClose() throws {
        let url = try makeRoot().appendingPathComponent("a.opus")
        let sink = try CardDownloadSink(url: url, expectedBytes: 1_000, resumeOffset: nil)
        try sink.append(pattern(100))
        try sink.flushSync()
        XCTAssertEqual(sink.receivedBytes, 100)
        sink.close()
        XCTAssertEqual(size(url), 100)

        let resumed = try CardDownloadSink(url: url, expectedBytes: 1_000, resumeOffset: 100)
        XCTAssertEqual(resumed.receivedBytes, 100)
        try resumed.append(pattern(50, seed: 9))
        try resumed.flushSync()
        resumed.close()
        XCTAssertEqual(size(url), 150)
        XCTAssertEqual(resumed.receivedBytes, 150)

        XCTAssertThrowsError(try CardDownloadSink(url: url, expectedBytes: 1_000, resumeOffset: 90)) { error in
            XCTAssertEqual(error as? CardDownloadSinkError, .resumeMismatch(expected: 90, actual: 150))
        }
    }

    func testSinkRejectsOverrunWithoutAppending() throws {
        let url = try makeRoot().appendingPathComponent("b.opus")
        let sink = try CardDownloadSink(url: url, expectedBytes: 100, resumeOffset: nil)
        try sink.append(pattern(60))
        XCTAssertThrowsError(try sink.append(pattern(60, seed: 3))) { error in
            guard case .overrun = error as? CardDownloadSinkError else {
                return XCTFail("expected overrun, got \(error)")
            }
        }
        XCTAssertEqual(sink.receivedBytes, 60)
        try sink.flushSync()
        sink.close()
        XCTAssertEqual(size(url), 60)
    }

    func testSinkHandlesFullLongRecordingAcrossResume() throws {
        // 19,899,240 B = 497,481 × 40 B，正好是用户 2h45m 会议录音的标称大小。
        let expected: Int64 = 19_899_240
        let frame = pattern(40, seed: 7)
        let totalFrames = Int(expected / 40)
        XCTAssertEqual(totalFrames, 497_481)
        let half = totalFrames / 2

        let url = try makeRoot().appendingPathComponent("long.opus")
        let first = try CardDownloadSink(url: url, expectedBytes: expected, resumeOffset: nil)
        for _ in 0..<half { try first.append(frame) }
        try first.flushSync()
        first.close()
        XCTAssertEqual(size(url), Int64(half * 40))
        XCTAssertEqual(first.receivedBytes, Int64(half * 40))

        // 模拟杀 App 后按本地字节续传，剩余一半继续写同一文件。
        let second = try CardDownloadSink(
            url: url,
            expectedBytes: expected,
            resumeOffset: Int64(half * 40)
        )
        for _ in half..<totalFrames { try second.append(frame) }
        try second.flushSync()
        second.close()
        XCTAssertEqual(second.receivedBytes, expected)
        XCTAssertEqual(size(url), expected)

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(expected - 40))
        let tail = try handle.read(upToCount: 40)
        XCTAssertEqual(tail, frame)
    }

    // MARK: - 进度门

    func testProgressGateThrottlesSmallSteps() throws {
        let clock = Clock()
        let gate = CardDownloadProgressGate(expectedBytes: 400_000, now: { clock.now })
        XCTAssertEqual(gate.minimumDelta, 65_536)
        XCTAssertEqual(try XCTUnwrap(gate.begin(receivedBytes: 100)), 100.0 / 400_000, accuracy: 0.000001)
        XCTAssertNil(gate.update(receivedBytes: 110))
        XCTAssertNil(gate.update(receivedBytes: 1_000))
        clock.advance(0.6)
        XCTAssertEqual(try XCTUnwrap(gate.update(receivedBytes: 1_100)), 1_100.0 / 400_000, accuracy: 0.000001)
        clock.advance(0.1)
        XCTAssertNil(gate.update(receivedBytes: 65_000))
        XCTAssertEqual(try XCTUnwrap(gate.update(receivedBytes: 66_700)), 66_700.0 / 400_000, accuracy: 0.000001)
        XCTAssertEqual(gate.forceCompletion(), 1.0)
        XCTAssertEqual(gate.forceCurrent(receivedBytes: 200_000), 0.5)
        XCTAssertGreaterThanOrEqual(gate.reportCount, 2)
    }

    func testProgressGateBeginSkipsZeroOnFreshDownload() {
        let clock = Clock()
        let gate = CardDownloadProgressGate(expectedBytes: 1_000, now: { clock.now })
        XCTAssertNil(gate.begin(receivedBytes: 0))
        XCTAssertEqual(gate.forceCompletion(), 1.0)
    }

    // MARK: - 看门狗

    func testWatchdogFiresOnceAfterInactivity() {
        let clock = Clock()
        let watchdog = CardDownloadWatchdog(now: { clock.now }, queue: .main)
        var fired = 0
        watchdog.start { fired += 1 }
        clock.advance(29)
        XCTAssertFalse(watchdog.checkExpired())
        clock.advance(2)
        XCTAssertTrue(watchdog.checkExpired())
        watchdog.fireIfExpired()
        watchdog.fireIfExpired()
        XCTAssertEqual(fired, 1)

        watchdog.touch()
        clock.advance(20)
        XCTAssertFalse(watchdog.checkExpired())
        watchdog.cancel()
        clock.advance(100)
        XCTAssertFalse(watchdog.checkExpired())
        XCTAssertEqual(fired, 1)
        XCTAssertTrue(watchdog.isStopped)
    }

    func testWatchdogIsStaleAfterFiredForForegroundRecovery() {
        let clock = Clock()
        let watchdog = CardDownloadWatchdog(now: { clock.now }, queue: .main)
        watchdog.start {}
        clock.advance(31)
        XCTAssertTrue(watchdog.isStale())
        watchdog.fireIfExpired()
        XCTAssertTrue(watchdog.hasFired)
        XCTAssertFalse(watchdog.checkExpired())
        XCTAssertTrue(watchdog.isStale(), "定时器已 fire 也要能在回前台时判断旧会话过期")
        watchdog.cancel()
    }

    // MARK: - 完成校验

    func testStreamAcceptsExactFileEnd() throws {
        let clock = Clock()
        let url = try makeRoot().appendingPathComponent("exact.opus")
        let stream = try makeStream(url: url, expected: 240, clock: clock)
        var progress: [Double] = []
        stream.onProgress = { progress.append($0) }
        try stream.handleFileStart(name: "a.opus")
        for _ in 0..<6 { try stream.handleFileData(Array(pattern(40))) }
        let total = try stream.handleFileEnd(code: 0)
        XCTAssertEqual(total, 240)
        XCTAssertEqual(size(url), 240)
        XCTAssertTrue(stream.sawFileEndOK)
        XCTAssertEqual(progress.last, 1.0)
        XCTAssertEqual(try stream.handleAllFilesEnd(), 240)
    }

    func testStreamAcceptsShortAlignedWithinOnePercent() throws {
        let clock = Clock()
        let url = try makeRoot().appendingPathComponent("short-ok.opus")
        let stream = try makeStream(url: url, expected: 4_000, clock: clock)
        try stream.handleFileStart(name: "a.opus")
        for _ in 0..<99 { try stream.handleFileData(Array(pattern(40))) }
        XCTAssertEqual(try stream.handleFileEnd(code: 0), 3_960)
        XCTAssertEqual(size(url), 3_960)
    }

    func testStreamRejectsShortBelowOnePercent() throws {
        let clock = Clock()
        let url = try makeRoot().appendingPathComponent("short-bad.opus")
        let stream = try makeStream(url: url, expected: 4_000, clock: clock)
        try stream.handleFileStart(name: "a.opus")
        for _ in 0..<98 { try stream.handleFileData(Array(pattern(40))) }
        XCTAssertThrowsError(try stream.handleFileEnd(code: 0)) { error in
            XCTAssertTrue("\(error.localizedDescription)".contains("只收到 3920/4000"), error.localizedDescription)
        }
        XCTAssertEqual(size(url), 3_920, "失败也必须保留已落盘部分")
        XCTAssertFalse(stream.sawFileEndOK)
    }

    func testStreamRejectsUnalignedShortBytes() throws {
        let clock = Clock()
        let url = try makeRoot().appendingPathComponent("short-unaligned.opus")
        let stream = try makeStream(url: url, expected: 40_000, clock: clock)
        try stream.handleFileStart(name: "a.opus")
        var rest = 39_997
        while rest > 0 {
            let n = min(1000, rest)
            try stream.handleFileData(Array(pattern(n)))
            rest -= n
        }
        XCTAssertThrowsError(try stream.handleFileEnd(code: 0)) { error in
            XCTAssertTrue("\(error.localizedDescription)".contains("只收到 39997/40000"), error.localizedDescription)
        }
    }

    func testStreamAllFilesEndWithoutFileEndFails() throws {
        let clock = Clock()
        let url = try makeRoot().appendingPathComponent("no-fileend.opus")
        let stream = try makeStream(url: url, expected: 1_000, clock: clock)
        try stream.handleFileStart(name: "a.opus")
        try stream.handleFileData(Array(pattern(100)))
        XCTAssertThrowsError(try stream.handleAllFilesEnd()) { error in
            XCTAssertTrue("\(error.localizedDescription)".contains("未收到文件完成确认"), error.localizedDescription)
        }
        XCTAssertEqual(size(url), 100)
    }

    func testStreamCodeTwoTruncatesAndThrowsOffsetTooLarge() throws {
        let clock = Clock()
        let url = try makeRoot().appendingPathComponent("offset.opus")
        try pattern(100).write(to: url)
        let stream = try makeStream(url: url, expected: 1_000, resumeOffset: 100, clock: clock)
        XCTAssertThrowsError(try stream.handleFileEnd(code: 2)) { error in
            XCTAssertEqual(error as? CardDeviceError, .offsetTooLarge)
        }
        XCTAssertEqual(size(url), 0)
        XCTAssertFalse(stream.sawFileEndOK)
    }

    func testStreamCodeOneAndThreeFail() throws {
        let clock = Clock()
        let url = try makeRoot().appendingPathComponent("codes.opus")
        let one = try makeStream(url: url, expected: 100, clock: clock)
        XCTAssertThrowsError(try one.handleFileEnd(code: 1)) { error in
            XCTAssertTrue("\(error.localizedDescription)".contains("找不到"), error.localizedDescription)
        }
        let other = try makeStream(url: try makeRoot().appendingPathComponent("codes2.opus"), expected: 100, clock: clock)
        XCTAssertThrowsError(try other.handleFileEnd(code: 3)) { error in
            XCTAssertTrue("\(error.localizedDescription)".contains("取回被停止"), error.localizedDescription)
        }
    }

    func testStreamOverrunStopsBeforeWriting() throws {
        let clock = Clock()
        let url = try makeRoot().appendingPathComponent("overrun.opus")
        let stream = try makeStream(url: url, expected: 100, clock: clock)
        try stream.handleFileStart(name: "a.opus")
        XCTAssertThrowsError(try stream.handleFileData(Array(pattern(120)))) { error in
            XCTAssertTrue("\(error.localizedDescription)".contains("超过标称"), error.localizedDescription)
        }
        XCTAssertEqual(stream.receivedBytes, 0)
    }

    // MARK: - fileStart / 前缀校准

    func testStreamRepeatedFileStartRestartsTransfer() throws {
        let clock = Clock()
        let url = try makeRoot().appendingPathComponent("restart.opus")
        let stream = try makeStream(url: url, expected: 1_000, clock: clock)
        try stream.handleFileStart(name: "a.opus")
        try stream.handleFileData(Array(pattern(100)))
        XCTAssertEqual(stream.receivedBytes, 100)
        try stream.handleFileStart(name: "a.opus")
        XCTAssertEqual(stream.receivedBytes, 0)
        try stream.handleFileData(Array(pattern(50)))
        XCTAssertEqual(stream.receivedBytes, 50)
    }

    func testStreamFirstFileStartDoesNotTruncateResumedFile() throws {
        let clock = Clock()
        let url = try makeRoot().appendingPathComponent("resumed.opus")
        try pattern(100).write(to: url)
        let stream = try makeStream(url: url, expected: 1_000, resumeOffset: 100, clock: clock)
        try stream.handleFileStart(name: "a.opus")
        XCTAssertEqual(stream.receivedBytes, 100)
        XCTAssertEqual(size(url), 100)
    }

    func testStreamPrefixMatchRestartsFromZero() throws {
        let clock = Clock()
        let url = try makeRoot().appendingPathComponent("prefix-match.opus")
        let head = pattern(100)
        try head.write(to: url)
        let stream = try makeStream(url: url, expected: 200, resumeOffset: 100, clock: clock)
        try stream.handleFileStart(name: "a.opus")
        try stream.handleFileData(Array(head.prefix(64)))
        XCTAssertEqual(stream.receivedBytes, 64, "首包等于本地前缀时应判 offset 被忽略并从头重写")
        try stream.sink.flushSync()
        XCTAssertEqual(size(url), 64)
    }

    func testStreamPrefixMismatchAppends() throws {
        let clock = Clock()
        let url = try makeRoot().appendingPathComponent("prefix-mismatch.opus")
        try Data(repeating: 0, count: 100).write(to: url)
        let stream = try makeStream(url: url, expected: 1_000, resumeOffset: 100, clock: clock)
        try stream.handleFileStart(name: "a.opus")
        try stream.handleFileData(Array(repeating: 0xFF, count: 10))
        XCTAssertEqual(stream.receivedBytes, 110, "首包不等于本地前缀时按 offset 追加")
    }

    // MARK: - 会话锁

    func testPowerAssertionOnlyMatchingSessionReleases() {
        var states: [Bool] = []
        let assertion = CardDownloadPowerAssertion { states.append($0) }
        let id = assertion.begin()
        XCTAssertEqual(states, [true])
        XCTAssertTrue(assertion.isActive)
        assertion.end(UUID())
        XCTAssertEqual(states, [true], "非本会话的 end 不能释放")
        XCTAssertTrue(assertion.isActive)
        assertion.end(id)
        XCTAssertEqual(states, [true, false])
        XCTAssertFalse(assertion.isActive)
        _ = assertion.begin()
        assertion.endAll()
        XCTAssertEqual(states, [true, false, true, false])
    }
}
