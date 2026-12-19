import Combine
import Foundation
import UIKit

typealias CardDeviceFactory = @MainActor (CardDescriptor) throws -> CardDevice

/// 启动恢复（卡侧）失败原因。组合根负责先跑 store.recoverCardIngest()，成功才跑 raw-only。
enum CardBootstrapError: LocalizedError, Equatable {
    case notConfigured
    case recoveryFailed(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return RBCardText.c34
        case .recoveryFailed(let message):
            return RBCardText.c35(String(describing: message))
        }
    }
}

/// 录音卡的 App 侧状态中枢：连接、录音、文件状态都在这里；取回台账在 CardFetchEngine，字幕在 LiveCaptionEngine。
/// 真机默认走 GATT（D32）；只有模拟器或 RB_CARD_MOCK=1 才用 MockCardDevice。
@MainActor
final class CardStore: ObservableObject {
    static let realLedgerKey = "card.fetch.ledger.v1"
    static let mockLedgerKey = "card.fetch.ledger.mock.v1"

    @Published private(set) var linkState: CardLinkState = .disconnected
    @Published private(set) var captureState: CardCaptureState = .idle
    @Published private(set) var status: CardDeviceStatus?
    @Published private(set) var files: [CardFile] = []
    @Published private(set) var scanResults: [CardDescriptor] = []
    @Published private(set) var isScanning = false
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var lastSyncAt: Date?
    /// 连接期间重新读卡片文件列表时置 true，界面据此转圈并禁用重复点击。
    @Published private(set) var isRefreshingFiles = false
    @Published private(set) var isBootstrapping = false
    @Published private(set) var hasBootstrapped = false
    @Published private(set) var bootstrapError: CardBootstrapError?
    @Published var errorMessage: String?
    /// 上一次进程结束时卡上可能还在录（App 被杀/断连）；重开后禁止再发 start，
    /// 必须先「停止」或在卡上停止，避免同一段录音被重复开始。
    @Published private(set) var cardMayStillBeRecording = false

    /// 只有 Mock 才能在界面上标「模拟设备」。
    let isMock: Bool

    /// 取回队列与台账的唯一 owner。
    let fetch: CardFetchEngine
    /// 实时字幕状态机。
    // 实时字幕按用户要求不接入（2026-12-18）：卡上 PCM 帧丢弃。
    /// 卡片 PCM → Mac 8767；由组合根注入 endpoint/令牌，测试可注入替身。


    /// 手机录音正在占用麦克风时，卡片录音必须被拒绝。由 ContentView 注入。
    var canStartCardRecording: (() -> Bool)?
    /// 组合根注入：把已生成的 Ogg artifact 原子写入录音库。
    var ingestCardFile: ((CardIngestArtifact) async throws -> UUID)?

    /// 组合根创建的同一个启动恢复任务：先 recoverCardIngest，成功再 recoverRawOnlyTasks。
    var startupRecoveryTask: Task<Void, Error>?
    /// 启动恢复错误；bootstrap 看到它就不自动连接，也不跑 raw-only。
    var startupRecoveryError: Error?
    /// 重试入口用：重建 startupRecoveryTask 的工厂（组合根注入）。
    var startupRecoveryFactory: (() async throws -> Void)?

    private var device: CardDevice?
    private var ticker: Task<Void, Never>?
    /// 连接期间的定时重列任务：卡片按键录音不推事件，只能靠重新 listFiles 发现。
    private var listRefreshTask: Task<Void, Never>?
    private var accumulated: TimeInterval = 0
    private var startedAt: Date?
    private var cancellables: Set<AnyCancellable> = []
    private var batteryObserver: NSObjectProtocol?
    private var thermalObserver: NSObjectProtocol?

    static let recordSourceKey = "record.source"
    static let pendingStopKey = "card.capture.pendingStop"

    private var sceneActive = false
    private var recordSource: RecordSource = .phone

    /// 录音根页的来源分段读它（手机 / 录音卡）。
    var selectedSource: RecordSource { recordSource }
    private var cardPanelVisible = false
    private var liveWorkbenchVisible = false
    private var phoneRecordingActive = false
    private var phoneRecordingPaused = false

    private let stepDelay: UInt64
    private let defaults: UserDefaults
    private let deviceFactory: CardDeviceFactory?
    private let documents: URL
    private var bootstrapTask: Task<Void, Never>?
    private var bootstrapAttempted = false

