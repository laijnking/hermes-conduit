import Combine
import Foundation
import UIKit

// MARK: - 取回阶段

/// 单次下载的时间预算。按最坏 2 KB/s（录音码率）估算，19.9 MB 约 2 小时 45 分；
/// 60 分钟会在接近完成时强制转手动，因此放宽到 4 小时。总量 3×byteCount 仍限制无限重下。
private let cardFetchAttemptTimeBudget: TimeInterval = 4 * 3600

/// 取回引擎对外的阶段。UI 只读这一份状态。
enum CardFetchPhase: Equatable {
    case idle
    case waiting(String)
    case fetching(fileName: String, completed: Int, total: Int)
    case paused(String)
    case finished(String)
}

/// 取回策略：默认开，默认不限制充电。
struct CardFetchPolicy: Equatable {
    var enabled: Bool = true
    var chargeOnly: Bool = false
}

/// 任务来源：卡片文件（需要连接、需要下载）与已取回 raw（只要入库，不需要连接）。
enum CardFetchOrigin: Equatable {
    case cardFile
    case recoveredRaw
}

/// 一个排队中的取回任务。主键是 identity，fileId 只是当前连接里的句柄。
struct CardFetchTask: Identifiable, Equatable {
    let identity: String
    var fileId: String
    var name: String
    var byteCount: Int64
    var progress: Double
    var attempts: Int
    var offsetRetries: Int
    /// 历史最高进度（0...1）：只有比它高 1% 才算「有进展」。
    var highestProgress: Double = 0
    /// 累计新增字节：用于识别「反复重下同一段」。
    var totalNewBytes: Int64 = 0
    /// 本次尝试开始时间：单次超过 60 分钟转手动。
    var attemptStartedAt: Date?
    var needsManualRetry: Bool
    var lastError: String?
    var isManual: Bool
    /// 最后一次失败的具体分类，供 waitForCompletion 把终局原样交回（磁盘、传输等）。
    var lastFailure: CardFetchFailure?
    /// 任务来源；默认卡片文件，保持既有构造点源码兼容。
    var origin: CardFetchOrigin = .cardFile
    /// 已取回 raw 的本地路径（仅 .recoveredRaw 有值）。
    var rawURL: URL?
    /// 帧长未确认：等 Mac 探针，不消耗 attempts、不算失败。
    var waitingForFrameSizeProbe = false
    /// 明确的最早可执行时间（退避用）；nil 表示立即可跑。
    var notBefore: Date?
    /// 恢复任务入队时携带的完整元数据；pendingProbe 唤醒后无需再读 stub 也能继续。
    var recoveredMeta: CardRecoveredRawMeta?

    var id: String { identity }
    var isRecoveredRaw: Bool { origin == .recoveredRaw }
}

/// 取回失败的分类。文案集中在 message，UI 不要另拼。
enum CardFetchFailure: Error, Equatable {
    case disconnected
    case diskSpace(required: Int64, available: Int64)
    case fileMissing
    case offsetTooLarge
    /// 卡片上一条取回会话还没收尾；等 1 秒自动重试，不计 attempts。
    case busy
    case purged
    case transfer(String)
    /// 帧长还没确认，等 Mac 探针（包 2）。可重试、不进 blocked、不挂起整条队列。
    /// rawURL/metadata 用于唤醒后原地转成「本地恢复」，避免再次下载。
    case frameSizeProbePending(rawURL: URL?, metadata: CardRecoveredRawMeta?)
    /// 组合根没有注入入库服务（配置错误），可重试、不标 fetched。
    case ingestUnavailable

    var message: String {
        switch self {
        case .disconnected:
            return RBCardText.c05
        case let .diskSpace(required, _):
            return RBCardText.c06(CardFormat.bytes(required))
        case .fileMissing:
            return RBCardText.c07
        case .offsetTooLarge:
            return RBCardText.c08
        case .busy:
            return RBCardText.c09
        case .purged:
            return RBCardText.c10
        case let .transfer(message):
            return message.isEmpty ? RBCardText.c11 : message
        case .frameSizeProbePending:
            return RBCardText.c12
        case .ingestUnavailable:
            return RBCardText.c13
        }
    }

    var isRetryable: Bool {
        switch self {
        case .purged, .fileMissing:
            return false
        default:
            return true
        }
    }

    /// 是否只影响单个文件、不该把整条队列挂起。
    var isWaitingOnly: Bool {
        switch self {
        case .frameSizeProbePending, .ingestUnavailable, .busy:
            return true
        default:
            return false
        }
    }

    /// 台账里记的原因串，用于重连后把 blocked 还原成具体失败。
    var ledgerReason: String {
        switch self {
        case .disconnected: return "disconnected"
        case .diskSpace: return "diskSpace"
        case .fileMissing: return "fileMissing"
        case .offsetTooLarge: return "offset"
        case .busy: return "busy"
        case .purged: return "purged"
        case .transfer: return "transfer"
        case .frameSizeProbePending: return "frameSizeProbePending"
        case .ingestUnavailable: return "ingestUnavailable"
        }
    }

    static func fromLedgerReason(_ reason: String?) -> CardFetchFailure {
        switch reason {
        case "purged": return .purged
        case "fileMissing": return .fileMissing
        case "offset", "offsetTooLarge": return .offsetTooLarge
        case "diskSpace": return .diskSpace(required: 0, available: 0)
        case "busy": return .busy
        case "disconnected": return .disconnected
        case "frameSizeProbePending": return .frameSizeProbePending(rawURL: nil, metadata: nil)
        case "ingestUnavailable": return .ingestUnavailable
        default: return .transfer("已停止自动取回，可手动重试")
        }
    }
}

/// 一个取回任务的终局。
enum CardFetchCompletion: Equatable {
    case fetched
    case blocked(CardFetchFailure)
    case failed(CardFetchFailure)
    case cancelled
    case deferred(String)
}

// MARK: - 台账

