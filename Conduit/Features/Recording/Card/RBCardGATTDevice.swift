#if CARD_SDK
import CoreBluetooth
import Foundation

// MARK: - 协议常量

private let cardServiceUUID = CBUUID(string: "AE20")
private let cardWriteUUID = CBUUID(string: "AE21")
private let cardNotifyUUID = CBUUID(string: "AE22")
private let cardKeyNotifyUUID = CBUUID(string: "AE23")

private enum CardFrameType: UInt8 {
    case control = 0
    case realtime = 1
    case file = 2
    case ack = 3
}

private enum CardFileCommand: UInt8 {
    case getList = 0
    case replyList = 1
    case request = 2
    case fileStart = 3
    case fileData = 4
    case fileEnd = 5
    case allFilesEnd = 6
    case abort = 7
    case delete = 8
    case deleteReply = 13
    case listDone = 18
}

// MARK: - 帧编解码

private enum CardProtocol {
    static let magic: UInt8 = 0x5A

    static func crc16(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 {
                if (crc & 0x8000) != 0 {
                    crc = (crc << 1) ^ 0x1021
                } else {
                    crc <<= 1
                }
            }
        }
        return crc
    }

    static func frame(dataType: UInt8, cmd: UInt8?, params: [UInt8], seq: UInt8) -> [UInt8] {
        var body: [UInt8] = [dataType]
        if let cmd {
            body.append(cmd)
            body.append(contentsOf: params)
        }
        let length = body.count
        let lenLE: [UInt8] = [UInt8(length & 0xFF), UInt8((length >> 8) & 0xFF)]
        let crc = crc16(lenLE + body)
        return [magic, seq, UInt8(crc & 0xFF), UInt8((crc >> 8) & 0xFF), lenLE[0], lenLE[1]] + body
    }

    static func u32le(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    static func u32be(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset + 4 <= bytes.count else { return 0 }
        return (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    static func text(_ bytes: [UInt8]) -> String {
        let cleaned = bytes.prefix { $0 != 0 }
        return String(bytes: cleaned, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}

// MARK: - 扫描

/// 只扫 0xAE20，返回 iOS peripheral UUID（不是卡片 MAC）。
/// 系统已连接时也会通过 retrieveConnectedPeripherals 返回。
final class CardGATTScanner: NSObject, CBCentralManagerDelegate {
    static let shared = CardGATTScanner()

    private var central: CBCentralManager?
    private var continuation: CheckedContinuation<[CardDescriptor], Never>?
    private var found: [String: CardDescriptor] = [:]

    @MainActor
    func scan(timeout: TimeInterval) async -> [CardDescriptor] {
        finish([])
        found = [:]
        let manager = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [CBCentralManagerOptionShowPowerAlertKey: false]
        )
        central = manager
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            DispatchQueue.main.asyncAfter(deadline: .now() + max(timeout, 1)) { [weak self] in
                let values = self.map { Array($0.found.values) } ?? []
                self?.finish(values)
            }
        }
    }

    private func finish(_ result: [CardDescriptor]) {
        central?.stopScan()
        central = nil
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: result.sorted { $0.name < $1.name })
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else {
            print("[CardGATT] central state=\(central.state.rawValue)")
            finish([])
            return
        }
        for peripheral in central.retrieveConnectedPeripherals(withServices: [cardServiceUUID]) {
            add(peripheral, rssi: 0)
        }
        central.scanForPeripherals(withServices: [cardServiceUUID], options: nil)
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        add(peripheral, rssi: RSSI.intValue)
    }

    private func add(_ peripheral: CBPeripheral, rssi: Int) {
        let id = peripheral.identifier.uuidString
        guard found[id] == nil else { return }
        found[id] = CardDescriptor(
            id: id,
            name: peripheral.name ?? "录音卡",
            serial: peripheral.name ?? id,
            rssi: rssi
        )
        print("[CardGATT] found name=\(peripheral.name ?? "nil") id=\(id) rssi=\(rssi)")
    }
}

// MARK: - 设备

/// D5 门禁：下载期间不逐帧回 ACK（只抑制 fileStart/fileData/fileEnd/allFilesEnd，
/// 列表/状态/命令的 ACK 不变）。真机门禁失败时改回 false 即恢复旧的逐帧 ACK。
private let suppressDownloadDataAck = true

enum LocalCardStorage {
    static func url(for name: String) -> URL {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("card/raw", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(name)
    }
}

/// 自建 GATT 层：不依赖 PNode，自己持有 CBCentralManager，并启用
/// CBCentralManagerOptionRestoreIdentifierKey。这样 App 被杀后，系统恢复的
/// pending 连接可以继续用；系统先占着卡片时也能按 UUID retrieve 后接管。
final class CardGATTDevice: NSObject, CardDevice, CBCentralManagerDelegate, CBPeripheralDelegate {
    let descriptor: CardDescriptor

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var notifyCharacteristics: [CBCharacteristic] = []
    private var notifiedCount = 0

    private var buffer: [UInt8] = []
    private var seq: UInt8 = 0
    private var ready = false
    private var userDisconnected = false
    private var resolving = false

    private var connectContinuation: CheckedContinuation<Void, Error>?
    private var connectTimeout: DispatchWorkItem?

    private var pending: [PendingRequest] = []
    private var fileListContinuation: CheckedContinuation<[CardFile], Error>?
    private var fileListTimeout: DispatchWorkItem?
    private var fileListBuffer: [CardFile] = []

    private var download: DownloadSession?
    private let powerAssertion = CardDownloadPowerAssertion()
    private var files: [CardFile] = []
    private var recordBaseline: Set<String> = []

    /// 实时帧：type=1 cmd=1 的 notify params 按帧长拆包后逐包回调，不落盘。

    private final class PendingRequest {
        let id = UUID()
        let replyType: UInt8
        let replyCmd: UInt8
        let continuation: CheckedContinuation<[UInt8], Error>
        var finished = false

        init(replyType: UInt8, replyCmd: UInt8, continuation: CheckedContinuation<[UInt8], Error>) {
            self.replyType = replyType
            self.replyCmd = replyCmd
            self.continuation = continuation
        }
    }

    private final class DownloadSession {
        let id = UUID()
        let file: CardFile
        let url: URL
        let stream: CardDownloadStream
        let progress: @MainActor (Double) -> Void
        let continuation: CheckedContinuation<Int64, Error>
        let powerId: UUID
        let startedAt = Date()
        var lastDiagAt = Date()
        var lastDiagBytes: Int64 = 0
        var ackCount = 0
        var finished = false
        var cancelled = false

        init(file: CardFile, url: URL, stream: CardDownloadStream,
             progress: @escaping @MainActor (Double) -> Void,
             continuation: CheckedContinuation<Int64, Error>,
             powerId: UUID) {
            self.file = file
            self.url = url
            self.stream = stream
            self.progress = progress
            self.continuation = continuation
            self.powerId = powerId
        }
    }

    init(descriptor: CardDescriptor) {
        self.descriptor = descriptor
        super.init()
        let manager = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [
                CBCentralManagerOptionRestoreIdentifierKey: "com.liuaj.recordbean.card.gatt",
                CBCentralManagerOptionShowPowerAlertKey: false
            ]
        )
        central = manager
        CardDiagLog.log("[CardGATT] init name=\(descriptor.name) id=\(descriptor.id)")
    }

    deinit {
        if let session = download, !session.finished {
            session.finished = true
            session.stream.watchdog.cancel()
            session.stream.closePreservingPartial()
            session.continuation.resume(throwing: CardDeviceError.notConnected)
        }
        powerAssertion.endAll()
    }

    // MARK: CardDevice

    @MainActor
    func connect() async throws {
        guard !ready else { return }
        userDisconnected = false
        CardDiagLog.log("[CardGATT] connect start name=\(descriptor.name) id=\(descriptor.id)")
        try await withCheckedThrowingContinuation { continuation in
            connectContinuation = continuation
            armConnectTimeout(20, message: "连接超时，请确认卡片已开机且在附近。")
            resolveTargetIfPossible()
        }
    }

    @MainActor
    func resetTransferBeforeQuery() {
        guard ready, download == nil else { return }
        CardDiagLog.log("[CardGATT] reset stale transfer before query")
        send(type: CardFrameType.file.rawValue, cmd: CardFileCommand.abort.rawValue, params: [])
    }

    @MainActor
    func status() async throws -> CardDeviceStatus {
        guard ready else { throw CardDeviceError.notConnected }

        let capacity = try await request(type: CardFrameType.control.rawValue,
                                         cmd: 1, replyCmd: 2,
                                         timeout: 3)
        let batteryBytes = try await request(type: CardFrameType.control.rawValue,
                                             cmd: 3, replyCmd: 4,
                                             timeout: 3)
        let versionBytes = try await request(type: CardFrameType.control.rawValue,
                                             cmd: 10, replyCmd: 11,
                                             timeout: 3)
        let macBytes = try await request(type: CardFrameType.control.rawValue,
                                         cmd: 12, replyCmd: 13,
                                         timeout: 3)

        var free = Int64(CardProtocol.u32le(capacity, 0))
        let total = Int64(CardProtocol.u32le(capacity, 4))
        if total > 0 && total < 1_000_000 {
            free *= 1024
        }
        let battery = batteryBytes.first == 110 ? 100 : Int(batteryBytes.first ?? 0)
        let firmware = CardProtocol.text(versionBytes)
        let mac = CardProtocol.text(macBytes)
        return CardDeviceStatus(
            name: descriptor.name,
            serial: mac.isEmpty ? descriptor.serial : mac,
            firmware: firmware.isEmpty ? "未知" : firmware,
            battery: max(0, min(100, battery)),
            freeBytes: max(0, free)
        )
    }

    @MainActor
    func listFiles() async throws -> [CardFile] {
        guard ready else { throw CardDeviceError.notConnected }
        fileListBuffer = []
        let result = try await withCheckedThrowingContinuation { continuation in
            fileListContinuation = continuation
            armFileListTimeout()
            send(type: CardFrameType.file.rawValue,
                 cmd: CardFileCommand.getList.rawValue,
                 params: [])
        }
        files = result
        return result
    }

    @MainActor
    func startRecord() async throws {
        guard ready else { throw CardDeviceError.notConnected }
        // 上一轮停止时可能留下半包；同帧长再开 configure 不会清，必须在这里显式清。
        recordBaseline = Set(files.map(\.name))
        sendAppState(foreground: true)
        sendSyncTime()
        send(type: CardFrameType.realtime.rawValue, cmd: 0, params: [])
    }

    @MainActor
    func pauseRecord() async throws {
        guard ready else { throw CardDeviceError.notConnected }
        send(type: CardFrameType.realtime.rawValue, cmd: 3, params: [1])
    }

    @MainActor
    func resumeRecord() async throws {
        guard ready else { throw CardDeviceError.notConnected }
        send(type: CardFrameType.realtime.rawValue, cmd: 3, params: [0])
    }

    @MainActor
    func stopRecord() async throws -> CardFile {
        guard ready else { throw CardDeviceError.notConnected }
        send(type: CardFrameType.realtime.rawValue, cmd: 2, params: [])
        send(type: CardFrameType.realtime.rawValue, cmd: 2, params: [])
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let latest = (try? await listFiles()) ?? files
        // 正常路径用 baseline 找新文件；重开 App 后 baseline 为空，退回按录制时间取最新一份，
        // 不能取列表第一个（卡片文件顺序不保证是时间序，历史 call 文件可能排在前面）。
        let fresh = latest.filter { !recordBaseline.contains($0.name) }
        if let newFile = fresh.max(by: { $0.recordedAt < $1.recordedAt }) {
            return newFile
        }
        if let newest = latest.max(by: { $0.recordedAt < $1.recordedAt }) {
            return newest
        }
        let fallback = CardFile(
            id: "\(descriptor.id)|CARD_\(Int(Date().timeIntervalSince1970)).opus|0",
            name: "CARD_\(Int(Date().timeIntervalSince1970)).opus",
            recordedAt: Date(),
            durationMs: 0,
            byteCount: 0,
            state: .onCard,
            progress: 0
        )
        files.insert(fallback, at: 0)
        return fallback
    }

    @MainActor
    func download(fileId: String, progress: @escaping @MainActor (Double) -> Void) async throws -> Int64 {
        guard ready else { throw CardDeviceError.notConnected }
        // 单会话：上一条还没收尾时直接报忙，由 CardStore 等待、引擎 1 秒后重试。
        guard download == nil else { throw CardDeviceError.busy }
        guard let file = files.first(where: { $0.id == fileId }) else {
            throw CardDeviceError.failed("卡片上找不到这个文件，请刷新列表。")
        }
        let name = (file.name as NSString).lastPathComponent
        let url = LocalCardStorage.url(for: name.isEmpty ? "card.opus" : name)
        let existingSize = Self.rawFileSize(url)
        let stub = CardIngestService.readStub(forRawFileName: url.lastPathComponent)
        // 防御性续传判定：只有「正式下载中 + 标称大小一致」的残片才按本地字节续；
        // 归属判定（serial/别名）在 CardStore.transfer 里做（那里拿得到卡片序列号）。
        let canResume = stub?.status == .downloading
            && existingSize > 0
            && existingSize < file.byteCount
            && (stub?.listedByteCount ?? stub?.byteCount ?? -1) == file.byteCount
        let resumeOffset: Int64? = canResume ? existingSize : nil
        if existingSize > 0 && !canResume {
            guard Self.orphanRawFile(url) else {
                throw CardDeviceError.failed("旧残片无法改名，已停止以免覆盖")
            }
        }
        let stream = try CardDownloadStream(
            url: url,
            expectedBytes: file.byteCount,
            resumeOffset: resumeOffset,
            frameSize: stub?.frameSize
        )
        let powerId = powerAssertion.begin()
        let offset = UInt32(clamping: resumeOffset ?? 0)
        let params: [UInt8] = [
            UInt8(offset & 0xFF),
            UInt8((offset >> 8) & 0xFF),
            UInt8((offset >> 16) & 0xFF),
            UInt8((offset >> 24) & 0xFF)
        ] + Array(file.name.utf8)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int64, Error>) in
                let session = DownloadSession(
                    file: file,
                    url: url,
                    stream: stream,
                    progress: progress,
                    continuation: continuation,
                    powerId: powerId
                )
                self.download = session
                stream.onProgress = { [weak self, weak session] value in
                    MainActor.assumeIsolated { progress(value) }
                    if let self, let session { self.logDownloadProgress(session) }
                }
                stream.startProgressReporting()
                stream.watchdog.start { [weak self] in
                    Task { @MainActor in self?.handleDownloadTimeout(session.id) }
                }
                guard !Task.isCancelled else {
                    session.cancelled = true
                    self.finishDownload(session.id, result: .failure(CancellationError()))
                    return
                }
                CardDiagLog.log("[CardGATT] download start name=\(file.name) expected=\(file.byteCount) local=\(existingSize) resume=\(resumeOffset != nil) ackSuppressed=\(suppressDownloadDataAck) write=\(self.writeTypeDescription) stub=\(stub?.status.rawValue ?? "none")")
                self.send(type: CardFrameType.file.rawValue,
                          cmd: CardFileCommand.request.rawValue,
                          params: params)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancelDownload() }
        }
    }

    @MainActor
    func delete(fileId: String) async throws {
        guard ready else { throw CardDeviceError.notConnected }
        guard let file = files.first(where: { $0.id == fileId }) else { return }
        let reply = try await request(type: CardFrameType.file.rawValue,
                                      cmd: CardFileCommand.delete.rawValue,
                                      replyCmd: CardFileCommand.deleteReply.rawValue,
                                      params: [0, 0, 0, 0] + Array(file.name.utf8),
                                      timeout: 3)
        guard reply.first == 0 else {
            throw CardDeviceError.failed("卡片拒绝删除，请稍后再试。")
        }
        files.removeAll { $0.id == fileId }
    }

    @MainActor
    func disconnect() {
        userDisconnected = true
        ready = false
        if let peripheral {
            central?.cancelPeripheralConnection(peripheral)
        }
        central = nil
    }

    // MARK: 连接

    private func resolveTargetIfPossible() {
        guard let central, connectContinuation != nil, !resolving else { return }
        CardDiagLog.log("[CardGATT] resolve state=\(central.state.rawValue)")
        guard central.state == .poweredOn else { return }
        resolving = true

        if let uuid = UUID(uuidString: descriptor.id) {
            let known = central.retrievePeripherals(withIdentifiers: [uuid])
            if let first = known.first {
                CardDiagLog.log("[CardGATT] retrieved by id name=\(first.name ?? "nil") state=\(first.state.rawValue)")
                adopt(first)
                return
            }
        }

        let connected = central.retrieveConnectedPeripherals(withServices: [cardServiceUUID])
        if let matched = connected.first(where: { $0.name == descriptor.name }) ?? connected.first {
            CardDiagLog.log("[CardGATT] adopt connected name=\(matched.name ?? "nil") state=\(matched.state.rawValue)")
            adopt(matched)
            return
        }

        CardDiagLog.log("[CardGATT] scan for \(descriptor.name)")
        central.scanForPeripherals(withServices: [cardServiceUUID], options: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.connectContinuation != nil, !self.ready else { return }
            self.resolving = false
            self.failConnect("没有发现录音卡。请确认卡片已开机、在附近。")
        }
    }

    private func adopt(_ peripheral: CBPeripheral) {
        self.peripheral = peripheral
        peripheral.delegate = self
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: "card.peripheral.uuid")
        CardDiagLog.log("[CardGATT] adopt name=\(peripheral.name ?? "nil") state=\(peripheral.state.rawValue) id=\(peripheral.identifier)")

        switch peripheral.state {
        case .connected:
            discover()
        case .connecting:
            // 系统恢复回来的 pending 连接：等 didConnect，不要重复 connect。
            CardDiagLog.log("[CardGATT] already connecting; wait")
        case .disconnecting:
            CardDiagLog.log("[CardGATT] disconnecting; wait")
        default:
            CardDiagLog.log("[CardGATT] connect() requested state=\(peripheral.state.rawValue)")
            central?.connect(peripheral, options: nil)
        }
    }

    private func discover() {
        guard let peripheral else { return }
        CardDiagLog.log("[CardGATT] discover services")
        peripheral.discoverServices([cardServiceUUID])
    }

    private func markReady() {
        // 先收尾可能被系统挂起的旧会话，再处理本次 ready；即使 ready 已是 true 也要执行。
        recoverStaleDownloadIfNeeded()
        guard !ready else { return }
        ready = true
        resolving = false
        connectTimeout?.cancel()
        connectTimeout = nil
        connectContinuation?.resume(returning: ())
        connectContinuation = nil
        CardDiagLog.log("[CardGATT] READY write=\(writeCharacteristic?.uuid.uuidString ?? "nil") notify=\(notifiedCount)")
        // 不再在 ready 时自动重发 CMD 2-2：续传由用户重试/CardStore 的 offset 判定驱动。
    }

    /// App 回前台/重连时收尾被系统挂起的旧会话：按 30s 活动超时失败，
    /// 保留 partial，让 CardFetchEngine 从本地字节续传。
    func recoverStaleDownloadIfNeeded() {
        guard let session = download, !session.finished else { return }
        guard session.stream.watchdog.isStale() else { return }
        let bytes = session.stream.receivedBytes
        CardDiagLog.log("[CardGATT] recover stale download name=\(session.file.name) kept=\(bytes) reason=suspended")
        handleDownloadTimeout(session.id)
    }

    private func failConnect(_ message: String) {
        guard let continuation = connectContinuation else { return }
        CardDiagLog.log("[CardGATT] FAIL \(message)")
        connectContinuation = nil
        connectTimeout?.cancel()
        connectTimeout = nil
        resolving = false
        continuation.resume(throwing: CardDeviceError.failed(message))
    }

    private func armConnectTimeout(_ seconds: TimeInterval, message: String) {
        connectTimeout?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.failConnect(message)
        }
        connectTimeout = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        CardDiagLog.log("[CardGATT] state=\(central.state.rawValue)")
        guard central.state == .poweredOn else { return }
        if connectContinuation != nil {
            resolveTargetIfPossible()
        } else if let peripheral, peripheral.state == .disconnected, !userDisconnected {
            central.connect(peripheral, options: nil)
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        guard connectContinuation != nil else { return }
        if peripheral.name == descriptor.name || descriptor.name.isEmpty {
            central.stopScan()
            adopt(peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        CardDiagLog.log("[CardGATT] connected name=\(peripheral.name ?? "nil") state=\(peripheral.state.rawValue)")
        self.peripheral = peripheral
        discover()
    }

    func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        CardDiagLog.log("[CardGATT] connect failed error=\(error?.localizedDescription ?? "-")")
        // 卡片可能被系统音频占用；保持 pending，等超时或下一次状态变化。
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        CardDiagLog.log("[CardGATT] disconnected error=\(error?.localizedDescription ?? "-")")
        // 有活动下载：先把已收字节落盘，再以 notConnected 结束；不自动续发，等用户重试。
        if let session = download, !session.finished {
            let bytes = session.stream.closePreservingPartial()
            CardDiagLog.log("[CardGATT] download interrupted name=\(session.file.name) kept=\(bytes) elapsed=\(Int(Date().timeIntervalSince(session.startedAt)))s")
            finishDownload(session.id, result: .failure(CardDeviceError.notConnected), endedBy: "disconnected")
        }
        ready = false
        notifiedCount = 0
        writeCharacteristic = nil
        notifyCharacteristics = []
        guard !userDisconnected, connectContinuation == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, !self.userDisconnected else { return }
            self.central?.connect(peripheral, options: nil)
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        CardDiagLog.log("[CardGATT] willRestoreState count=\(peripherals.count)")
        if let first = peripherals.first {
            adopt(first)
        }
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        CardDiagLog.log("[CardGATT] didDiscoverServices err=\(error?.localizedDescription ?? "-") services=\(peripheral.services?.map(\.uuid.uuidString).joined(separator: ",") ?? "-")")
        guard error == nil else {
            failConnect("读取卡片服务失败。")
            return
        }
        guard let service = peripheral.services?.first(where: { $0.uuid == cardServiceUUID }) else {
            failConnect("不是录音卡：没有 0xAE20 服务。")
            return
        }
        peripheral.discoverCharacteristics(nil, for: service)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard error == nil else {
            CardDiagLog.log("[CardGATT] didDiscoverChars err=\(error?.localizedDescription ?? "-")")
            failConnect("读取卡片特征失败。")
            return
        }
        let characteristics = service.characteristics ?? []
        writeCharacteristic = characteristics.first(where: {
            $0.uuid == cardWriteUUID && ($0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse))
        }) ?? characteristics.first(where: {
            $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse)
        })
        notifyCharacteristics = characteristics.filter {
            ($0.uuid == cardNotifyUUID || $0.uuid == cardKeyNotifyUUID) &&
            ($0.properties.contains(.notify) || $0.properties.contains(.indicate))
        }
        CardDiagLog.log("[CardGATT] chars=\(characteristics.map { $0.uuid.uuidString }.joined(separator: ","))")
        if let writeCharacteristic {
            CardDiagLog.log("[CardGATT] write props=\(writeCharacteristic.properties.rawValue) write=\(writeCharacteristic.properties.contains(.write)) withoutResponse=\(writeCharacteristic.properties.contains(.writeWithoutResponse)) canSendWithoutResponse=\(peripheral.canSendWriteWithoutResponse)")
        }

        guard writeCharacteristic != nil else {
            failConnect("卡片缺少写特征 AE21。")
            return
        }
        guard !notifyCharacteristics.isEmpty else {
            failConnect("卡片缺少通知特征 AE22/AE23。")
            return
        }
        notifiedCount = 0
        for characteristic in notifyCharacteristics {
            peripheral.setNotifyValue(true, for: characteristic)
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard error == nil, characteristic.isNotifying else { return }
        notifiedCount += 1
        if notifiedCount >= notifyCharacteristics.count {
            markReady()
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard let value = characteristic.value, !value.isEmpty else { return }
        ingest([UInt8](value))
    }

    // MARK: 收帧

    private func ingest(_ bytes: [UInt8]) {
        buffer.append(contentsOf: bytes)
        while buffer.count >= 6 {
            if buffer[0] != CardProtocol.magic {
                buffer.removeFirst()
                continue
            }
            let length = Int(buffer[4]) | (Int(buffer[5]) << 8)
            guard buffer.count >= 6 + length else { break }
            let frameSeq = buffer[1]
            let frameCRC = Int(buffer[2]) | (Int(buffer[3]) << 8)
            let body = Array(buffer[6..<(6 + length)])
            if frameCRC != 0 {
                let crcInput: [UInt8] = [UInt8(length & 0xFF), UInt8((length >> 8) & 0xFF)] + body
                if Int(CardProtocol.crc16(crcInput)) != frameCRC {
                    print("[CardGATT] CRC mismatch len=\(length)")
                    buffer.removeFirst()
                    continue
                }
            }
            buffer.removeFirst(6 + length)
            handleFrame(seq: frameSeq, body: body)
        }
    }

    private func handleFrame(seq frameSeq: UInt8, body: [UInt8]) {
        guard !body.isEmpty else { return }
        let type = body[0]
        let payload = Array(body.dropFirst())
        if type == CardFrameType.ack.rawValue && payload.isEmpty { return }

        // 实时帧（type=1）先于 ACK 判定，且默认不回 ACK：
        // 它不是对某条下行命令的应答，回 ACK 会打乱卡片自己的序号。
        if type == CardFrameType.realtime.rawValue {
            guard let cmd = payload.first else { return }
            let params = Array(payload.dropFirst())
            // 实时字幕已按用户要求不接入：卡上 PCM 帧直接丢弃，只保留录音控制命令。
            _ = cmd
            _ = params
            return
        }

        guard let cmd = payload.first else {
            sendAck(seq: frameSeq)
            return
        }
        // D5 门禁：下载期间不逐帧 ACK，只压 fileStart/fileData/fileEnd/allFilesEnd。
        // 列表、状态、删除等命令的 ACK 保持不变；下载结束后的迟到帧仍会走原逻辑。
        let isDownloadFrame = type == CardFrameType.file.rawValue
            && (cmd == CardFileCommand.fileStart.rawValue
                || cmd == CardFileCommand.fileData.rawValue
                || cmd == CardFileCommand.fileEnd.rawValue
                || cmd == CardFileCommand.allFilesEnd.rawValue)
        if suppressDownloadDataAck && download != nil && isDownloadFrame {
            // 不 ACK：下载期间的应答由「收到下一帧 / fileEnd」隐含确认。
        } else {
            sendAck(seq: frameSeq)
        }
        let params = Array(payload.dropFirst())

        if type == CardFrameType.file.rawValue && (cmd == CardFileCommand.replyList.rawValue || cmd == CardFileCommand.listDone.rawValue) {
            if cmd == CardFileCommand.replyList.rawValue {
                fileListBuffer.append(contentsOf: parseFileList(params))
            } else {
                finishFileList(.success(fileListBuffer))
            }
            return
        }

        if type == CardFrameType.file.rawValue &&
            [CardFileCommand.fileStart.rawValue, CardFileCommand.fileData.rawValue,
             CardFileCommand.fileEnd.rawValue, CardFileCommand.allFilesEnd.rawValue].contains(cmd) {
            handleDownloadFrame(cmd: cmd, params: params)
            return
        }

        if let index = pending.firstIndex(where: { !$0.finished && $0.replyType == type && $0.replyCmd == cmd }) {
            let request = pending.remove(at: index)
            request.finished = true
            request.continuation.resume(returning: params)
        }
    }

    // MARK: 发帧

    private func sendAck(seq frameSeq: UInt8) {
        download?.ackCount += 1
        let frame = CardProtocol.frame(dataType: CardFrameType.ack.rawValue,
                                       cmd: nil, params: [], seq: frameSeq)
        write(frame)
    }

    private func send(type: UInt8, cmd: UInt8, params: [UInt8] = []) {
        seq &+= 1
        let frame = CardProtocol.frame(dataType: type, cmd: cmd, params: params, seq: seq)
        write(frame)
    }

    private func write(_ frame: [UInt8]) {
        guard let peripheral, let writeCharacteristic, peripheral.state == .connected else { return }
        let writeType: CBCharacteristicWriteType = writeCharacteristic.properties.contains(.write)
            ? .withResponse : .withoutResponse
        if frame.count <= 180 {
            peripheral.writeValue(Data(frame), for: writeCharacteristic, type: writeType)
            return
        }
        var offset = 0
        while offset < frame.count {
            let end = min(offset + 180, frame.count)
            peripheral.writeValue(Data(frame[offset..<end]), for: writeCharacteristic, type: writeType)
            offset = end
        }
    }

    // MARK: 请求

    @MainActor
    private func request(
        type: UInt8,
        cmd: UInt8,
        replyCmd: UInt8,
        params: [UInt8] = [],
        timeout: TimeInterval
    ) async throws -> [UInt8] {
        try await withCheckedThrowingContinuation { continuation in
            let item = PendingRequest(replyType: type, replyCmd: replyCmd, continuation: continuation)
            pending.append(item)
            send(type: type, cmd: cmd, params: params)
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self, let index = self.pending.firstIndex(where: { $0.id == item.id }) else { return }
                let request = self.pending.remove(at: index)
                request.finished = true
                request.continuation.resume(throwing: CardDeviceError.timeout("卡片响应超时。"))
            }
        }
    }

    // MARK: 文件列表

    private func parseFileList(_ params: [UInt8]) -> [CardFile] {
        guard params.count >= 4 else { return [] }
        let count = Int(CardProtocol.u32be(params, 0))
        guard count > 0 else { return [] }
        var index = 4
        var result: [CardFile] = []
        for _ in 0..<count {
            guard index + 8 <= params.count else { break }
            let seconds = Int(CardProtocol.u32be(params, index))
            let size = Int64(CardProtocol.u32be(params, index + 4))
            index += 8
            var end = index
            while end < params.count && params[end] != 0x2E { end += 1 }
            if end < params.count { end += 1 }
            let nameBytes = Array(params[index..<min(end, params.count)])
            index = min(end, params.count)
            var name = CardProtocol.text(nameBytes)
            if name.hasSuffix(".") { name.removeLast() }
            if !name.lowercased().contains("opus") { name += ".opus" }
            guard !name.isEmpty else { continue }
            let date = seconds > 946_684_800
                ? Date(timeIntervalSince1970: TimeInterval(seconds))
                : CardFileListName.date(from: name)
            let durationMs = seconds > 0 ? seconds * 1000 : Int(size / 40 * 20)
            // 列表只是「卡上有这个文件」：是否已取回由 CardStore 结合 stub 判定，
            // 不能因为本地恰好有同名同大小的残片就标成已完成。
            result.append(CardFile(
                id: "\(descriptor.id)|\(name)|\(size)",
                name: name,
                recordedAt: date,
                durationMs: max(0, durationMs),
                byteCount: size,
                state: .onCard,
                progress: 0
            ))
        }
        return result
    }

    private func finishFileList(_ result: Result<[CardFile], Error>) {
        fileListTimeout?.cancel()
        fileListTimeout = nil
        guard let continuation = fileListContinuation else { return }
        fileListContinuation = nil
        continuation.resume(with: result)
    }

    private func armFileListTimeout() {
        fileListTimeout?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.finishFileList(.failure(CardDeviceError.timeout("读取文件列表超时。")))
        }
        fileListTimeout = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: item)
    }

    // MARK: 下载

    private func handleDownloadFrame(cmd: UInt8, params: [UInt8]) {
        guard let session = download else { return }
        do {
            switch cmd {
            case CardFileCommand.fileStart.rawValue:
                let startedName = CardProtocol.text(params)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
                if !startedName.isEmpty, startedName != session.file.name {
                    throw CardDeviceError.failed("卡片开始的是 \(startedName)，不是 \(session.file.name)；已停止")
                }
                try session.stream.handleFileStart(name: startedName)
            case CardFileCommand.fileData.rawValue:
                try session.stream.handleFileData(params)
            case CardFileCommand.fileEnd.rawValue:
                let code = params.first ?? 3
                let total = try session.stream.handleFileEnd(code: code, frameSize: session.stream.frameSize)
                finishDownload(session.id, result: .success(total), endedBy: "fileEnd code=\(code)")
            case CardFileCommand.allFilesEnd.rawValue:
                let total = try session.stream.handleAllFilesEnd()
                finishDownload(session.id, result: .success(total), endedBy: "allFilesEnd")
            default:
                break
            }
        } catch {
            _ = session.stream.closePreservingPartial()
            finishDownload(session.id, result: .failure(error), endedBy: "frame error")
        }
    }

    /// 只有 id 匹配且未 finished 时才收尾：fileEnd / 断连 / 超时 / 取消 / deinit 多路径共用，只 resume 一次。
    private func finishDownload(_ id: UUID, result: Result<Int64, Error>, endedBy: String = "unknown") {
        guard let session = download, session.id == id, !session.finished else { return }
        session.finished = true
        session.stream.watchdog.cancel()
        powerAssertion.end(session.powerId)
        download = nil
        let elapsed = max(Date().timeIntervalSince(session.startedAt), 0.001)
        let bytes = session.stream.receivedBytes
        switch result {
        case .success(let total):
            CardDiagLog.log("[CardGATT] download done name=\(session.file.name) bytes=\(total) expected=\(session.file.byteCount) elapsed=\(String(format: "%.1f", elapsed))s bps=\(Int(Double(total) / elapsed)) ack=\(session.ackCount) endedBy=\(endedBy)")
        case .failure(let error):
            CardDiagLog.log("[CardGATT] download end name=\(session.file.name) error=\(error.localizedDescription) bytes=\(bytes) elapsed=\(String(format: "%.1f", elapsed))s ack=\(session.ackCount) endedBy=\(endedBy)")
        }
        session.continuation.resume(with: result)
    }

    /// 活动超时：30 秒没有任何下载帧。保留已落盘字节，交给用户重试。
    private func handleDownloadTimeout(_ id: UUID) {
        guard let session = download, session.id == id, !session.finished else { return }
        // 先尽力让卡片停止，避免旧文件继续推、被下一次会话当成新数据。
        send(type: CardFrameType.file.rawValue, cmd: CardFileCommand.abort.rawValue, params: [])
        let bytes = session.stream.closePreservingPartial()
        let elapsed = Int(Date().timeIntervalSince(session.startedAt))
        CardDiagLog.log("[CardGATT] download timeout name=\(session.file.name) kept=\(bytes) elapsed=\(elapsed)s reason=no data for 30s")
        finishDownload(
            id,
            result: .failure(CardDeviceError.timeout("30 秒没有收到卡片数据，已保留 \(CardFormat.bytes(bytes))，可重试")),
            endedBy: "timeout"
        )
    }

    /// 取消：停看门狗、尽力让卡片停止、flush+close 保留已收部分，以 CancellationError 结束。
    private func cancelDownload() {
        guard let session = download, !session.finished else { return }
        session.cancelled = true
        session.stream.watchdog.cancel()
        send(type: CardFrameType.file.rawValue, cmd: CardFileCommand.abort.rawValue, params: [])
        let bytes = session.stream.closePreservingPartial()
        CardDiagLog.log("[CardGATT] download cancelled name=\(session.file.name) kept=\(bytes)")
        finishDownload(session.id, result: .failure(CancellationError()), endedBy: "cancelled")
    }

    /// D6：每 1MB 或 5 秒一行进度诊断。
    private func logDownloadProgress(_ session: DownloadSession) {
        let bytes = session.stream.receivedBytes
        let now = Date()
        guard bytes - session.lastDiagBytes >= 1_048_576
            || now.timeIntervalSince(session.lastDiagAt) >= 5 else { return }
        let elapsed = max(now.timeIntervalSince(session.startedAt), 0.001)
        CardDiagLog.log("[CardGATT] download progress received=\(bytes)/\(session.file.byteCount) elapsed=\(String(format: "%.1f", elapsed))s bps=\(Int(Double(bytes) / elapsed)) ack=\(session.ackCount)")
        session.lastDiagAt = now
        session.lastDiagBytes = bytes
    }

    private var writeTypeDescription: String {
        guard let writeCharacteristic else { return "none" }
        return writeCharacteristic.properties.contains(.write) ? "withResponse" : "withoutResponse"
    }

    private static func rawFileSize(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    @discardableResult
    private static func orphanRawFile(_ url: URL) -> Bool {
        let manager = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        var target = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.lastPathComponent).orphan-\(stamp)")
        var suffix = 2
        while manager.fileExists(atPath: target.path) {
            target = url.deletingLastPathComponent()
                .appendingPathComponent("\(url.lastPathComponent).orphan-\(stamp)-\(suffix)")
            suffix += 1
        }
        do {
            try manager.moveItem(at: url, to: target)
            CardDiagLog.log("[CardGATT] orphan raw=\(url.lastPathComponent) -> \(target.lastPathComponent)")
            return true
        } catch {
            CardDiagLog.log("[CardGATT] orphan failed name=\(url.lastPathComponent) error=\(error.localizedDescription)")
            return false
        }
    }

    // MARK: 小工具

    private func sendAppState(foreground: Bool) {
        send(type: CardFrameType.control.rawValue, cmd: 18, params: [foreground ? 1 : 2])
    }

    private func sendSyncTime() {
        let now = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        let year = now.year ?? 2026
        let params: [UInt8] = [
            UInt8(year & 0xFF), UInt8((year >> 8) & 0xFF),
            UInt8(now.month ?? 1), UInt8(now.day ?? 1),
            UInt8(now.hour ?? 0), UInt8(now.minute ?? 0), UInt8(now.second ?? 0)
        ]
        send(type: CardFrameType.control.rawValue, cmd: 0, params: params)
    }
}

private enum CardFileListName {
    static func date(from name: String) -> Date {
        let raw = (name as NSString).deletingPathExtension
        // 文件名前缀可能是 note / call 等任意字母；日期从第一段数字开始。
        let base = String(raw.drop(while: { !$0.isNumber }))
        guard !base.isEmpty else { return .distantPast }
        let patterns = ["yyyyMMdd-HHmmss", "yyyyMMdd_HHmmss", "yyyyMMddHHmmss"]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for pattern in patterns {
            formatter.dateFormat = pattern
            if let date = formatter.date(from: base) { return date }
        }
        // 解析失败不能返回 Date()（会把旧文件排到最新、并干扰 stopRecord 取最新文件）。
        return .distantPast
    }
}
#endif