    init(
        stepDelay: UInt64 = 450_000_000,
        autoConnect _: Bool? = nil,
        defaults: UserDefaults = .standard,
        fetchEnvironment: CardFetchEnvironment? = nil,
        isMock: Bool? = nil,
        deviceFactory: CardDeviceFactory? = nil,
        documents: URL? = nil
    ) {
        self.stepDelay = max(stepDelay, 1_000_000)
        self.defaults = defaults
        self.deviceFactory = deviceFactory
        self.documents = documents
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let resolvedMock = isMock ?? Self.resolveIsMock()
        self.isMock = resolvedMock
        // 冷启动直接落在卡片页时，字幕上下文要立刻成立，不能等 RecordView 的 onChange。
        self.recordSource = defaults.string(forKey: Self.recordSourceKey) == RecordSource.card.rawValue ? .card : .phone

        #if DEBUG
        if ProcessInfo.processInfo.environment["RB_CARD_RESET_BINDING"] == "1" {
            CardBindingStore.clear(defaults)
            defaults.set(false, forKey: Self.pendingStopKey)
        }
        #endif
        self.cardMayStillBeRecording = defaults.bool(forKey: Self.pendingStopKey)
        self.fetch = CardFetchEngine(
            defaults: defaults,
            ledgerKey: resolvedMock ? Self.mockLedgerKey : Self.realLedgerKey,
            environment: fetchEnvironment
        )
        self.fetch.delegate = self
        self.fetch.transfer = { [weak self] file, progress in
            guard let self else { throw CardFetchFailure.disconnected }
            try await self.transfer(file: file, progress: progress)
        }
        installRecoverTransfer()

        fetch.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        UIDevice.current.isBatteryMonitoringEnabled = true
        batteryObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.batteryStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.fetch.environmentChanged() }
        }

        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["RB_CARD_RESET"] == "1" {
            fetch.reset()
        }
        if environment["RB_CARD_FETCH"] == "0" {
            fetch.setPolicy(CardFetchPolicy(enabled: false, chargeOnly: fetch.policy.chargeOnly))
        }
        #endif
    }

    deinit {
        ticker?.cancel()
        bootstrapTask?.cancel()
        if let batteryObserver {
            NotificationCenter.default.removeObserver(batteryObserver)
        }
    }

    // MARK: - 设备选择（D32）

    static func resolveIsMock(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        #if targetEnvironment(simulator)
        return environment["RB_CARD_MOCK"] != "0"
        #else
        return environment["RB_CARD_MOCK"] == "1"
        #endif
    }

    private func makeDevice(for descriptor: CardDescriptor) throws -> CardDevice {
        if isMock {
            return MockCardDevice(descriptor: descriptor, stepDelay: stepDelay)
        }
        if let deviceFactory {
            return try deviceFactory(descriptor)
        }
        #if CARD_SDK
        return CardGATTDevice(descriptor: descriptor)
        #else
        throw CardDeviceError.failed(RBCardText.c42)
        #endif
    }

    // MARK: - 启动恢复 / 自动重连（D34）

    /// 幂等：只有成功走完启动恢复才会自动重连；失败保留错误，可 retryBootstrap。
    func bootstrap() {
        guard !hasBootstrapped, bootstrapTask == nil, !isBootstrapping else { return }
        bootstrapAttempted = true
        isBootstrapping = true
        bootstrapError = nil
        bootstrapTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.bootstrapTask = nil
                self.isBootstrapping = false
            }
            guard let recovery = self.startupRecoveryTask else {
                self.bootstrapError = .notConfigured
                return
            }
            do {
                try await recovery.value
            } catch {
                self.bootstrapError = .recoveryFailed(error.localizedDescription)
                return
            }
            if let error = self.startupRecoveryError {
                self.bootstrapError = .recoveryFailed(error.localizedDescription)
                return
            }
            self.hasBootstrapped = true
            // 成功后释放组合根任务，避免长期强持有 store/card；失败路径保留以便重试。
            self.startupRecoveryTask = nil
            try? await Task.sleep(nanoseconds: 180_000_000)
            await self.autoConnectIfNeeded()
        }
    }

    /// 清错并重建同一个 startupRecoveryTask，再重新 bootstrap。
    func retryBootstrap() {
        bootstrapTask?.cancel()
        bootstrapTask = nil
        isBootstrapping = false
        bootstrapAttempted = false
        hasBootstrapped = false
        bootstrapError = nil
        startupRecoveryError = nil
        guard let factory = startupRecoveryFactory else {
            bootstrapError = .notConfigured
            return
        }
        startupRecoveryTask = Task { try await factory() }
        bootstrap()
    }

    func failStartupRecovery(_ error: Error) {
        startupRecoveryError = error
    }

    /// 启动恢复失败时给 UI 的唯一文案；bootstrapError 优先于组合根透传的错误。
    var startupRecoveryMessage: String? {
        if let bootstrapError {
            return bootstrapError.errorDescription
        }
        if let startupRecoveryError {
            return "启动恢复失败：\(startupRecoveryError.localizedDescription)"
        }
        return nil
    }

    private func autoConnectIfNeeded() async {
        guard !linkState.isConnected, !linkState.isBusy else { return }
        if isMock {
            await connectInternal(MockCardDevice.defaultDescriptor)
            return
        }
        guard let descriptor = boundDescriptor() else { return }
        await connectInternal(descriptor)
    }

    private func boundDescriptor() -> CardDescriptor? {
        guard let binding = CardBindingStore.load(defaults) else { return nil }
        let rememberedUUID = defaults.string(forKey: CardBindingStore.peripheralKey)
        let id = binding.peripheralUUID ?? rememberedUUID ?? binding.address ?? ""
        guard !id.isEmpty else { return nil }
        return CardDescriptor(
            id: id,
            name: binding.name,
            serial: binding.serial ?? binding.address ?? "",
            rssi: 0
        )
    }

    private func rememberBinding(descriptor: CardDescriptor, status: CardDeviceStatus?) {
        guard !isMock else { return }
        let existing = CardBindingStore.load(defaults)
        let peripheralUUID = descriptor.isPeripheralUUID
            ? descriptor.id
            : (existing?.peripheralUUID ?? defaults.string(forKey: CardBindingStore.peripheralKey))
        let address: String?
        if descriptor.isMACAddress {
            address = descriptor.id
        } else if Self.isMACAddress(status?.serial ?? descriptor.serial) {
            address = status?.serial ?? descriptor.serial
        } else {
            // 这一轮拿不到 MAC 就不写地址，避免把旧地址误当成当前卡片。
            address = nil
        }
        let binding = CardBinding(
            name: (status?.name.isEmpty ?? true) ? descriptor.name : (status?.name ?? descriptor.name),
            address: address,
            peripheralUUID: peripheralUUID,
            serial: (status?.serial.isEmpty ?? true) ? descriptor.serial : (status?.serial ?? descriptor.serial),
            lastConnectedAt: Date()
        )
        CardBindingStore.save(binding, defaults)
        if let peripheralUUID {
            defaults.set(peripheralUUID, forKey: CardBindingStore.peripheralKey)
        }
    }

    private static func isMACAddress(_ value: String) -> Bool {
        CardDescriptor(id: value, name: "", serial: "", rssi: 0).isMACAddress
    }

    // MARK: - 派生状态

    var isConnected: Bool { linkState.isConnected }
    var captureElapsed: TimeInterval { currentElapsed }
    /// 只有卡片上「还没有本地副本」的文件才算待取回（D34）。
    var filesOnCardCount: Int {
        files.filter { $0.state.isOnCard && $0.localState == .none }.count
    }
    var selectedDownloadableCount: Int { filesOnCardCount }

    var statusSubtitle: String {
        guard let status else { return "点击连接录音卡" }
        return "SN ····\(status.serialSuffix) · \(status.firmware)"
    }

    var recentFiles: [CardFile] {
        Array(files.prefix(3))
    }

    // MARK: - 扫描 / 连接

    func scan() async {
        guard !linkState.isConnected, !linkState.isBusy else { return }
        isScanning = true
        scanResults = []
        linkState = .scanning
        errorMessage = nil

        if isMock {
            try? await Task.sleep(nanoseconds: stepDelay)
            scanResults = [MockCardDevice.defaultDescriptor]
        } else {
            #if CARD_SDK
            let found = await CardGATTScanner.shared.scan(timeout: 6)
            scanResults = found
            if found.isEmpty {
                errorMessage = RBCardText.c41
            }
            #else
            errorMessage = RBCardText.c42
            #endif
        }

        isScanning = false
        if !linkState.isConnected {
            linkState = .disconnected
        }
    }

    /// 手动连接：先等启动恢复，再走与自动连接同一条 guard。
    func connect(_ descriptor: CardDescriptor) async {
        if let task = bootstrapTask {
            await task.value
        }
        guard hasBootstrapped else {
            errorMessage = bootstrapError?.errorDescription ?? "启动恢复未完成，暂不能连接卡片。"
            return
        }
        await connectInternal(descriptor)
    }

    private func connectInternal(_ descriptor: CardDescriptor) async {
        guard !linkState.isConnected, !linkState.isBusy else { return }
        linkState = .connecting
        errorMessage = nil

        var candidate: CardDevice?
        do {
            let made = try makeDevice(for: descriptor)
            candidate = made
            try await made.connect()
            // BLE 已就绪就算连上：卡片可能还在收尾上一次传输，status/list 会慢或超时，
            // 不能因此把「已连接」判失败；查询放到后台带重试，结果回来再刷新界面。
            device = made
            linkState = .connected
            scanResults = []
            rememberBinding(descriptor: descriptor, status: nil)
            startListRefreshLoop()
            Task { @MainActor [weak self] in
                guard let self else { return }
                made.resetTransferBeforeQuery()
                for attempt in 0..<4 {
                    do {
                        let newStatus = try await made.status()
                        let newFiles = try await made.listFiles()
                        guard self.linkState.isConnected, self.device === made else { return }
                        CardDiagLog.log("[CardGATT] query ok attempt=\(attempt) files=\(newFiles.count)")
                        self.absorbCardFiles(newFiles, newStatus: newStatus)
                        self.errorMessage = nil
                        return
                    } catch {
                        CardDiagLog.log("[CardGATT] query failed attempt=\(attempt) err=\(error.localizedDescription)")
                        if attempt < 3 {
                            made.resetTransferBeforeQuery()
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                        }
                    }
                }
                guard self.linkState.isConnected, self.device === made else { return }
                self.errorMessage = RBCardText.c52
            }
            startListRefreshLoop()
        } catch {
            candidate?.disconnect()
            device = nil
            status = nil
            stopListRefreshLoop()
            linkState = .failed("连接失败，请确认卡片已开机且在附近。")
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? "连接失败，请确认卡片已开机且在附近。"
        }
    }

    /// 一次 list 结果的唯一归并入口：连接时与连接期间的重列都走这里。
    private func absorbCardFiles(_ rawFiles: [CardFile], newStatus: CardDeviceStatus?) {
        if let newStatus {
            status = newStatus
        }
        let sorted = rawFiles.sorted { $0.recordedAt > $1.recordedAt }
        let serial = status?.serial ?? ""
        // 先按台账 reconcile，再套本地 stub（唯一入口），最后交给引擎 discover。
        let reconciled = fetch.reconcile(files: sorted, serial: serial)
        // 正在传输的那一份不能被一次重列打回「未取回」：卡片的 listFiles 里没有进度。
        let inFlight = files.filter { $0.state == .downloading }
        files = applyCardFiles(reconciled)
        for item in inFlight {
            let key = fetch.identity(for: item)
            if let index = files.firstIndex(where: { fetch.identity(for: $0) == key }) {
                files[index].state = .downloading
                files[index].progress = item.progress
            }
        }
        lastSyncAt = Date()
        fetch.updateConnection(serial: serial, files: files)
        // 启动恢复早于连接，拿不到型号/时长，会把已落盘的 complete 记成 pendingProbe；
        // 连上后再用当前型号（CB08）补一次本地入库，避免用户只能手动点「重试」。
        Task { @MainActor [weak self] in
            guard let self else { return }
            for file in self.files where file.localState == .rawReady {
                await self.retryIngest(file)
            }
        }
    }

    /// 连接期间重新读一次卡片文件列表。卡片自己按键录的音不会推事件，
    /// 不重列就只能断开重连才看得见（真机缺口，见 wiki 26 §19）。
    /// - Parameter silent: 自动重列时为 true，不把失败写进界面错误条。
    @discardableResult
    func refreshCardFiles(silent: Bool = true) async -> Bool {
        guard linkState.isConnected, let device, !isRefreshingFiles else { return false }
        isRefreshingFiles = true
        defer { isRefreshingFiles = false }
        do {
            let newStatus = try await device.status()
            let newFiles = try await device.listFiles()
            // 期间可能被用户断开：晚到的列表不能把界面又写回“已连接”。
            guard linkState.isConnected else { return false }
            absorbCardFiles(newFiles, newStatus: newStatus)
            if !silent { errorMessage = nil }
            return true
        } catch {
            if !silent {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? "读取卡片文件失败，请稍后重试。"
            }
            return false
        }
    }

    /// 连接期间每 45 秒重列一次；只在「前台、没在录音、没在传输」时真的发命令，
    /// 避免和录音/取回抢同一条 BLE 链路。
    private static let listRefreshInterval: UInt64 = 45_000_000_000

    private func startListRefreshLoop() {
        stopListRefreshLoop()
        listRefreshTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.listRefreshInterval)
                guard let self, !Task.isCancelled, self.linkState.isConnected else { return }
                guard self.sceneActive, !self.captureState.isActive, !self.isRefreshingFiles else { continue }
                guard !self.files.contains(where: { $0.state == .downloading }) else { continue }
                _ = await self.refreshCardFiles()
            }
        }
    }

    private func stopListRefreshLoop() {
        listRefreshTask?.cancel()
        listRefreshTask = nil
    }

    func disconnect() {
        let wasCapturing = captureState.isActive
        ticker?.cancel()
        ticker = nil
        stopListRefreshLoop()
        fetch.connectionLost()
        device?.disconnect()
        device = nil
        status = nil
        captureState = .idle
        elapsed = 0
        accumulated = 0
        startedAt = nil
        linkState = .disconnected
        if wasCapturing {
            // 断连也算本轮结束：清掉字幕定稿，但不影响用户开关。
            }
    }

    // MARK: - 本地命中（D34）

    /// 卡片文件列表的唯一入口：读 stub，标 localState、aliases、rawFileName。
    func applyCardFiles(_ rawFiles: [CardFile]) -> [CardFile] {
        let stubs = CardIngestService.allStubs(documents: documents)
        guard !stubs.isEmpty else { return rawFiles }
        return rawFiles.map { file in
            var updated = file
            guard let match = matchStub(for: file, in: stubs) else { return updated }
            switch match.status {
            case .ingested:
                updated.localState = .ingested
            case .complete:
                updated.localState = .rawReady
            case .downloading:
                updated.localState = .none
            }
            return updated
        }
    }

    /// 只有两种 stub 能认领卡片文件：
    /// 1) 已入库（同卡同名）；
    /// 2) 完整但未入库，且是正式下载（nameSource=.card）、同卡、标称大小一致。
    /// legacyLocal+.complete 一律不认领：旧本地录音改名来的 raw 大小可能恰好相同，但不是卡片上这份。
    private func matchStub(for file: CardFile, in stubs: [CardMetaStub]) -> CardMetaStub? {
        let serial = status?.serial ?? ""
        let sameCard = stubs.filter { stub in
            guard !serial.isEmpty, !stub.serial.isEmpty else { return true }
            return stub.serial == serial
        }
        if let exact = sameCard.first(where: { stub in
            guard stub.cardName == file.name || stub.aliases.contains(file.name) else { return false }
            switch stub.status {
            case .ingested:
                return true
            case .complete:
                return stub.nameSource == .card
                    && !serial.isEmpty && stub.serial == serial
                    && (stub.listedByteCount ?? stub.byteCount) == file.byteCount
            case .downloading:
                return false
            }
        }) {
            return exact
        }
        let legacy = sameCard.filter {
            guard $0.status == .ingested, $0.nameSource == .legacyLocal, $0.byteCount == file.byteCount else { return false }
            // 只按大小会在同目录出现同大小文件时把别人的 stub 认领过来；旧 stub 没有 cardName，至少要能对上文件名。
            return $0.rawFileName == file.name || $0.cardName == file.name || $0.aliases.contains(file.name)
        }
        return legacy.count == 1 ? legacy[0] : nil
    }

    /// 已入库卡片文件对应的本机录音 localId（用于从卡片行跳到录音详情）。
    /// stub 是入库后的权威映射；旧 stub 没写 localId 时按确定性公式补算。
    func ingestedLocalId(for file: CardFile) -> UUID? {
        let stubs = CardIngestService.allStubs(documents: documents)
        guard let stub = matchStub(for: file, in: stubs), stub.status == .ingested else { return nil }
        if let raw = stub.localId, let id = UUID(uuidString: raw) { return id }
        guard let sha = stub.rawSHA256, let frame = stub.frameSize, !stub.serial.isEmpty else { return nil }
        let cardName = stub.cardName.isEmpty ? file.name : stub.cardName
        guard !cardName.isEmpty, stub.byteCount > 0 else { return nil }
        return CardIngestService.localId(
            serial: stub.serial,
            cardName: cardName,
            byteCount: stub.byteCount,
            rawSHA256: sha,
            frameSize: frame
        )
    }

    // MARK: - 录制

    func startCapture() async {
        guard isConnected, captureState == .idle, let device else { return }
        if cardMayStillBeRecording {
            errorMessage = RBCardText.c43
            return
        }
        if let canStartCardRecording, !canStartCardRecording() {
            errorMessage = RBCardText.c44
            return
        }
        errorMessage = nil
        captureState = .recording
        accumulated = 0
        startedAt = Date()
        elapsed = 0
        startTicker()

        do {
            try await device.startRecord()
            cardMayStillBeRecording = true
            defaults.set(true, forKey: Self.pendingStopKey)
                } catch {
            ticker?.cancel()
            ticker = nil
            captureState = .idle
            startedAt = nil
            errorMessage = RBCardText.c45
            }
    }

    func pauseCapture() async {
        guard captureState == .recording, let device else { return }
        accumulated = currentElapsed
        startedAt = nil
        captureState = .paused
        elapsed = accumulated
        do {
            try await device.pauseRecord()
        } catch {
            errorMessage = RBCardText.c46
        }
    }

    func resumeCapture() async {
        guard captureState == .paused, let device else { return }
        startedAt = Date()
        captureState = .recording
        startTicker()
        do {
            try await device.resumeRecord()
        } catch {
            errorMessage = RBCardText.c47
        }
    }

    func stopCapture() async {
        guard captureState != .idle, let device else { return }
        let total = currentElapsed
        ticker?.cancel()
        ticker = nil
        captureState = .idle
        elapsed = 0
        accumulated = 0
        startedAt = nil

        // 本轮结束：字幕收起并清空上一轮定稿，下一轮不重复显示。用户开关不变。


        do {
            let newFile = try await device.stopRecord()
            cardMayStillBeRecording = false
            defaults.set(false, forKey: Self.pendingStopKey)
            files.removeAll { $0.name == newFile.name }
            files.insert(newFile, at: 0)
            // 先套本地 stub，避免刚录完的文件与既有 raw 撞名时被重复取回。
            files = applyCardFiles(files)
            lastSyncAt = Date()
            // 新文件再交给引擎发现（是否自动取回由策略与前台决定）。
            fetch.updateConnection(serial: status?.serial ?? "", files: files)
            if total < 1 {
                elapsed = 0
            }
        } catch {
            errorMessage = RBCardText.c48
        }
    }

    /// 上次进程被杀时卡可能还在录：重开后先收尾停止卡片并清 pendingStop 标记。
    func stopPendingCapture() async {
        guard cardMayStillBeRecording, let device else { return }
        errorMessage = nil
        do {
            let newFile = try await device.stopRecord()
            cardMayStillBeRecording = false
            defaults.set(false, forKey: Self.pendingStopKey)
            files.removeAll { $0.name == newFile.name }
            files.insert(newFile, at: 0)
            files = applyCardFiles(files)
            lastSyncAt = Date()
            fetch.updateConnection(serial: status?.serial ?? "", files: files)
        } catch {
            errorMessage = RBCardText.c48
        }
    }

    // MARK: - 文件与取回

    /// 手动取回单个文件：本地已有副本的直接跳过（D34）。
    func fetch(_ fileId: String) async {
        guard let file = files.first(where: { $0.id == fileId }) else { return }
        guard file.localState == .none else {
            errorMessage = RBCardText.c50
            return
        }
        errorMessage = nil
        let identity = fetch.identity(for: file)
        guard let queued = fetch.enqueue(file, manual: true) else {
            if fetch.isFetched(identity), let index = files.firstIndex(where: { $0.id == fileId }) {
                files[index].state = .downloaded
                files[index].progress = 1
            }
            return
        }
        let completion = await fetch.waitForCompletion(identity: queued)
        switch completion {
        case .fetched:
            break
        case let .blocked(failure), let .failed(failure):
            errorMessage = failure.message
        case let .deferred(reason):
            errorMessage = reason
        case .cancelled:
            break
        }
    }

    /// 全部取回：跳过本地命中；blocked 的文件也算目标（手动会清掉 blocked 标记）。
    func fetchAll() async {
        var identities: [String] = []
        for file in files where file.localState == .none {
            guard file.isSelectable || fetch.isBlocked(fetch.identity(for: file)) else { continue }
            if let identity = fetch.enqueue(file, manual: true) {
                identities.append(identity)
            }
        }
        for identity in identities {
            _ = await fetch.waitForCompletion(identity: identity)
        }
    }

    func delete(_ fileId: String) {
        guard let index = files.firstIndex(where: { $0.id == fileId }) else { return }
        let file = files[index]
        let identity = fetch.identity(for: file)
        fetch.cancel(identity)
        fetch.removeLedger(identity)
        files.remove(at: index)
        let device = self.device
        Task { try? await device?.delete(fileId: fileId) }
        fetch.updateConnection(serial: status?.serial ?? "", files: files)
        fetch.environmentChanged()
    }

    func clearError() {
        errorMessage = nil
    }

    // MARK: - raw 恢复（D34）

    /// rawReady 行的「立即入库」：只走本地 raw → Ogg，绝不重新下载。
    func retryIngest(_ file: CardFile) async {
        errorMessage = nil
        guard let stub = findStub(for: file) else {
            errorMessage = CardIngestError.stubMissing(file.name).errorDescription
            return
        }
        guard let rawName = validRawFileName(stub.rawFileName) else {
            errorMessage = RBCardText.c49
            return
        }
        let rawURL = CardRawStorage.url(for: rawName, documents: documents)
        do {
            let data = try verifiedRawData(at: rawURL, stub: stub)
            var updated = stub
            if updated.frameSize == nil {
                let detected = CardFrameSizeDetector.detect(
                    byteCount: data.count,
                    durationMs: file.durationMs,
                    persistedFrameSize: nil,
                    modelName: status?.name,
                    serial: stub.serial
                )
                if let frameSize = detected.frameSize {
                    updated.frameSize = frameSize
                    updated.probeState = nil
                    try CardIngestService.writeStub(updated, documents: documents)
                    // 启动恢复可能早于连接把任务标成 pendingProbe；帧长一到就唤醒，
                    // 否则 waitForCompletion 会一直等一个没人发的探针回调。
                    fetch.resumePendingFrameSizeProbes()
                }
            }
            let identity = CardFetchEngine.recoveredIdentity(fileName: rawName)
            fetch.enqueueRecoveredRaw(
                identity: identity,
                rawURL: rawURL,
                metadata: recoveredMeta(for: updated, data: data, rawName: rawName)
            )
            let completion = await fetch.waitForCompletion(identity: identity)
            switch completion {
            case .fetched:
                markIngested(stub)
            case let .blocked(failure), let .failed(failure):
                errorMessage = failure.message
            case let .deferred(reason):
                errorMessage = reason
            case .cancelled:
                break
            }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }

    /// 启动恢复第二步：扫 raw-only stub（跳过 ingested），只入队、不下载。
    func recoverRawOnlyTasks() async {
        // complete 覆盖卡片命名与 legacyLocal（用户手选本地名）两种 raw；ingested 已入库，必须跳过。
        for stub in CardIngestService.allStubs(documents: documents) where stub.status == .complete {
            guard let rawName = validRawFileName(stub.rawFileName) else { continue }
            let rawURL = CardRawStorage.url(for: rawName, documents: documents)
            guard FileManager.default.fileExists(atPath: rawURL.path) else { continue }
            guard let data = try? Data(contentsOf: rawURL), !data.isEmpty else { continue }
            fetch.enqueueRecoveredRaw(
                identity: CardFetchEngine.recoveredIdentity(fileName: rawName),
                rawURL: rawURL,
                metadata: recoveredMeta(for: stub, data: data, rawName: rawName)
            )
        }
    }

    /// 组合恢复任务的完整元数据。stub 缺 SHA 时按 raw 现算，避免重启后拿不到身份。
    private func recoveredMeta(for stub: CardMetaStub, data: Data, rawName: String) -> CardRecoveredRawMeta {
        var sha = stub.rawSHA256
        if sha?.isEmpty != false {
            sha = CardIngestService.sha256Hex(data)
        }
        return CardRecoveredRawMeta(
            name: rawName,
            byteCount: Int64(data.count),
            serial: stub.serial,
            cardName: stub.cardName,
            rawSHA256: sha,
            recordedAt: stub.recordedAt,
            frameSize: stub.frameSize,
            probeState: stub.probeState,
            nameSource: stub.nameSource,
            aliases: stub.aliases
        )
    }

    private func findStub(for file: CardFile) -> CardMetaStub? {
        let serial = status?.serial
        let stubs = CardIngestService.allStubs(documents: documents)
        let sameCard = stubs.filter { stub in
            guard let serial, !serial.isEmpty, !stub.serial.isEmpty else { return true }
            return stub.serial == serial
        }
        if let exact = sameCard.first(where: { stub in
            (stub.cardName == file.name || stub.aliases.contains(file.name))
                && (stub.byteCount == 0 || stub.byteCount == file.byteCount)
        }) {
            return exact
        }
        let legacy = sameCard.filter {
            $0.nameSource == .legacyLocal && $0.byteCount == file.byteCount
        }
        return legacy.count == 1 ? legacy[0] : nil
    }

    private func validRawFileName(_ value: String) -> String? {
        guard !value.isEmpty, !value.hasPrefix("/"), !value.contains("..") else { return nil }
        let name = (value as NSString).lastPathComponent
        guard !name.isEmpty, name == value else { return nil }
        return name
    }

    private func verifiedRawData(at url: URL, stub: CardMetaStub) throws -> Data {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CardIngestError.rawMissing(url.lastPathComponent)
        }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            throw CardIngestError.emptyRaw
        }
        if stub.byteCount > 0, Int64(data.count) != stub.byteCount {
            throw CardIngestError.frameSizeMismatch(bytes: data.count, frameSize: max(1, stub.frameSize ?? 1))
        }
        if let sha = stub.rawSHA256, !sha.isEmpty,
           CardIngestService.sha256Hex(data) != sha {
            throw CardIngestError.invalidFrame(index: -1, reason: "原始文件 SHA 与元数据不一致")
        }
        return data
    }

    // MARK: - 取回内部实现（下载 → 帧长 → Ogg → 原子入库，D34）

    private func transfer(
        file: CardFile,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws {
        guard let device, let currentStatus = status else {
            throw CardFetchFailure.disconnected
        }
        // Mock 只改内存状态，不写 Documents（D32）。
        if isMock {
            _ = try await device.download(fileId: file.id, progress: progress)
            return
        }
        guard let rawName = validRawFileName(file.name) else {
            throw CardFetchFailure.transfer("文件名不合法，无法保存原始文件。")
        }
        let rawURL = CardRawStorage.url(for: rawName, documents: documents)
        let existing = CardIngestService.readStub(forRawFileName: rawName, documents: documents)
        var stub = existing ?? CardMetaStub(
            serial: currentStatus.serial,
            cardName: file.name,
            byteCount: file.byteCount,
            rawSHA256: nil,
            recordedAt: file.recordedAt,
            status: .downloading,
            nameSource: .card,
            aliases: [],
            rawFileName: rawName
        )
        // 续传归属只在这里判定：设备层拿不到 status().serial，不能单独判断「这份残片是不是这张卡的」。
        let localSize = rawFileSize(rawURL)
        let sameName = existing.map { $0.cardName == file.name || $0.aliases.contains(file.name) } ?? false
        let sameSerial = existing.map { !$0.serial.isEmpty && $0.serial == currentStatus.serial } ?? false
        let listedSize = existing.map { $0.listedByteCount ?? $0.byteCount }
        let canResume = existing?.status == .downloading
            && sameName && sameSerial && listedSize == file.byteCount
            && localSize > 0 && localSize < file.byteCount
        if localSize > 0 && !canResume {
            // 改名失败就停：绝不能把归属不明的残片当成本次目标覆盖掉。
            guard orphanRawFile(rawURL) else {
                throw CardFetchFailure.transfer("旧残片无法改名，已停止以免覆盖")
            }
        }
        stub.serial = currentStatus.serial
        stub.cardName = file.name
        stub.byteCount = canResume ? localSize : 0
        stub.listedByteCount = file.byteCount
        stub.rawFileName = rawName
        stub.status = .downloading
        stub.nameSource = .card
        try CardIngestService.writeStub(stub, documents: documents)

        let returnedBytes = try await downloadWithBusyWait(
            device: device, fileId: file.id, progress: progress
        )

        let data: Data
        do {
            data = try Data(contentsOf: rawURL)
        } catch {
            throw CardFetchFailure.transfer("原始文件没有落盘：\(error.localizedDescription)")
        }
        guard Int64(data.count) == returnedBytes else {
            throw CardFetchFailure.transfer(
                "落盘字节不一致：卡片报告 \(returnedBytes)，本地 \(data.count)；已保留，可重试"
            )
        }
        guard !data.isEmpty else {
            throw CardFetchFailure.transfer("原始文件是空的。")
        }
        let sha = CardIngestService.sha256Hex(data)
        let detected = CardFrameSizeDetector.detect(
            byteCount: data.count,
            durationMs: file.durationMs,
            persistedFrameSize: stub.frameSize,
            modelName: currentStatus.name,
            serial: currentStatus.serial
        )
        stub.byteCount = Int64(data.count)
        if let listed = stub.listedByteCount, listed > Int64(data.count) {
            CardDiagLog.log("[CardStore] short but accepted listed=\(listed) actual=\(data.count) name=\(rawName)")
        }
        stub.rawSHA256 = sha
        stub.recordedAt = file.recordedAt
        switch detected {
        case let .known(frameSize, _, _):
            stub.frameSize = frameSize
            stub.probeState = nil
            stub.status = .complete
            try CardIngestService.writeStub(stub, documents: documents)
            let artifact = try CardIngestService.makeArtifact(
                rawURL: rawURL,
                stub: stub,
                frameSize: frameSize,
                recordingsDirectory: recordingsDirectory
            )
            guard let ingest = ingestCardFile else {
                throw CardFetchFailure.ingestUnavailable
            }
            _ = try await ingest(artifact)
            markIngested(stub)
        case .pendingProbe, .ambiguous:
            if let probed = resolveFrameSize(raw: data, durationMs: nil) {
                stub.frameSize = probed
                stub.probeState = nil
                stub.status = .complete
                try CardIngestService.writeStub(stub, documents: documents)
                let artifact = try CardIngestService.makeArtifact(
                    rawURL: rawURL,
                    stub: stub,
                    frameSize: probed,
                    recordingsDirectory: recordingsDirectory
                )
                guard let ingest = ingestCardFile else {
                    throw CardFetchFailure.ingestUnavailable
                }
                _ = try await ingest(artifact)
                markIngested(stub)
                return
            }
            stub.status = .complete
            stub.probeState = "pendingProbe"
            try CardIngestService.writeStub(stub, documents: documents)
            throw CardFetchFailure.frameSizeProbePending(
                rawURL: rawURL,
                metadata: recoveredMeta(for: stub, data: data, rawName: rawName)
            )
        }
    }

    /// 设备错误统一映射为取回层错误（D8）。
    private func mapDeviceError(_ error: CardDeviceError) -> CardFetchFailure {
        switch error {
        case .notConnected: return .disconnected
        case .timeout(let message): return .transfer(message)
        case .offsetTooLarge: return .offsetTooLarge
        case .busy: return .busy
        case .failed(let message): return .transfer(message)
        }
    }

    /// 下载期间的 .busy：先等旧会话收尾（3 × 200ms），仍忙再交给引擎 1 秒后自动重试。
    private func downloadWithBusyWait(
        device: CardDevice,
        fileId: String,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws -> Int64 {
        var waited = 0
        while true {
            do {
                return try await device.download(fileId: fileId, progress: progress)
            } catch let error as CardFetchFailure {
                throw error
            } catch let error as CardDeviceError {
                if error == .busy {
                    guard waited < 3 else { throw CardFetchFailure.busy }
                    waited += 1
                    try await Task.sleep(nanoseconds: 200_000_000)
                    continue
                }
                throw mapDeviceError(error)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw CardFetchFailure.transfer(error.localizedDescription)
            }
        }
    }

    private func rawFileSize(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// 不能续传的旧残片只改名不删除，留证据也防止被误当成本次结果。
    /// 返回是否改成功；失败时调用方必须停下，不能再按 0 字节打开同名文件。
    @discardableResult
    private func orphanRawFile(_ url: URL) -> Bool {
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
            CardDiagLog.log("[CardStore] orphan raw=\(url.lastPathComponent) -> \(target.lastPathComponent)")
            return true
        } catch {
            CardDiagLog.log("[CardStore] orphan failed name=\(url.lastPathComponent) error=\(error.localizedDescription)")
            return false
        }
    }

    /// 组合根注入 fetch.recoverTransfer 的实现：只读本地 raw，不下载。
    func installRecoverTransfer() {
        fetch.recoverTransfer = { [weak self] task, progress in
            guard let self else { throw CardFetchFailure.disconnected }
            try await self.recoverTransfer(task: task, progress: progress)
        }
    }

    private func recoverTransfer(
        task: CardFetchTask,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws {
        guard let rawURL = task.rawURL else {
            throw CardFetchFailure.fileMissing
        }
        let rawName = rawURL.lastPathComponent
        let meta = task.recoveredMeta
        // 优先使用入队时携带的完整元数据；stub 只作为补充/回退，重启后不必依赖它存在。
        var stub: CardMetaStub
        if let existing = CardIngestService.readStub(forRawFileName: rawName, documents: documents) {
            stub = existing
        } else if let meta {
            stub = CardMetaStub(
                serial: meta.serial,
                cardName: meta.cardName.isEmpty ? rawName : meta.cardName,
                byteCount: meta.byteCount,
                rawSHA256: meta.rawSHA256,
                recordedAt: meta.recordedAt,
                status: .complete,
                nameSource: meta.nameSource,
                aliases: meta.aliases,
                rawFileName: rawName,
                frameSize: meta.frameSize,
                probeState: meta.probeState
            )
        } else {
            throw CardIngestError.stubMissing(rawName)
        }
        if let meta {
            if !meta.serial.isEmpty { stub.serial = meta.serial }
            if !meta.cardName.isEmpty { stub.cardName = meta.cardName }
            if meta.byteCount > 0 { stub.byteCount = meta.byteCount }
            if let sha = meta.rawSHA256, !sha.isEmpty { stub.rawSHA256 = sha }
            if meta.recordedAt.timeIntervalSince1970 > 0 { stub.recordedAt = meta.recordedAt }
            if let frame = meta.frameSize { stub.frameSize = frame }
            if let probe = meta.probeState { stub.probeState = probe }
            if meta.nameSource != .unknown { stub.nameSource = meta.nameSource }
            if !meta.aliases.isEmpty { stub.aliases = meta.aliases }
        }

        let data = try verifiedRawData(at: rawURL, stub: stub)
        var frameSize = stub.frameSize
        if frameSize == nil {
            let detected = CardFrameSizeDetector.detect(
                byteCount: data.count,
                durationMs: nil,
                persistedFrameSize: nil,
                modelName: status?.name,
                serial: stub.serial
            )
            frameSize = detected.frameSize
        }
        if frameSize == nil {
            frameSize = resolveFrameSize(raw: data, durationMs: nil)
        }
        guard let frameSize else {
            stub.byteCount = Int64(data.count)
            stub.rawSHA256 = CardIngestService.sha256Hex(data)
            stub.status = .complete
            stub.probeState = "pendingProbe"
            try CardIngestService.writeStub(stub, documents: documents)
            throw CardFetchFailure.frameSizeProbePending(
                rawURL: rawURL,
                metadata: recoveredMeta(for: stub, data: data, rawName: rawName)
            )
        }

        stub.byteCount = Int64(data.count)
        stub.rawSHA256 = CardIngestService.sha256Hex(data)
        stub.frameSize = frameSize
        stub.probeState = nil
        stub.status = .complete
        try CardIngestService.writeStub(stub, documents: documents)

        progress(0.1)
        let artifact = try CardIngestService.makeArtifact(
            rawURL: rawURL,
            stub: stub,
            frameSize: frameSize,
            recordingsDirectory: recordingsDirectory
        )
        guard let ingest = ingestCardFile else {
            throw CardFetchFailure.ingestUnavailable
        }
        _ = try await ingest(artifact)
        progress(1)
        markIngested(stub)
    }

    private var recordingsDirectory: URL {
        documents.appendingPathComponent("recordings", isDirectory: true)
    }

    private func markIngested(_ stub: CardMetaStub) {
        let names: Set<String> = [stub.rawFileName, stub.cardName].compactMap { $0 }.reduce(into: []) { $0.insert($1) }
        let aliases = Set(stub.aliases)
        for index in files.indices where names.contains(files[index].name) || aliases.contains(files[index].name) {
            files[index].localState = .ingested
        }
    }

    // MARK: - 取回策略 / 前台 / 来源

    func setFetchPolicy(enabled: Bool, chargeOnly: Bool) {
        fetch.setPolicy(CardFetchPolicy(enabled: enabled, chargeOnly: chargeOnly))
    }

    func isFetchBlocked(_ file: CardFile) -> Bool {
        fetch.isBlocked(fetch.identity(for: file))
    }

    /// blocked 行的「重试」：清台账并提升为手动任务。
    func retryBlocked(_ file: CardFile) {
        fetch.retryBlocked(fetch.identity(for: file))
    }

    func retryFetch(_ file: CardFile) {
        Task { @MainActor [weak self] in
            await self?.fetch(file.id)
        }
    }

    /// 前台/后台切换：先刷新连接，再交给引擎。
    func setForeground(_ foreground: Bool) {
        if foreground {
            device?.recoverStaleDownloadIfNeeded()
        }
        if linkState.isConnected {
            fetch.updateConnection(serial: status?.serial ?? "", files: files)
        }
        fetch.setForeground(foreground)
        setSceneActive(foreground)
        if foreground, linkState.isConnected {
            Task { @MainActor [weak self] in
                _ = await self?.refreshCardFiles()
            }
        }
    }

    func setSceneActive(_ active: Bool) {
        guard sceneActive != active else { return }
        sceneActive = active
    }

    func setRecordSource(_ source: RecordSource) {
        guard recordSource != source else { return }
        recordSource = source
        defaults.set(source.rawValue, forKey: Self.recordSourceKey)
    }

    func setCardPanelVisible(_ visible: Bool) {
        cardPanelVisible = visible
    }

    func setLiveWorkbenchVisible(_ visible: Bool) {
        liveWorkbenchVisible = visible
    }

    /// 手机录音开始/结束：卡面据此禁用起录（互斥）。
    func setPhoneRecordingActive(_ active: Bool) {
        phoneRecordingActive = active
    }

    func setPhoneRecordingPaused(_ paused: Bool) {
        phoneRecordingPaused = paused
    }

    func prepareForPhoneRecording() {
        phoneRecordingActive = true
    }

    /// 无实时字幕/无 Mac 探针时，帧长只认「已持久化 / A5 型号」两类证据（方案 51 非目标）。
    private func resolveFrameSize(raw: Data, durationMs: Int?) -> Int? {
        let detected = CardFrameSizeDetector.detect(
            byteCount: raw.count,
            durationMs: durationMs,
            persistedFrameSize: nil,
            modelName: status?.name,
            serial: status?.serial
        )
        return detected.frameSize
    }

    // MARK: - 计时

    private var currentElapsed: TimeInterval {
        var value = accumulated
        if let startedAt, captureState == .recording {
            value += Date().timeIntervalSince(startedAt)
        }
        return max(0, value)
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard let self, !Task.isCancelled else { return }
                if self.captureState == .recording {
                    self.elapsed = self.currentElapsed
                }
            }
        }
    }
}