enum CardFetchLedgerState: String, Codable {
    case fetched
    case blocked
}

struct CardFetchLedgerEntry: Codable, Equatable {
    var state: CardFetchLedgerState
    var at: Double
    var reason: String?
}

/// 取回台账：按 identity 记录「已取回」与「已停止自动取回」。
struct CardFetchLedger {
    let defaults: UserDefaults
    let key: String

    init(defaults: UserDefaults = .standard, key: String) {
        self.defaults = defaults
        self.key = key
    }

    func snapshot() -> [String: CardFetchLedgerEntry] {
        guard
            let data = defaults.data(forKey: key),
            let decoded = try? JSONDecoder().decode([String: CardFetchLedgerEntry].self, from: data)
        else { return [:] }
        return decoded
    }

    private func persist(_ entries: [String: CardFetchLedgerEntry]) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: key)
    }

    func entry(_ identity: String) -> CardFetchLedgerEntry? {
        snapshot()[identity]
    }

    func isFetched(_ identity: String) -> Bool {
        entry(identity)?.state == .fetched
    }

    func isBlocked(_ identity: String) -> Bool {
        entry(identity)?.state == .blocked
    }

    func blockReason(_ identity: String) -> String? {
        let entry = entry(identity)
        return entry?.state == .blocked ? entry?.reason : nil
    }

    func blockedIdentities() -> Set<String> {
        Set(snapshot().filter { $0.value.state == .blocked }.keys)
    }

    func markFetched(_ identity: String, at: Double = Date().timeIntervalSince1970) {
        var entries = snapshot()
        entries[identity] = CardFetchLedgerEntry(state: .fetched, at: at, reason: nil)
        persist(entries)
    }

    func markBlocked(_ identity: String, reason: String?, at: Double = Date().timeIntervalSince1970) {
        var entries = snapshot()
        entries[identity] = CardFetchLedgerEntry(state: .blocked, at: at, reason: reason)
        persist(entries)
    }

    func remove(_ identity: String) {
        var entries = snapshot()
        guard entries.removeValue(forKey: identity) != nil else { return }
        persist(entries)
    }

    func clearBlocked() {
        var entries = snapshot()
        entries = entries.filter { $0.value.state != .blocked }
        persist(entries)
    }

    func clear() {
        defaults.removeObject(forKey: key)
    }

    /// 只做体积与年龄清理；blocked 条目保留，避免用户没点重试就被重新自动取回。
    func prune(now: Double = Date().timeIntervalSince1970, maxCount: Int = 500, maxAgeDays: Int = 180) {
        var entries = snapshot()
        let cutoff = now - Double(maxAgeDays) * 86_400
        entries = entries.filter { $0.value.state == .blocked || $0.value.at >= cutoff }
        if entries.count > maxCount {
            let kept = entries.sorted { $0.value.at > $1.value.at }.prefix(maxCount)
            entries = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
        persist(entries)
    }
}

// MARK: - 环境

/// 取回需要的本机环境。用 class 是为了测试里能直接改充电/磁盘状态。
@MainActor
final class CardFetchEnvironment {
    var isCharging: Bool
    var freeDiskBytes: Int64?
    var now: () -> Date
    var sleep: (UInt64) async -> Void
    /// 刷新真机环境（充电/磁盘）。默认真机读取；测试注入空闭包即可保留注入值。
    var refresh: @MainActor (CardFetchEnvironment) -> Void

    init(
        isCharging: Bool = false,
        freeDiskBytes: Int64? = nil,
        now: @escaping () -> Date = Date.init,
        sleep: @escaping (UInt64) async -> Void = { nanoseconds in
            try? await Task.sleep(nanoseconds: nanoseconds)
        },
        refresh: (@MainActor (CardFetchEnvironment) -> Void)? = nil
    ) {
        self.isCharging = isCharging
        self.freeDiskBytes = freeDiskBytes
        self.now = now
        self.sleep = sleep
        self.refresh = refresh ?? { environment in
            environment.isCharging = CardFetchEnvironment.deviceIsCharging
            environment.freeDiskBytes = CardFetchEnvironment.deviceFreeDiskBytes
        }
    }

    static func live() -> CardFetchEnvironment {
        CardFetchEnvironment(
            isCharging: deviceIsCharging,
            freeDiskBytes: deviceFreeDiskBytes
        )
    }

    static var deviceIsCharging: Bool {
        let state = UIDevice.current.batteryState
        return state == .charging || state == .full
    }

    static var deviceFreeDiskBytes: Int64? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard
            let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
            let capacity = values.volumeAvailableCapacityForImportantUsage
        else { return nil }
        return Int64(capacity)
    }

    func refreshFromDevice() {
        refresh(self)
    }
}

// MARK: - 委托

@MainActor
protocol CardFetchEngineDelegate: AnyObject {
    func cardFetchWillStart(identity: String)
    func cardFetchDidUpdate(identity: String, progress: Double)
    func cardFetchDidFinish(identity: String, error: CardFetchFailure?)
    func cardFetchDidDefer(identity: String, reason: String)
    func cardFetchDidCancel(identity: String)
}

typealias CardFetchTransfer = (CardFile, @escaping @MainActor (Double) -> Void) async throws -> Void

/// 已取回 raw 的入库通道：download → 校验 → Ogg → 原子入库，全部由组合根注入。
typealias CardFetchRecoverTransfer = (CardFetchTask, @escaping @MainActor (Double) -> Void) async throws -> Void

/// 恢复任务的元数据。恢复不依赖卡片连接，所以名字/字节数必须在入队时给定。
struct CardRecoveredRawMeta: Equatable {
    var name: String
    var byteCount: Int64
    var serial: String = ""
    var cardName: String = ""
    var rawSHA256: String?
    var recordedAt: Date = Date(timeIntervalSince1970: 0)
    var frameSize: Int?
    var probeState: String?
    var nameSource: CardMetaStub.NameSource = .unknown
    var aliases: [String] = []
}

// MARK: - 引擎

