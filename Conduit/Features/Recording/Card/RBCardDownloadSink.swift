import Foundation
import UIKit

// MARK: - sink 错误

enum CardDownloadSinkError: LocalizedError, Equatable {
    case overrun(expected: Int64, received: Int64)
    case resumeMismatch(expected: Int64, actual: Int64)
    case closed
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .overrun(let expected, let received):
            return RBCardText.c01(String(describing: received), String(describing: expected))
        case .resumeMismatch(let expected, let actual):
            return RBCardText.c02(String(describing: expected), String(describing: actual))
        case .closed:
            return RBCardText.c03
        case .writeFailed(let message):
            return RBCardText.c04(String(describing: message))
        }
    }
}

// MARK: - 分块落盘

/// 下载落盘器：打开/创建 raw 文件，512KB 缓冲后交后台串行队列写盘。
/// 只负责「字节怎么安全落盘」，不判断该不该续传（续传归属由 CardStore / 卡片帧协议决定）。
final class CardDownloadSink {
    static let writeChunkBytes = 512 * 1024

    let url: URL
    let expectedBytes: Int64
    /// 打开时的起始偏移；nil 表示截断从 0 开始。
    let resumeOffset: Int64

    private let queue = DispatchQueue(label: "com.liuaj.recordbean.card.download.sink", qos: .utility)
    private let lock = NSLock()
    private var handle: FileHandle?
    private var buffer = Data()
    private var received: Int64 = 0
    private var closed = false
    private var writeError: Error?

    init(url: URL, expectedBytes: Int64, resumeOffset: Int64?) throws {
        self.url = url
        self.expectedBytes = max(expectedBytes, 0)
        self.resumeOffset = resumeOffset ?? 0

        let manager = FileManager.default
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !manager.fileExists(atPath: url.path) {
            guard manager.createFile(atPath: url.path, contents: nil) else {
                throw CardDownloadSinkError.writeFailed("无法创建 \(url.lastPathComponent)")
            }
        }

        let handle = try FileHandle(forWritingTo: url)
        do {
            if let resumeOffset {
                guard resumeOffset >= 0 else {
                    throw CardDownloadSinkError.resumeMismatch(expected: max(resumeOffset, 0), actual: 0)
                }
                let actual = try handle.seekToEnd()
                guard actual == resumeOffset else {
                    throw CardDownloadSinkError.resumeMismatch(expected: resumeOffset, actual: Int64(actual))
                }
                guard resumeOffset <= self.expectedBytes else {
                    throw CardDownloadSinkError.overrun(expected: self.expectedBytes, received: resumeOffset)
                }
                received = resumeOffset
            } else {
                try handle.truncate(atOffset: 0)
                try handle.seek(toOffset: 0)
            }
        } catch {
            try? handle.close()
            throw error
        }
        self.handle = handle
    }

    /// 已经交给文件的字节数（含还在缓冲里的）。
    var receivedBytes: Int64 {
        lock.lock()
        defer { lock.unlock() }
        return received
    }

    var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    func append(_ data: Data) throws {
        guard !data.isEmpty else { return }
        var chunk: Data?
        lock.lock()
        if let writeError {
            lock.unlock()
            throw writeError
        }
        guard !closed, handle != nil else {
            lock.unlock()
            throw CardDownloadSinkError.closed
        }
        let next = received + Int64(data.count)
        guard next <= expectedBytes else {
            lock.unlock()
            throw CardDownloadSinkError.overrun(expected: expectedBytes, received: next)
        }
        buffer.append(data)
        received = next
        if buffer.count >= Self.writeChunkBytes {
            chunk = buffer
            buffer.removeAll(keepingCapacity: true)
        }
        lock.unlock()
        if let chunk {
            try enqueueWrite(chunk)
        }
    }