// MARK: - 取回引擎回调

extension CardStore: CardFetchEngineDelegate {
    private func fileIndex(forIdentity identity: String) -> Int? {
        files.firstIndex { fetch.identity(for: $0) == identity }
    }

    func cardFetchWillStart(identity: String) {
        guard let index = fileIndex(forIdentity: identity) else { return }
        files[index].state = .downloading
        files[index].progress = 0
        errorMessage = nil
    }

    func cardFetchDidUpdate(identity: String, progress: Double) {
        guard let index = fileIndex(forIdentity: identity) else { return }
        files[index].progress = progress
    }

    func cardFetchDidFinish(identity: String, error: CardFetchFailure?) {
        guard let index = fileIndex(forIdentity: identity) else { return }
        guard let error else {
            files[index].state = .downloaded
            files[index].progress = 1
            lastSyncAt = Date()
            errorMessage = nil
            return
        }
        if fetch.isBlocked(identity) {
            // blocked 不新增 CardFileState，保持「未取回」由 blockedIdentities 标记。
            files[index].state = .onCard
            files[index].progress = 0
        } else {
            files[index].state = .failed(error.message)
        }
        errorMessage = error.message
    }

    func cardFetchDidDefer(identity: String, reason: String) {
        guard let index = fileIndex(forIdentity: identity) else { return }
        let progress = files[index].progress
        files[index].state = .onCard
        files[index].progress = progress
        errorMessage = reason
    }

    func cardFetchDidCancel(identity: String) {
        guard let index = fileIndex(forIdentity: identity) else { return }
        files[index].state = .onCard
        files[index].progress = 0
    }
}
