import Foundation

// MARK: - 来源

/// 录音页的输入源。只影响采集面板，不是新的 Tab。
enum RecordSource: String, CaseIterable, Identifiable {
    case phone
    case card

    var id: String { rawValue }

    var title: String {
        switch self {
        case .phone: return RBCardText.c25
        case .card: return RBCardText.c26
        }
    }

    var icon: String {
        switch self {
        case .phone: return "iphone"
        case .card: return "sdcard"
        }
    }
}

// MARK: - 连接与采集状态

enum CardLinkState: Equatable {
    case disconnected
    case scanning
    case connecting
    case connected
    case failed(String)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var isBusy: Bool {
        switch self {
        case .scanning, .connecting: return true
        default: return false
        }
    }

    var failureMessage: String? {
        if case .failed(let message) = self { return message }
        return nil
    }

    var shortTitle: String {
        switch self {
        case .disconnected: return "未连接"
        case .scanning: return "扫描中"
        case .connecting: return "连接中"
        case .connected: return "已连接"
        case .failed: return "连接失败"
        }
    }
}

enum CardCaptureState: Equatable {
    case idle
    case recording
    case paused

    var isActive: Bool { self != .idle }
}

// MARK: - 设备与文件

struct CardDescriptor: Identifiable, Equatable {
    let id: String
    let name: String
    let serial: String
    let rssi: Int

    var serialSuffix: String {
        String(serial.suffix(4))
    }

    /// 卡片广播里的 MAC（12 位十六进制，允许中间带分隔符）。
    var isMACAddress: Bool {
        let hex = id.replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
        guard hex.count == 12 else { return false }
        return hex.allSatisfy { $0.isHexDigit }
    }

    /// iOS 给外设的稳定 UUID（CBPeripheral.identifier）。
    var isPeripheralUUID: Bool { UUID(uuidString: id) != nil }
}

struct CardDeviceStatus: Equatable {
    var name: String
    var serial: String
    var firmware: String
    var battery: Int
    var freeBytes: Int64

    var serialSuffix: String { String(serial.suffix(4)) }
}

enum CardFileState: Equatable {
    case onCard
    case downloading
    case downloaded
    case failed(String)

    /// v0 只承诺这三种用户可理解的状态；不出现「已转写」。
    var title: String {
        switch self {
        case .onCard: return RBCardText.c27
        case .downloading: return RBCardText.c28
        case .downloaded: return RBCardText.c29
        case .failed: return RBCardText.c30
        }
    }

    var isOnCard: Bool {
        if case .onCard = self { return true }
        return false
    }

    var isDownloading: Bool {
        if case .downloading = self { return true }
        return false
    }

    var isDownloaded: Bool {
        if case .downloaded = self { return true }
        return false
    }

    var failureMessage: String? {
        if case .failed(let message) = self { return message }
        return nil
    }
}

struct CardFile: Identifiable, Equatable {
    let id: String
    let name: String
    let recordedAt: Date
    let durationMs: Int
    let byteCount: Int64
    var state: CardFileState
    var progress: Double

    var durationText: String { CardFormat.durationMs(durationMs) }
    var byteText: String { CardFormat.bytes(byteCount) }

    /// 本机是否已经拿到这份录音（看 Documents/card/raw 里的 .cardmeta.json 与索引，而不是卡片状态）。
    var localState: CardFileLocalState = .none

    /// 只有「卡片上还有、本机还没有」才允许勾选取回。
    var isSelectable: Bool { state.isOnCard && localState == .none }

    var isLocallyPresent: Bool { localState != .none }

    /// 列表标题：本机状态优先于卡片状态，避免「已入库」还显示「未取回」。
    var displayTitle: String {
        switch localState {
        case .none: return state.title
        case .rawReady: return "已在本机，待入库"
        case .ingested: return "已入库"
        }
    }
}