    /// 排空缓冲并 synchronizeFile；之后追加仍可继续（close 前）。
    func flushSync() throws {
        lock.lock()
        if closed {
            let error = writeError
            lock.unlock()
            if let error { throw error }
            return
        }
        let pending = buffer
        buffer.removeAll(keepingCapacity: true)
        let pendingError = writeError
        lock.unlock()
        if let pendingError { throw pendingError }

        var thrown: Error?
        queue.sync {
            if let error = self.writeError {
                thrown = error
                return
            }
            if !pending.isEmpty {
                do {
                    try self.writeChunkLocked(pending)
                } catch {
                    self.writeError = error
                    thrown = error
                    return
                }
            }
            do {
                try self.handle?.synchronize()
            } catch {
                self.writeError = error
                thrown = error
            }
        }
        if let thrown { throw thrown }
    }

    /// 幂等关闭：第二次调用直接返回。
    func close() {
        lock.lock()
        if closed {
            lock.unlock()
            return
        }
        let pending = buffer
        buffer.removeAll(keepingCapacity: true)
        lock.unlock()

        var thrown: Error?
        queue.sync {
            if self.closed { return }
            if let error = self.writeError {
                thrown = error
            } else if !pending.isEmpty {
                do {
                    try self.writeChunkLocked(pending)
                } catch {
                    self.writeError = error
                    thrown = error
                }
            }
            if thrown == nil {
                do { try self.handle?.synchronize() } catch { self.writeError = error; thrown = error }
            }
            try? self.handle?.close()
            self.handle = nil
            self.closed = true
        }
        lock.lock()
        closed = true
        lock.unlock()
        if let thrown {
            CardDiagLog.log("[CardDownloadSink] close error=\(thrown.localizedDescription) url=\(url.lastPathComponent)")
        }
    }

    /// 从 0 重收：丢弃缓冲、截断文件、回到起始位置。
    func restartFromZero() throws {
        try flushSync()
        var thrown: Error?
        queue.sync {
            do {
                try self.handle?.truncate(atOffset: 0)
                try self.handle?.seek(toOffset: 0)
            } catch {
                thrown = error
            }
        }
        lock.lock()
        buffer.removeAll(keepingCapacity: true)
        received = 0
        lock.unlock()
        if let thrown { throw thrown }
    }

    /// code=2（offset 超出文件大小）后把本地残片归零，下次从 0 重下。
    func truncateToZero() throws {
        try restartFromZero()
    }

    private func enqueueWrite(_ chunk: Data) throws {
        var thrown: Error?
        queue.sync {
            if let error = self.writeError {
                thrown = error
                return
            }
            do {
                try self.writeChunkLocked(chunk)
            } catch {
                self.writeError = error
                thrown = error
            }
        }
        if let thrown { throw thrown }
    }

    /// 只在 sink 的串行队列上调用。
    private func writeChunkLocked(_ chunk: Data) throws {
        guard let handle else { throw CardDownloadSinkError.closed }
        try handle.write(contentsOf: chunk)
    }
}

// MARK: - 进度节流

/// 进度门：距上次增加 >= max(64KB, expected/1000) 或距上次 >= 0.5s 才回调，
/// 避免 244B 一帧就刷 UI。以字节为准，不依赖百分比取整。
final class CardDownloadProgressGate {
    let expectedBytes: Int64
    let minimumDelta: Int64
    let minimumInterval: TimeInterval

    private let now: () -> Date
    private(set) var lastReportedBytes: Int64 = -1
    private(set) var lastReportedAt: Date
    private(set) var lastValue: Double = 0
    private(set) var reportCount = 0

    init(expectedBytes: Int64, now: @escaping () -> Date = Date.init) {
        let total = max(expectedBytes, 1)
        self.expectedBytes = total
        self.minimumDelta = max(64 * 1024, total / 1000)
        self.minimumInterval = 0.5
        self.now = now
        self.lastReportedAt = now()
    }

    func fraction(_ bytes: Int64) -> Double {
        min(1, max(0, Double(bytes) / Double(expectedBytes)))
    }

    /// 续传开始先报一次「已收到/标称」，让 UI 从断点继续。
    @discardableResult
    func begin(receivedBytes: Int64) -> Double? {
        lastReportedBytes = receivedBytes
        lastReportedAt = now()
        lastValue = fraction(receivedBytes)
        guard receivedBytes > 0 else { return nil }
        reportCount += 1
        return lastValue
    }