/// 取回引擎：自动发现、串行取回、失败重试、台账、暂停恢复都在这里，且只在这里。
@MainActor
final class CardFetchEngine: ObservableObject {
    static let enabledKey = "card.fetch.enabled"
    static let chargeOnlyKey = "card.fetch.chargeOnly"

    @Published private(set) var phase: CardFetchPhase = .idle
    @Published private(set) var policy: CardFetchPolicy
    @Published private(set) var pending: [CardFetchTask] = []
    @Published private(set) var completedCount = 0
    @Published private(set) var failedCount = 0
    @Published private(set) var bytesPerSecond: Double?
    @Published private(set) var lastError: String?
    @Published private(set) var blockedIdentities: Set<String> = []

    private(set) var isForeground = true
    private(set) var isConnected = false
    private(set) var isUserPaused = false

    let ledger: CardFetchLedger
    var environment: CardFetchEnvironment
    var transfer: CardFetchTransfer
    /// 组合根注入；缺失时恢复任务失败为 .ingestUnavailable，不会误标 fetched。
    var recoverTransfer: CardFetchRecoverTransfer?
    weak var delegate: CardFetchEngineDelegate?

    private let defaults: UserDefaults
    private var serial = ""
    private var knownFiles: [CardFile] = []
    private var worker: Task<Void, Never>?
    private var transferTask: Task<Void, Error>?
    private var generation = 0
    private var currentIdentity: String?
    private var waiters: [String: [CheckedContinuation<CardFetchCompletion, Never>]] = [:]
    private var resetTask: Task<Void, Never>?
    private var wakeTask: Task<Void, Never>?
    private var rate: Double?
    private var lastProgressEmit: Date?

    init(
        defaults: UserDefaults = .standard,
        ledgerKey: String = "card.fetch.ledger.v1",
        policy: CardFetchPolicy? = nil,
        environment: CardFetchEnvironment? = nil,
        transfer: CardFetchTransfer? = nil
    ) {
        self.defaults = defaults
        self.ledger = CardFetchLedger(defaults: defaults, key: ledgerKey)
        if let policy {
            self.policy = policy
        } else {
            let enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
            let chargeOnly = defaults.object(forKey: Self.chargeOnlyKey) as? Bool ?? false
            self.policy = CardFetchPolicy(enabled: enabled, chargeOnly: chargeOnly)
        }
        if let environment {
            self.environment = environment
        } else {
            self.environment = CardFetchEnvironment.live()
        }
        self.transfer = transfer ?? { _, _ in
            throw CardFetchFailure.transfer("还没接入卡片传输，请重连后再试")
        }
        self.blockedIdentities = ledger.blockedIdentities()
        ledger.prune()
    }

    deinit {
        worker?.cancel()
        transferTask?.cancel()
        resetTask?.cancel()
        wakeTask?.cancel()
    }

    // MARK: 派生

    /// 主键：serial + 文件名 + 字节数。同名同大小视为同一个文件。
    func identity(for file: CardFile, serial: String) -> String {
        "\(serial)|\(file.name)|\(file.byteCount)"
    }

    func identity(for file: CardFile) -> String {
        identity(for: file, serial: serial)
    }

    func isFetched(_ identity: String) -> Bool {
        ledger.isFetched(identity)
    }

    func isBlocked(_ identity: String) -> Bool {
        ledger.isBlocked(identity) || blockedIdentities.contains(identity)
    }

    func blockReason(_ identity: String) -> String? {
        ledger.blockReason(identity)
    }

    var isActive: Bool {
        currentIdentity != nil || !pending.isEmpty
    }

    var totalProgress: Double {
        let total = pending.reduce(0.0) { $0 + Double($1.byteCount) }
        guard total > 0 else { return 0 }
        let done = pending.reduce(0.0) { $0 + Double($1.byteCount) * $1.progress }
        return min(max(done / total, 0), 1)
    }

    /// 剩余时间估算。没有速率样本时返回 nil，让 UI 显示「预计时间计算中」。
    var estimatedSeconds: TimeInterval? {
        guard let rate, !pending.isEmpty else { return nil }
        let remaining = pending.reduce(0.0) { $0 + Double($1.byteCount) * max(0, 1 - $1.progress) }
        return remaining / max(rate, 5 * 1024) + 0.4 * Double(pending.count)
    }

    var estimatedText: String? {
        guard let seconds = estimatedSeconds else { return nil }
        if seconds < 60 {
            let rounded = max(5, Int((seconds / 5).rounded(.up)) * 5)
            return "约 \(rounded) 秒"
        }
        if seconds < 3600 {
            let minutes = max(1, Int((seconds / 60).rounded(.up)))
            return "约 \(minutes) 分钟"
        }
        let hours = Int(seconds) / 3600
        let minutes = (Int(seconds) % 3600) / 60
        return "约 \(hours) 小时 \(minutes) 分钟"
    }

    var statusText: String {
        switch phase {
        case .idle:
            return pending.isEmpty ? RBCardText.c14 : RBCardText.c40
        case let .waiting(reason):
            return reason
        case let .fetching(_, completed, total):
            let done = min(completed + 1, max(total, 1))
            return RBCardText.c15(String(describing: done), String(describing: max(total, 1)))
        case let .paused(reason):
            return reason
        case let .finished(text):
            return text
        }
    }

    // MARK: 外部事件

    /// 把台账套回文件列表：已取回显示为取回完成；blocked 保持 .onCard，只记在 blockedIdentities。
    func reconcile(files: [CardFile], serial: String) -> [CardFile] {
        self.serial = serial
        var reconciled: [CardFile] = []
        for var file in files {
            let key = identity(for: file, serial: serial)
            if ledger.isFetched(key) {
                file.state = .downloaded
                file.progress = 1
            } else if ledger.isBlocked(key) {
                blockedIdentities.insert(key)
                if file.state.isDownloading {
                    file.state = .onCard
                    file.progress = 0
                }
            }
            reconciled.append(file)
        }
        self.knownFiles = reconciled
        return reconciled
    }