/// 卡片文件在本机的落地阶段。
enum CardFileLocalState: String, Equatable, Codable {
    /// 本机没有这份录音。
    case none
    /// 原始 Opus 已取回并校验，但还没进录音索引（待入库，可重试）。
    case rawReady
    /// 已封装进录音索引，等上传。
    case ingested
}

// MARK: - 设备协议

/// 卡片链路的统一错误。GATT 自建协议与官方 SDK 都收敛到这几个 case，
/// 上层（CardFetchEngine / CardStore）据此判断可重试与文案。
enum CardDeviceError: LocalizedError, Equatable {
    case timeout(String)
    case notConnected
    /// 卡片说续传位置超出文件大小（CMD 2-3 code=2）。
    case offsetTooLarge
    /// 已有取回会话没结束（切后台/断连后的收尾）。
    case busy
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .timeout(let message): return message
        case .notConnected: return RBCardText.c31
        case .offsetTooLarge: return RBCardText.c32
        case .busy: return RBCardText.c33
        case .failed(let message): return message
        }
    }
}

/// 真机实现有两种：自建 GATT（默认）与官方 PNode SDK（RB_CARD_PNODE=1）。
/// 所有方法都在主线程调用，避免 SwiftUI 更新跨线程。
@MainActor
protocol CardDevice: AnyObject {
    var descriptor: CardDescriptor { get }
    /// 建立连接并订阅特征；Mock 为空实现。重复调用必须幂等。
    func connect() async throws
    func status() async throws -> CardDeviceStatus
    func listFiles() async throws -> [CardFile]
    func startRecord() async throws
    func pauseRecord() async throws
    func resumeRecord() async throws
    func stopRecord() async throws -> CardFile
    /// 只负责传输并回进度；卡片文件的状态由 CardStore 独占写入。
    /// 返回本次实际落盘字节数（续传时是整份文件的大小），供上层做字节校验。
    func download(fileId: String, progress: @escaping @MainActor (Double) -> Void) async throws -> Int64
    func delete(fileId: String) async throws
    func disconnect()
    /// App 回到前台时调用：若旧下载会话因系统挂起停在半路，按活动超时收尾，
    /// 让上层从本地 partial 续传。没有会话或会话仍新鲜时为空操作。
    func recoverStaleDownloadIfNeeded()
    /// 新连接建立后、查询状态前调用：卡片可能还停在上一次被系统中断的传输里，
    /// 先发一次 abort 让它退出，否则 status/list 会一直无响应。
    func resetTransferBeforeQuery()
}

extension CardDevice {
    func recoverStaleDownloadIfNeeded() {}
    func resetTransferBeforeQuery() {}
}

// MARK: - 模拟设备

/// 只活在内存里的模拟卡片：不读写 Documents、不写录音索引、不上传。
/// 它存在的目的只是让界面在模拟器上可点、可走完整状态机。
@MainActor
final class MockCardDevice: CardDevice {
    nonisolated static let defaultDescriptor = CardDescriptor(
        id: "mock-a5-1234",
        name: "A5 录音卡",
        serial: "SL5A2026A1234",
        rssi: -48
    )

    let descriptor: CardDescriptor

    private var files: [CardFile]
    private var captureStartedAt: Date?
    private var capturedDuration: TimeInterval = 0
    private let stepDelay: UInt64

    init(
        descriptor: CardDescriptor = MockCardDevice.defaultDescriptor,
        stepDelay: UInt64 = 450_000_000
    ) {
        self.descriptor = descriptor
        self.stepDelay = max(stepDelay, 1_000_000)
        self.files = MockCardDevice.seedFiles()
    }

    /// 模拟设备没有真实链路，connect 只做一次极短的等待让界面走完 .connecting。
    func connect() async throws {
        try? await Task.sleep(nanoseconds: min(stepDelay, 50_000_000))
    }

    func status() async throws -> CardDeviceStatus {
        CardDeviceStatus(
            name: descriptor.name,
            serial: descriptor.serial,
            firmware: "VV1.0.0",
            battery: 82,
            freeBytes: 12_400_000_000
        )
    }