    func update(receivedBytes: Int64) -> Double? {
        guard receivedBytes > lastReportedBytes else { return nil }
        let delta = receivedBytes - lastReportedBytes
        let elapsed = now().timeIntervalSince(lastReportedAt)
        guard delta >= minimumDelta || elapsed >= minimumInterval else { return nil }
        lastReportedBytes = receivedBytes
        lastReportedAt = now()
        lastValue = fraction(receivedBytes)
        reportCount += 1
        return lastValue
    }

    /// 完成时强制 1.0。
    @discardableResult
    func forceCompletion() -> Double {
        lastReportedBytes = expectedBytes
        lastReportedAt = now()
        lastValue = 1
        reportCount += 1
        return 1
    }

    /// 失败/取消前把当前真实进度报出去。
    @discardableResult
    func forceCurrent(receivedBytes: Int64) -> Double {
        lastReportedBytes = receivedBytes
        lastReportedAt = now()
        lastValue = fraction(receivedBytes)
        reportCount += 1
        return lastValue
    }
}

// MARK: - 活动超时

/// 活动超时看门狗：只认「最近一次收到卡片数据」的时间，30 秒没有新帧就失败。
/// 纯逻辑 + 可注入时钟，便于单测；计时器只在主队列跑（CB 回调也在主队列）。
final class CardDownloadWatchdog {
    static let inactivityTimeout: TimeInterval = 30
    static let tickInterval: TimeInterval = 5

    private let now: () -> Date
    private let queue: DispatchQueue
    private var timer: DispatchSourceTimer?
    private var handler: (() -> Void)?
    private(set) var lastActivityAt: Date
    private(set) var isStopped = false
    private(set) var hasFired = false

    init(now: @escaping () -> Date = Date.init, queue: DispatchQueue = .main) {
        self.now = now
        self.queue = queue
        self.lastActivityAt = now()
    }

    deinit {
        timer?.cancel()
        timer = nil
    }

    func start(onTimeout: @escaping () -> Void) {
        handler = onTimeout
        guard timer == nil, !isStopped else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.tickInterval, repeating: Self.tickInterval)
        timer.setEventHandler { [weak self] in self?.fireIfExpired() }
        self.timer = timer
        timer.resume()
    }

    /// 每收到 fileStart/fileData 刷新。
    func touch() {
        lastActivityAt = now()
    }

    @discardableResult
    func checkExpired() -> Bool {
        guard !isStopped, !hasFired else { return false }
        return isStale()
    }

    /// 是否已超过活动超时。与 `checkExpired` 不同，即使定时器已经 fire 过也返回 true：
    /// App 被系统挂起时 handler 可能没来得及执行，回前台时仍要据此收尾旧会话。
    func isStale(at date: Date? = nil) -> Bool {
        (date ?? now()).timeIntervalSince(lastActivityAt) >= Self.inactivityTimeout
    }

    func fireIfExpired() {
        guard checkExpired() else { return }
        hasFired = true
        stopTimer()
        handler?()
    }

    func cancel() {
        isStopped = true
        stopTimer()
    }

    /// 单测用：直接注入超时时刻，避免真等 30 秒。
    func evaluationTime() -> Date { now() }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }
}

// MARK: - 取回期间常亮

/// 只允许经 begin/end(id) 成对操作 isIdleTimerDisabled，禁止业务层直接写布尔。
/// 所有调用都在主线程（GATT 回调 queue=.main / download 为 @MainActor）。
final class CardDownloadPowerAssertion {
    private let setDisabled: (Bool) -> Void
    private var activeId: UUID?

    init(setDisabled: @escaping (Bool) -> Void = CardDownloadPowerAssertion.setSystemIdleTimerDisabled) {
        self.setDisabled = setDisabled
    }