    /// 只给 DEBUG 重置用：清台账与队列，不动已写进 CardStore.files 的状态。
    func reset() {
        generation += 1
        worker?.cancel()
        worker = nil
        transferTask?.cancel()
        transferTask = nil
        currentIdentity = nil
        pending.removeAll()
        completedCount = 0
        failedCount = 0
        bytesPerSecond = nil
        rate = nil
        lastProgressEmit = nil
        lastError = nil
        phase = .idle
        ledger.clear()
        blockedIdentities.removeAll()
    }

    func updateConnection(serial: String, files: [CardFile]) {
        let wasConnected = isConnected
        self.serial = serial
        self.knownFiles = files
        isConnected = true

        var seen: Set<String> = []
        for file in files {
            let key = identity(for: file, serial: serial)
            seen.insert(key)
            guard let index = pending.firstIndex(where: { $0.identity == key }) else { continue }
            pending[index].fileId = file.id
            pending[index].name = file.name
            pending[index].byteCount = file.byteCount
        }

        let missing = pending
            .filter { !$0.isRecoveredRaw && !seen.contains($0.identity) }
            .map(\.identity)
        for key in missing {
            markBlocked(key, failure: .fileMissing)
        }

        if !wasConnected, case let .paused(reason) = phase, reason == CardFetchFailure.disconnected.message {
            phase = .idle
        }
        discover()
        refresh()
    }

    func setForeground(_ foreground: Bool) {
        guard isForeground != foreground else { return }
        isForeground = foreground
        if foreground {
            discover()
            refresh()
        } else {
            // 后台不再取消取回：卡片在持续通知，取消一次就把 7 MB 的文件切成几十 KB 的碎片，
            // 永远传不完（2026-11-29 现场：18–54 秒前进一步就被 CancellationError 打断）。
            // Info.plist 已声明 bluetooth-central，系统允许后台继续收 BLE 通知；
            // 真被挂起时看门狗也停摆，回前台由 recoverStaleDownloadIfNeeded 收尾。
            // 本地 raw 恢复仍然只在前台做，见 isRunnable。
            refresh()
        }
    }

    func environmentChanged() {
        environment.refreshFromDevice()
        discover()
        refresh()
    }

    func connectionLost() {
        isConnected = false
        if let currentIdentity,
           pending.first(where: { $0.identity == currentIdentity })?.isRecoveredRaw == true {
            // 正在做本地恢复：断连不影响它，也不该取消它的传输任务。
            refresh()
            return
        }
        if pending.contains(where: { !$0.isRecoveredRaw }) || currentIdentity != nil {
            suspend(reason: CardFetchFailure.disconnected.message, cancelCurrent: true)
        } else {
            refresh()
        }
    }

    func setPolicy(_ newPolicy: CardFetchPolicy) {
        guard newPolicy != policy else { return }
        let wasEnabled = policy.enabled
        policy = newPolicy
        defaults.set(newPolicy.enabled, forKey: Self.enabledKey)
        defaults.set(newPolicy.chargeOnly, forKey: Self.chargeOnlyKey)

        if wasEnabled, !newPolicy.enabled, let current = pending.first(where: { $0.identity == currentIdentity }), !current.isManual {
            suspend(reason: "自动取回已关闭", cancelCurrent: true)
        }
        refresh()
    }

    /// 发现新文件：一律入队，不看前台/充电；是否真传由 pump 判断。
    func discover() {
        guard isConnected else { return }
        var changed = false
        for file in knownFiles where file.state.isOnCard && file.localState == .none {
            if enqueueInternal(file, manual: false) { changed = true }
        }
        if changed { refresh() }
    }

    @discardableResult
    func enqueue(_ file: CardFile, manual: Bool) -> String? {
        guard isConnected else { return nil }
        let key = identity(for: file)
        let existed = pending.contains { $0.identity == key }
        let changed = enqueueInternal(file, manual: manual)
        if !manual, existed || !changed { return nil }
        refresh()
        return key
    }

    /// 返回是否新增/提升了任务。
    private func enqueueInternal(_ file: CardFile, manual: Bool) -> Bool {
        let key = identity(for: file)
        if let index = pending.firstIndex(where: { $0.identity == key }) {
            guard manual else { return false }
            pending[index].isManual = true
            pending[index].needsManualRetry = false
            pending[index].attempts = 0
            pending[index].offsetRetries = 0
            // 手动重试等于重新开始：预算与历史最高一起清零。
            pending[index].highestProgress = 0
            pending[index].totalNewBytes = 0
            pending[index].attemptStartedAt = nil
            pending[index].lastError = nil
            pending[index].fileId = file.id
            pending[index].name = file.name
            pending[index].byteCount = file.byteCount
            ledger.remove(key)
            blockedIdentities.remove(key)
            lastError = nil
            return true
        }

        if ledger.isBlocked(key), !manual { return false }
        if ledger.isFetched(key), !manual { return false }
        if ledger.isBlocked(key), manual {
            ledger.remove(key)
            blockedIdentities.remove(key)
        }

        pending.append(
            CardFetchTask(
                identity: key,
                fileId: file.id,
                name: file.name,
                byteCount: file.byteCount,
                progress: 0,
                attempts: 0,
                offsetRetries: 0,
                needsManualRetry: false,
                lastError: nil,
                isManual: manual
            )
        )
        return true
    }