    func listFiles() async throws -> [CardFile] {
        files
    }

    /// 测试与预览专用：模拟「用户按卡片上的键录了一段」——App 侧没有事件可收，
    /// 只能靠重新 listFiles 才能发现（这正是真机缺口）。
    func simulateCardSideRecording(_ file: CardFile) {
        files.insert(file, at: 0)
    }

    func startRecord() async throws {
        captureStartedAt = Date()
        capturedDuration = 0
    }

    func pauseRecord() async throws {
        if let start = captureStartedAt {
            capturedDuration += Date().timeIntervalSince(start)
            captureStartedAt = nil
        }
    }

    func resumeRecord() async throws {
        captureStartedAt = Date()
    }

    func stopRecord() async throws -> CardFile {
        var total = capturedDuration
        if let start = captureStartedAt {
            total += Date().timeIntervalSince(start)
        }
        captureStartedAt = nil
        capturedDuration = 0

        // 至少给 1 秒，避免连点停止时出现 0 秒文件。
        let durationMs = max(1_000, Int((total * 1000).rounded()))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let file = CardFile(
            id: "mock-\(UUID().uuidString)",
            name: "CARD_\(formatter.string(from: Date())).opus",
            recordedAt: Date(),
            durationMs: durationMs,
            byteCount: Int64(durationMs * 2),
            state: .onCard,
            progress: 0
        )
        files.insert(file, at: 0)
        return file
    }

    func download(fileId: String, progress: @escaping @MainActor (Double) -> Void) async throws -> Int64 {
        // 模拟传输：按 stepDelay 推进进度，只回进度，不写 state（状态唯一写者是 CardStore）。
        guard let file = files.first(where: { $0.id == fileId }) else {
            throw CardFetchFailure.fileMissing
        }
        let steps = 10
        let stepNanos = max(stepDelay / UInt64(steps), 1_000_000)
        for step in 1...steps {
            try Task.checkCancellation()
            try? await Task.sleep(nanoseconds: stepNanos)
            try Task.checkCancellation()
            progress(Double(step) / Double(steps))
        }
        return file.byteCount
    }

    func delete(fileId: String) async throws {
        files.removeAll { $0.id == fileId }
    }

    func disconnect() {
        captureStartedAt = nil
        capturedDuration = 0
    }

    static func seedFiles() -> [CardFile] {
        let calendar = Calendar.current
        let now = Date()
        let morning = calendar.date(bySettingHour: 9, minute: 15, second: 0, of: now) ?? now
        let lateMorning = calendar.date(bySettingHour: 10, minute: 42, second: 0, of: now) ?? now
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        let yesterdayEvening = calendar.date(bySettingHour: 18, minute: 30, second: 0, of: yesterday) ?? yesterday

        return [
            CardFile(
                id: "mock-1h",
                name: "CARD_20261123_091500.opus",
                recordedAt: morning,
                durationMs: 3_600_000,
                byteCount: 7_200_000,
                state: .downloaded,
                progress: 1
            ),
            CardFile(
                id: "mock-31s",
                name: "CARD_20261123_104210.opus",
                recordedAt: lateMorning,
                durationMs: 31_000,
                byteCount: 62_000,
                state: .onCard,
                progress: 0
            ),
            CardFile(
                id: "mock-1204",
                name: "CARD_20261122_183000.opus",
                recordedAt: yesterdayEvening,
                durationMs: 724_000,
                byteCount: 1_448_000,
                state: .onCard,
                progress: 0
            )
        ]
    }
}

// MARK: - 格式化

enum CardFormat {
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    static func durationMs(_ milliseconds: Int) -> String {
        duration(Double(milliseconds) / 1000)
    }

    static func bytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: bytes)
    }

    static func relativeSync(_ date: Date?) -> String {
        guard let date else { return "尚未同步" }
        if abs(date.timeIntervalSinceNow) < 60 { return "刚刚" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}