    static func setSystemIdleTimerDisabled(_ disabled: Bool) {
        let apply = { UIApplication.shared.isIdleTimerDisabled = disabled }
        if Thread.isMainThread {
            MainActor.assumeIsolated { apply() }
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated { apply() } }
        }
    }

    var isActive: Bool { activeId != nil }

    @discardableResult
    func begin() -> UUID {
        if activeId == nil {
            setDisabled(true)
        }
        let id = UUID()
        activeId = id
        return id
    }

    func end(_ id: UUID) {
        guard activeId == id else { return }
        activeId = nil
        setDisabled(false)
    }

    /// 仅用于 deinit / 兜底：任何 id 都释放。
    func endAll() {
        guard activeId != nil else { return }
        activeId = nil
        setDisabled(false)
    }
}

// MARK: - 下载帧状态机

/// 卡片下载协议的状态机：fileStart/fileData/fileEnd/allFilesEnd 的校验都在这里，
/// 不依赖 CoreBluetooth，模拟器可测。CardGATTDevice 只做「收帧 → 调它」。
final class CardDownloadStream {
    let expectedBytes: Int64
    let sink: CardDownloadSink
    let gate: CardDownloadProgressGate
    let watchdog: CardDownloadWatchdog
    let frameSize: Int?

    private(set) var sawFileStart = false
    private(set) var sawFileEndOK = false
    private(set) var deviceName = ""
    private(set) var ackedFrames = 0
    private(set) var lastCompletedBytes: Int64?

    var onProgress: ((Double) -> Void)?
    var log: (String) -> Void = { CardDiagLog.log($0) }

    private var prefixProbe = Data()
    private var prefixPending = false

    init(
        url: URL,
        expectedBytes: Int64,
        resumeOffset: Int64?,
        frameSize: Int?,
        now: @escaping () -> Date = Date.init,
        queue: DispatchQueue = .main
    ) throws {
        self.expectedBytes = max(expectedBytes, 0)
        self.frameSize = frameSize
        self.sink = try CardDownloadSink(url: url, expectedBytes: expectedBytes, resumeOffset: resumeOffset)
        self.gate = CardDownloadProgressGate(expectedBytes: expectedBytes, now: now)
        self.watchdog = CardDownloadWatchdog(now: now, queue: queue)
        let offset = resumeOffset ?? 0
        if offset > 0 {
            // 只读前缀 64B，避免把一个几十 MB 的残片整个读进内存。
            prefixProbe = Self.readPrefix(of: url, count: 64)
            prefixPending = !prefixProbe.isEmpty
        }
        log("[CardDownload] open name=\(url.lastPathComponent) expected=\(self.expectedBytes) resumeOffset=\(offset) local=\(sink.receivedBytes) prefix=\(prefixProbe.count)")
    }

    var receivedBytes: Int64 { sink.receivedBytes }