    /// 入队一份「已在本机」的 raw（不要求连接、不依赖 CardFile）。
    /// 返回是否新增/更新了任务。
    @discardableResult
    func enqueueRecoveredRaw(identity: String, rawURL: URL, metadata: CardRecoveredRawMeta) -> Bool {
        let key = identity.hasPrefix(Self.recoverPrefix) ? identity : Self.recoverPrefix + identity
        if let index = pending.firstIndex(where: { $0.identity == key }) {
            pending[index].rawURL = rawURL
            pending[index].recoveredMeta = metadata
            pending[index].name = metadata.name
            pending[index].byteCount = metadata.byteCount
            pending[index].needsManualRetry = false
            pending[index].isManual = true
            pending[index].attempts = 0
            pending[index].highestProgress = 0
            pending[index].totalNewBytes = 0
            pending[index].attemptStartedAt = nil
            pending[index].lastError = nil
            pending[index].notBefore = nil
            lastError = nil
            refresh()
            return true
        }
        pending.append(
            CardFetchTask(
                identity: key,
                fileId: key,
                name: metadata.name,
                byteCount: metadata.byteCount,
                progress: 0,
                attempts: 0,
                offsetRetries: 0,
                needsManualRetry: false,
                lastError: nil,
                isManual: true,
                origin: .recoveredRaw,
                rawURL: rawURL,
                recoveredMeta: metadata
            )
        )
        lastError = nil
        refresh()
        return true
    }

    /// 恢复任务的 identity 统一加前缀，避免与卡片文件（serial|name|bytes）撞车。
    static let recoverPrefix = "recovered|"

    static func recoveredIdentity(fileName: String) -> String {
        recoverPrefix + (fileName as NSString).lastPathComponent
    }

    /// 帧长确认后唤醒等待中的恢复任务（包 2 的探针回调接这里）。
    func resumePendingFrameSizeProbes() {
        var changed = false
        for index in pending.indices where pending[index].waitingForFrameSizeProbe {
            pending[index].waitingForFrameSizeProbe = false
            pending[index].notBefore = nil
            changed = true
        }
        guard changed else { return }
        refresh()
    }

    func pauseByUser() {
        guard !isUserPaused else { return }
        isUserPaused = true
        suspend(reason: "已暂停", cancelCurrent: true)
    }

    func resume() {
        guard isUserPaused else {
            refresh()
            return
        }
        isUserPaused = false
        refresh()
    }

    func retryFailed() {
        var changed = false
        for index in pending.indices where pending[index].needsManualRetry {
            pending[index].needsManualRetry = false
            pending[index].attempts = 0
            pending[index].offsetRetries = 0
            pending[index].highestProgress = 0
            pending[index].totalNewBytes = 0
            pending[index].attemptStartedAt = nil
            pending[index].lastError = nil
            pending[index].isManual = true
            changed = true
        }
        guard changed else { return }
        failedCount = 0
        lastError = nil
        refresh()
    }

    func retryBlocked(_ key: String) {
        guard let file = knownFiles.first(where: { identity(for: $0) == key }) else {
            ledger.remove(key)
            blockedIdentities.remove(key)
            return
        }
        ledger.remove(key)
        blockedIdentities.remove(key)
        _ = enqueue(file, manual: true)
    }

    func cancel(_ key: String) {
        let wasCurrent = currentIdentity == key
        removeTask(key)
        resolve(key, .cancelled)
        delegate?.cardFetchDidCancel(identity: key)
        if wasCurrent {
            transferTask?.cancel()
            transferTask = nil
            currentIdentity = nil
            generation += 1
            worker?.cancel()
            worker = nil
            lastProgressEmit = nil
        }
        refresh()
    }

    func cancelAll() {
        for key in pending.map(\.identity) {
            cancel(key)
        }
    }

    /// 忘记一条取回记录（删除卡片文件/本地副本时用）。先结算等待者，避免 await 永久挂起。
    func forgetFetched(_ key: String) {
        resolve(key, .deferred("已取消取回"))
        removeTask(key)
        ledger.remove(key)
        blockedIdentities.remove(key)
        refresh()
    }

    func removeLedger(_ key: String) {
        forgetFetched(key)
    }

    func clearBlocked() {
        ledger.clearBlocked()
        blockedIdentities.removeAll()
    }

    // MARK: 额度

    func waitForCompletion(identity key: String) async -> CardFetchCompletion {
        if ledger.isFetched(key) { return .fetched }
        if ledger.isBlocked(key) { return .blocked(.fromLedgerReason(ledger.blockReason(key))) }

        guard let task = pending.first(where: { $0.identity == key }) else {
            return .deferred("未入队")
        }
        // 本地恢复分支：只要帧长还没确认，就明确告诉调用方在等 Mac，而不是「连接已断开」。
        if task.waitingForFrameSizeProbe {
            return .deferred("等待 Mac 确认帧长")
        }
        if task.needsManualRetry {
            return .failed(task.lastFailure ?? .transfer(task.lastError ?? "取回失败，需要手动重试"))
        }
        if let reason = deferReason(for: task) {
            return .deferred(reason)
        }
        return await withCheckedContinuation { (continuation: CheckedContinuation<CardFetchCompletion, Never>) in
            if let settled = settledCompletion(key) {
                continuation.resume(returning: settled)
                return
            }
            waiters[key, default: []].append(continuation)
        }
    }

    private func settledCompletion(_ key: String) -> CardFetchCompletion? {
        if ledger.isFetched(key) { return .fetched }
        if ledger.isBlocked(key) { return .blocked(.fromLedgerReason(ledger.blockReason(key))) }
        return nil
    }

    private func deferReason(for task: CardFetchTask) -> String? {
        if isUserPaused { return "已暂停" }
        if task.isRecoveredRaw {
            // 本地入库不依赖卡片连接，也不受「自动取回/仅充电」开关约束。
            if !isForeground { return "App 在后台，已暂停" }
            if let diskReason = diskShortageReason(for: task) { return diskReason }
            if task.waitingForFrameSizeProbe { return "等待 Mac 确认帧长" }
            return nil
        }
        if !isConnected { return CardFetchFailure.disconnected.message }
        if !task.isManual, !policy.enabled { return "自动取回已关闭" }
        if !task.isManual, policy.chargeOnly, !environment.isCharging { return "等待充电" }
        if let diskReason = diskShortageReason(for: task) { return diskReason }
        return nil
    }

    /// 可执行任务里第一个磁盘不足的提示；没有则 nil。
    private func diskShortageReason() -> String? {
        for task in pending {
            if let reason = diskShortageReason(for: task) { return reason }
        }
        return nil
    }

    private func diskShortageReason(for task: CardFetchTask) -> String? {
        guard isRunnable(task), let available = environment.freeDiskBytes,
              let required = diskRequirement(forBytes: task.byteCount), available < required
        else { return nil }
        return CardFetchFailure.diskSpace(required: required, available: available).message
    }

    // MARK: 调度

    private func isRunnable(_ task: CardFetchTask) -> Bool {
        guard !isUserPaused else { return false }
        guard !task.needsManualRetry else { return false }
        guard !task.waitingForFrameSizeProbe else { return false }
        if let notBefore = task.notBefore, notBefore > environment.now() { return false }
        if task.isRecoveredRaw {
            // 本地恢复要读 Mac 帧长、搬文件，只在前台做；不看连接与开关。
            guard isForeground else { return false }
            return true
        }
        // 卡片取回不要求前台：后台继续传，见 setForeground。
        guard isConnected else { return false }
        if task.isManual { return true }
        guard policy.enabled else { return false }
        if policy.chargeOnly, !environment.isCharging { return false }
        return true
    }

    private func refresh() {
        if worker == nil {
            if pending.isEmpty {
                applyIdlePhase()
            } else {
                startWorkerIfNeeded()
            }
        } else {
            startWorkerIfNeeded()
        }
    }

    private func startWorkerIfNeeded() {
        if let key = currentIdentity, let task = pending.first(where: { $0.identity == key }) {
            phase = .fetching(fileName: task.name, completed: completedCount, total: completedCount + pending.count)
            return
        }
        guard pending.contains(where: isRunnable) else {
            applyWaitingPhase()
            return
        }
        guard worker == nil else { return }
        worker = Task { @MainActor [weak self] in
            await self?.run()
        }
    }

    private func run() async {
        let gen = generation
        while !Task.isCancelled, gen == generation {
            guard let task = nextRunnableTask() else { break }
            let keepGoing = await perform(task.identity, generation: gen)
            guard keepGoing, gen == generation else { break }
            if pending.isEmpty { break }
        }
        // 只允许当前代清空 worker：suspend/cancel 已提升 generation 时，新 worker 归新代管理。
        guard gen == generation else { return }
        worker = nil
        if pending.isEmpty {
            applyIdlePhase()
        } else {
            applyWaitingPhase()
        }
    }

    private func nextRunnableTask() -> CardFetchTask? {
        pending.first(where: isRunnable)
    }

    private func applyWaitingPhase() {
        guard !pending.isEmpty else {
            applyIdlePhase()
            return
        }
        if isUserPaused {
            phase = .paused("已暂停")
            return
        }
        let recovered = pending.filter(\.isRecoveredRaw)
        if !recovered.isEmpty {
            // 本地恢复优先级独立：先给「等 Mac 帧长 / 本地恢复中」，再说连接。
            if !isForeground {
                phase = .paused("App 在后台，已暂停")
                return
            }
            if recovered.contains(where: { $0.waitingForFrameSizeProbe }) {
                phase = .waiting("等待 Mac 确认帧长")
                return
            }
            if let diskReason = diskShortageReason() {
                phase = .paused(diskReason)
                return
            }
            let cardCount = pending.count - recovered.count
            if cardCount > 0, !isConnected {
                phase = .waiting("本地恢复中，其余 \(cardCount) 个等待连接")
                return
            }
            phase = .waiting("本地恢复中")
            return
        }
        if !isConnected {
            phase = .paused(CardFetchFailure.disconnected.message)
            return
        }
        if let diskReason = diskShortageReason() {
            phase = .paused(diskReason)
            return
        }
        if pending.contains(where: { $0.needsManualRetry }) {
            phase = .paused("\(pending.filter(\.needsManualRetry).count) 个文件取回失败")
            return
        }
        let onlyAuto = pending.allSatisfy { !$0.isManual }
        if onlyAuto, !policy.enabled {
            phase = .paused("自动取回已关闭")
            return
        }
        if onlyAuto, policy.chargeOnly, !environment.isCharging {
            phase = .waiting("等待充电")
            return
        }
        phase = .waiting("等待取回")
    }