    private static func readPrefix(of url: URL, count: Int) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: count)) ?? Data()
    }

    func startProgressReporting() {
        if let value = gate.begin(receivedBytes: sink.receivedBytes) {
            onProgress?(value)
        }
    }

    /// 新会话第一条 fileStart 不截断；本会话已开始且已有数据时，视为卡片重发，flush 后从 0 重收。
    func handleFileStart(name: String) throws {
        deviceName = name.isEmpty ? deviceName : name
        watchdog.touch()
        if sawFileStart && sink.receivedBytes > 0 {
            try? sink.flushSync()
            try sink.restartFromZero()
            gate.begin(receivedBytes: 0)
            prefixPending = false
            cardLog("card restarted file name=\(name)")
        }
        sawFileStart = true
    }

    func handleFileData(_ bytes: [UInt8]) throws {
        guard !bytes.isEmpty else { return }
        // 新会话还没收到 fileStart 时，上一条超时流的迟到 fileData 一律丢弃。
        guard sawFileStart else {
            cardLog("dropped fileData before fileStart count=\(bytes.count)")
            return
        }
        let data = Data(bytes)
        watchdog.touch()

        if prefixPending {
            prefixPending = false
            let window = min(64, data.count, prefixProbe.count)
            if window > 0 && data.prefix(window) == prefixProbe.prefix(window) {
                cardLog("offset ignored, restarted offset=\(sink.receivedBytes) window=\(window)")
                try? sink.flushSync()
                try sink.restartFromZero()
                gate.begin(receivedBytes: 0)
            } else {
                cardLog("resumed at offset=\(sink.receivedBytes) window=\(window)")
            }
        }

        let next = sink.receivedBytes + Int64(data.count)
        guard next <= expectedBytes else {
            try? sink.flushSync()
            throw CardDeviceError.failed("收到 \(next)，超过标称 \(expectedBytes)；已停止")
        }
        do {
            try sink.append(data)
        } catch let error as CardDownloadSinkError {
            throw CardDeviceError.failed(error.localizedDescription)
        }
        if let value = gate.update(receivedBytes: sink.receivedBytes) {
            onProgress?(value)
        }
    }

    /// 返回本次实际落盘字节；失败时抛 CardDeviceError，并保留已收部分。
    @discardableResult
    func handleFileEnd(code: UInt8, frameSize: Int? = nil) throws -> Int64 {
        watchdog.touch()
        switch code {
        case 0:
            return try acceptCompletion(frameSize: frameSize ?? self.frameSize)
        case 1:
            throw closeAndFail(CardDeviceError.failed("卡片上找不到这个文件。"))
        case 2:
            try? sink.flushSync()
            try? sink.truncateToZero()
            cardLog("offsetTooLarge local truncated to 0")
            throw CardDeviceError.offsetTooLarge
        default:
            throw closeAndFail(CardDeviceError.failed("取回被停止，可重试。"))
        }
    }

    @discardableResult
    func handleAllFilesEnd() throws -> Int64 {
        watchdog.touch()
        try? sink.flushSync()
        let actual = sink.receivedBytes
        if sawFileEndOK {
            lastCompletedBytes = actual
            return actual
        }
        throw closeAndFail(CardDeviceError.failed("卡片列表结束，但未收到文件完成确认；已保留 \(actual)"))
    }

    /// 失败/取消：flush + close，保留已落盘部分（不删文件）。
    @discardableResult
    func closePreservingPartial() -> Int64 {
        try? sink.flushSync()
        let bytes = sink.receivedBytes
        sink.close()
        lastCompletedBytes = bytes
        cardLog("closed preserving partial=\(bytes)")
        return bytes
    }

    /// code=2 之后本地已归零，仍按失败关闭。
    private func closeAndFail(_ error: CardDeviceError) -> CardDeviceError {
        _ = closePreservingPartial()
        return error
    }

    private func acceptCompletion(frameSize: Int?) throws -> Int64 {
        do {
            try sink.flushSync()
        } catch {
            throw CardDeviceError.failed("写入本地文件失败：\(error.localizedDescription)")
        }
        let actual = sink.receivedBytes
        if actual == 0 {
            throw closeAndFail(CardDeviceError.failed("卡片报告完成但没有数据。"))
        }
        if actual > expectedBytes {
            throw closeAndFail(CardDeviceError.failed("收到 \(actual)，超过标称 \(expectedBytes)；已停止"))
        }
        if actual < expectedBytes {
            let unit = Int64(frameSize ?? 40)
            let aligned = unit > 0 && actual % unit == 0
            let closeEnough = actual * 100 >= expectedBytes * 99
            guard aligned && closeEnough else {
                throw closeAndFail(CardDeviceError.failed("卡片报告完成，但只收到 \(actual)/\(expectedBytes) 字节"))
            }
            CardDiagLog.log("[CardDownload] short but accepted actual=\(actual) expected=\(expectedBytes)（实际少于标称）")
        }
        sawFileEndOK = true
        lastCompletedBytes = actual
        sink.close()
        onProgress?(gate.forceCompletion())
        cardLog("fileEnd ok bytes=\(actual) expected=\(expectedBytes)")
        return actual
    }

    private func cardLog(_ line: String) {
        log("[CardDownload] \(line)")
    }
}