    private func applyIdlePhase() {
        resetTask?.cancel()
        resetTask = nil
        if failedCount > 0 {
            phase = .paused("\(failedCount) 个文件取回失败")
            return
        }
        if completedCount > 0 {
            phase = .finished("本轮已取回 \(completedCount) 个")
            resetTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.environment.sleep(2_000_000_000)
                guard !Task.isCancelled else { return }
                guard self.pending.isEmpty, self.completedCount == 0 || self.pending.isEmpty else { return }
                self.phase = .idle
                self.completedCount = 0
                self.failedCount = 0
            }
            return
        }
        phase = .idle
    }

    // MARK: 单个任务

    /// 返回是否继续跑下一个。
    private func perform(_ key: String, generation gen: Int) async -> Bool {
        guard gen == generation else { return false }
        guard let index = pending.firstIndex(where: { $0.identity == key }) else { return true }
        // 本地恢复分支必须排在 knownFiles 守卫之前：恢复任务没有 CardFile。
        if pending[index].isRecoveredRaw {
            return await performRecoveredRaw(key: key, generation: gen)
        }
        guard let file = knownFiles.first(where: { identity(for: $0) == key }) ?? nil else {
            markBlocked(key, failure: .fileMissing)
            return true
        }

        // 磁盘不足只是等待条件：挂起并保留队列，释放空间后由 environmentChanged 继续。
        if let required = diskRequirement(for: file), let available = environment.freeDiskBytes, available < required {
            suspend(reason: CardFetchFailure.diskSpace(required: required, available: available).message, cancelCurrent: false)
            return false
        }

        currentIdentity = key
        pending[index].progress = 0
        // 不动 highestProgress：跨尝试保留「历史最高」，重下同一段不算进展。
        pending[index].attemptStartedAt = environment.now()
        lastProgressEmit = environment.now()
        delegate?.cardFetchWillStart(identity: key)
        phase = .fetching(fileName: pending[index].name, completed: completedCount, total: completedCount + pending.count)

        let transfer = self.transfer
        let emit: @MainActor (Double) -> Void = { [weak self] value in
            self?.applyProgress(key, value: value)
        }
        let work = Task { @MainActor in
            try await transfer(file, emit)
        }
        transferTask = work

        do {
            try await work.value
        } catch is CancellationError {
            finishTransfer()
            return false
        } catch let failure as CardFetchFailure {
            finishTransfer()
            guard gen == generation else { return false }
            return await handleFailure(failure, key: key, generation: gen)
        } catch {
            finishTransfer()
            guard gen == generation else { return false }
            return await handleFailure(.transfer("取回中断，已取回部分保留；可重试"), key: key, generation: gen)
        }

        finishTransfer()
        guard gen == generation, pending.contains(where: { $0.identity == key }) else { return false }
        ledger.markFetched(key, at: environment.now().timeIntervalSince1970)
        removeTask(key)
        completedCount += 1
        lastError = nil
        delegate?.cardFetchDidFinish(identity: key, error: nil)
        resolve(key, .fetched)
        return true
    }

    /// 恢复任务：raw 已在本机，只做校验/封装/入库，不下载、不看卡片连接。
    private func performRecoveredRaw(key: String, generation gen: Int) async -> Bool {
        guard gen == generation else { return false }
        guard let index = pending.firstIndex(where: { $0.identity == key }) else { return true }
        guard let rawURL = pending[index].rawURL else {
            markBlocked(key, failure: .fileMissing)
            return true
        }
        guard let recover = recoverTransfer else {
            return await handleFailure(.ingestUnavailable, key: key, generation: gen)
        }

        if let required = diskRequirement(forBytes: pending[index].byteCount),
           let available = environment.freeDiskBytes, available < required {
            suspend(reason: CardFetchFailure.diskSpace(required: required, available: available).message, cancelCurrent: false)
            return false
        }

        currentIdentity = key
        pending[index].progress = 0
        // 不动 highestProgress：跨尝试保留「历史最高」，重下同一段不算进展。
        pending[index].attemptStartedAt = environment.now()
        lastProgressEmit = environment.now()
        delegate?.cardFetchWillStart(identity: key)
        phase = .fetching(
            fileName: pending[index].name,
            completed: completedCount,
            total: completedCount + pending.count
        )

        let task = pending[index]
        let emit: @MainActor (Double) -> Void = { [weak self] value in
            self?.applyProgress(key, value: value)
        }
        let work = Task { @MainActor in
            try await recover(task, emit)
        }
        transferTask = work

        do {
            try await work.value
        } catch is CancellationError {
            finishTransfer()
            return false
        } catch let failure as CardFetchFailure {
            finishTransfer()
            guard gen == generation else { return false }
            return await handleFailure(failure, key: key, generation: gen)
        } catch {
            finishTransfer()
            guard gen == generation else { return false }
            return await handleFailure(.transfer(error.localizedDescription), key: key, generation: gen)
        }

        finishTransfer()
        guard gen == generation, pending.contains(where: { $0.identity == key }) else { return false }
        // 只有入库成功才会走到这里：此时 raw 已经进了录音索引。
        ledger.markFetched(key, at: environment.now().timeIntervalSince1970)
        removeTask(key)
        completedCount += 1
        lastError = nil
        delegate?.cardFetchDidFinish(identity: key, error: nil)
        resolve(key, .fetched)
        return true
    }

    private func finishTransfer() {
        transferTask = nil
        currentIdentity = nil
    }

    /// 让等待中的任务在指定秒数后重试（不阻塞队列）。
    private func scheduleRefresh(after seconds: TimeInterval) {
        wakeTask?.cancel()
        wakeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.environment.sleep(UInt64(max(seconds, 0.5) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self.refresh()
        }
    }

    private func diskRequirement(for file: CardFile) -> Int64? {
        diskRequirement(forBytes: file.byteCount)
    }

    private func diskRequirement(forBytes byteCount: Int64) -> Int64? {
        let needed = byteCount * 2 + 500 * 1024 * 1024
        return needed > 0 ? needed : nil
    }

    /// 进度门（internal 便于单测）：只有刷新历史最高才算「有进展」，重下同一段不算。
    func applyProgress(_ key: String, value: Double) {
        guard let index = pending.firstIndex(where: { $0.identity == key }) else { return }
        let clamped = min(max(value, 0), 1)

        let highest = pending[index].highestProgress
        // 1% 检查点：进度门每 64KB 才回调一次，单次收益远小于 1%。
        // 若每帧都推进 highest，attempts 就永远不会被「有进展」重置，长下载断三次会被误判成手动。
        if clamped >= highest + 0.01 {
            let gained = clamped - highest
            pending[index].highestProgress = clamped
            pending[index].totalNewBytes += Int64(gained * Double(pending[index].byteCount))
            if pending[index].attempts > 0 {
                pending[index].attempts = 0
                pending[index].needsManualRetry = false
            }
            let byteBudget = pending[index].byteCount > 0 ? pending[index].byteCount * 3 : Int64.max
            let timeBudgetExceeded = pending[index].attemptStartedAt.map {
                environment.now().timeIntervalSince($0) > cardFetchAttemptTimeBudget
            } ?? false
            if pending[index].totalNewBytes > byteBudget || timeBudgetExceeded {
                pending[index].needsManualRetry = true
                pending[index].lastFailure = .transfer("多次重试仍未完成，已停止自动重试")
                pending[index].lastError = "多次重试仍未完成，已停止自动重试"
                lastError = pending[index].lastError
            }
        }

        let previous = pending[index].progress
        guard clamped > previous || clamped >= 1 else { return }
        pending[index].progress = clamped
        delegate?.cardFetchDidUpdate(identity: key, progress: clamped)

        let now = environment.now()
        let elapsed = now.timeIntervalSince(lastProgressEmit ?? now)
        if clamped >= 1 || elapsed >= 0.5 {
            let bytes = Double(pending[index].byteCount) * (clamped - previous)
            let instant = bytes / max(elapsed, 0.001)
            if let rate {
                self.rate = 0.7 * rate + 0.3 * instant
            } else {
                self.rate = instant
            }
            bytesPerSecond = self.rate
            lastProgressEmit = now
        }
    }

    private func handleFailure(_ failure: CardFetchFailure, key: String, generation gen: Int) async -> Bool {
        guard gen == generation else { return false }
        guard let index = pending.firstIndex(where: { $0.identity == key }) else { return true }

        switch failure {
        case .disconnected:
            connectionLost()
            return false
        case .purged, .fileMissing:
            markBlocked(key, failure: failure)
            return true
        case .busy:
            // 卡片上一条会话还在收尾：1 秒后自动重试，不计 attempts、不动连接状态。
            pending[index].lastError = failure.message
            pending[index].lastFailure = .busy
            pending[index].notBefore = environment.now().addingTimeInterval(1)
            lastError = failure.message
            phase = .waiting(failure.message)
            scheduleRefresh(after: 1)
            return true
        case .offsetTooLarge:
            if pending[index].offsetRetries == 0 {
                pending[index].offsetRetries = 1
                pending[index].progress = 0
                // 从 0 重来：历史最高一并归零，否则同段重下会被误判成「没进展」。
                pending[index].highestProgress = 0
                pending[index].lastError = failure.message
                return true
            }
            markBlocked(key, failure: .offsetTooLarge)
            return true
        case let .diskSpace(required, available):
            // 与开跑前的闸口一致：磁盘不足只挂起，不判失败、不计入失败数。
            suspend(reason: CardFetchFailure.diskSpace(required: required, available: available).message, cancelCurrent: false)
            return false
        case let .frameSizeProbePending(rawURL, metadata):
            // 不是失败：等 Mac 确认帧长。不消耗 attempts、不进 blocked、不挂起整条队列。
            // 若已经落盘，就地转成本地恢复任务：唤醒后只做 raw→Ogg→入库，绝不再下载。
            pending[index].waitingForFrameSizeProbe = true
            pending[index].lastError = failure.message
            pending[index].lastFailure = nil
            if let rawURL {
                pending[index].origin = .recoveredRaw
                pending[index].rawURL = rawURL
                pending[index].recoveredMeta = metadata
                if let metadata {
                    pending[index].name = metadata.name
                    pending[index].byteCount = metadata.byteCount
                }
            }
            lastError = failure.message
            phase = .waiting("等待 Mac 确认帧长")
            resolve(key, .deferred("等待 Mac 确认帧长"))
            return true
        case .ingestUnavailable:
            // 组合根没注入入库服务：可重试，但不计失败、不 blocked；稍后自动再试。
            pending[index].lastError = failure.message
            pending[index].lastFailure = failure
            pending[index].notBefore = environment.now().addingTimeInterval(5)
            lastError = failure.message
            scheduleRefresh(after: 5)
            return true
        case .transfer:
            // 已判定「多次重试无进展」：不再自动重试，直接把终局交回，等用户手动重试。
            if pending[index].needsManualRetry {
                let finalFailure = pending[index].lastFailure ?? failure
                pending[index].lastFailure = finalFailure
                failedCount += 1
                delegate?.cardFetchDidFinish(identity: key, error: finalFailure)
                resolve(key, .failed(finalFailure))
                return true
            }
            pending[index].attempts += 1
            pending[index].lastError = failure.message
            lastError = failure.message
            if pending[index].attempts >= 3 {
                pending[index].needsManualRetry = true
                pending[index].lastFailure = failure
                failedCount += 1
                delegate?.cardFetchDidFinish(identity: key, error: failure)
                resolve(key, .failed(failure))
                return true
            }
            let attempt = UInt64(pending[index].attempts)
            let delay = UInt64(2_000_000_000) << (attempt - 1)
            await environment.sleep(delay)
            guard gen == generation else { return false }
            return true
        }
    }

    private func markBlocked(_ key: String, failure: CardFetchFailure) {
        ledger.markBlocked(key, reason: failure.ledgerReason, at: environment.now().timeIntervalSince1970)
        blockedIdentities.insert(key)
        removeTask(key)
        failedCount += 1
        lastError = failure.message
        delegate?.cardFetchDidFinish(identity: key, error: failure)
        resolve(key, .blocked(failure))
    }

    private func removeTask(_ key: String) {
        pending.removeAll { $0.identity == key }
    }

    private func resolve(_ key: String, _ completion: CardFetchCompletion) {
        guard let list = waiters.removeValue(forKey: key) else { return }
        for continuation in list {
            continuation.resume(returning: completion)
        }
    }

    /// 统一挂起：当前任务回队首，等待者收到 deferred，阶段置 paused。
    private func suspend(reason: String, cancelCurrent: Bool) {
        generation += 1
        resetTask?.cancel()
        resetTask = nil
        wakeTask?.cancel()
        wakeTask = nil
        transferTask?.cancel()
        transferTask = nil
        worker?.cancel()
        worker = nil
        lastProgressEmit = nil

        if let key = currentIdentity {
            if let index = pending.firstIndex(where: { $0.identity == key }) {
                let task = pending.remove(at: index)
                pending.insert(task, at: 0)
            }
            delegate?.cardFetchDidDefer(identity: key, reason: reason)
        }
        currentIdentity = nil
        phase = .paused(reason)

        let pendingWaiters = waiters
        waiters.removeAll()
        for (_, list) in pendingWaiters {
            for continuation in list {
                continuation.resume(returning: .deferred(reason))
            }
        }
        _ = cancelCurrent
    }
}
