//
//  RBAudioSupport.swift
//  Conduit
//
// 录音豆录音核心的纯逻辑模型：输入端口选择、计时、看门狗、路由判定与时长裁定。
// 从 ios/RecorderBean（AudioRecorder / RecordingProgressGuard / InputSelection）
// 移植，保持行为一致，便于纯逻辑单测。
//

import AVFAudio
import Foundation
import os

// MARK: - 输入端口

/// 输入端口快照（与 AVAudioSessionPortDescription 解耦，便于纯函数单测）。
struct InputPort: Equatable {
    let uid: String
    let portType: String
    let name: String

    init(uid: String, portType: String, name: String) {
        self.uid = uid
        self.portType = portType
        self.name = name
    }

    init(_ port: AVAudioSessionPortDescription) {
        self.init(uid: port.uid, portType: port.portType.rawValue, name: port.portName)
    }

    var isHeadset: Bool { InputSelection.isHeadsetType(portType) }

    var isBuiltIn: Bool { InputSelection.isBuiltInType(portType) }
}

/// 输入端口选择规则。
enum InputSelection {
    /// 偏好开时的优先级：蓝牙耳机 > 蓝牙 LE > 有线耳机 > USB > 内置麦。
    static let priority: [AVAudioSession.Port] = [
        .bluetoothHFP,
        .bluetoothLE,
        .headsetMic,
        .usbAudio,
        .builtInMic,
    ]

    static func select(_ ports: [InputPort], preferHeadset: Bool) -> InputPort? {
        guard preferHeadset else {
            return ports.first(where: { $0.isBuiltIn })
        }
        for portType in priority {
            if let matched = ports.first(where: { matches($0.portType, portType) }) {
                return matched
            }
        }
        return nil
    }

    static func hasHeadset(_ ports: [InputPort]) -> Bool {
        ports.contains(where: { $0.isHeadset })
    }

    /// 端口类型字符串的新旧写法归一。
    static func normalized(_ portType: String) -> String {
        switch portType {
        case "BuiltInMic", "MicrophoneBuiltIn":
            return AVAudioSession.Port.builtInMic.rawValue
        case "HeadsetMic", "MicrophoneWired":
            return AVAudioSession.Port.headsetMic.rawValue
        default:
            return portType
        }
    }

    static func sameType(_ lhs: String, _ rhs: String) -> Bool {
        normalized(lhs) == normalized(rhs)
    }

    static func matches(_ portType: String, _ port: AVAudioSession.Port) -> Bool {
        sameType(portType, port.rawValue)
    }

    static func isHeadsetType(_ portType: String) -> Bool {
        let normalized = normalized(portType)
        return normalized == AVAudioSession.Port.bluetoothHFP.rawValue
            || normalized == AVAudioSession.Port.bluetoothLE.rawValue
            || normalized == AVAudioSession.Port.headsetMic.rawValue
    }

    static func isBuiltInType(_ portType: String) -> Bool {
        normalized(portType) == AVAudioSession.Port.builtInMic.rawValue
    }
}

/// 蓝牙输入的电平显示偏置（只影响显示）。
enum InputLevelOffset {
    static let bluetoothInputGainDB: Float = 10

    static func offset(for portType: String?) -> Float {
        guard let portType else { return 0 }
        switch portType {
        case AVAudioSession.Port.bluetoothHFP.rawValue,
             AVAudioSession.Port.bluetoothLE.rawValue:
            return bluetoothInputGainDB
        default:
            return 0
        }
    }

    static func offset(for portType: AVAudioSession.Port?) -> Float {
        offset(for: portType?.rawValue)
    }
}

/// 当前输入设备的人话归类。
enum RecordingInputDevice: Equatable {
    case builtIn
    case bluetooth(isApple: Bool)
    case wired
    case usb
    case card
    case unknown

    init(portType: String?, portName: String?) {
        guard let portType, !portType.isEmpty else {
            self = .unknown
            return
        }
        if InputSelection.matches(portType, .builtInMic) {
            self = .builtIn
        } else if InputSelection.matches(portType, .bluetoothHFP)
                    || InputSelection.matches(portType, .bluetoothLE) {
            let name = (portName ?? "").lowercased()
            self = .bluetooth(isApple: name.contains("airpods"))
        } else if InputSelection.matches(portType, .headsetMic) {
            self = .wired
        } else if InputSelection.matches(portType, .usbAudio) {
            self = .usb
        } else {
            self = .unknown
        }
    }

    init(portType: AVAudioSession.Port?, portName: String?) {
        self.init(portType: portType?.rawValue, portName: portName)
    }

    var label: String {
        RBRecordingLocalization.inputDeviceLabel(self)
    }

    var isHeadset: Bool {
        switch self {
        case .bluetooth, .wired:
            return true
        case .builtIn, .usb, .card, .unknown:
            return false
        }
    }
}

// MARK: - 计时

/// 录音计时的唯一实现。显示值取「墙钟」与「录音器已写入时长」的较小者，
/// 再补 0.75s 缓冲：AAC 大约每 1.5s 才 flush 一次。
struct RecordingClock {
    private(set) var startedAt: Date?
    private(set) var pausedTotal: TimeInterval = 0
    private var pausedAt: Date?
    /// 同一轮录音内显示值只能单调不减；begin(at:) 必须清零。
    private(set) var lastDisplayed: TimeInterval = 0

    private static let log = Logger(subsystem: "com.milim.relay", category: "RBRecording")

    mutating func begin(at date: Date) {
        reset()
        startedAt = date
    }

    mutating func reset() {
        startedAt = nil
        pausedTotal = 0
        pausedAt = nil
        lastDisplayed = 0
    }

    mutating func pause(at date: Date) {
        guard startedAt != nil, pausedAt == nil else { return }
        pausedAt = date
    }

    mutating func resume(at date: Date) {
        guard let pausedAt else { return }
        pausedTotal += max(0, date.timeIntervalSince(pausedAt))
        self.pausedAt = nil
    }

    /// 纯墙钟活跃时长：暂停期间冻结在暂停那一刻。
    func activeWall(now: Date = Date()) -> TimeInterval {
        guard let startedAt else { return 0 }
        let end = pausedAt ?? now
        return max(0, end.timeIntervalSince(startedAt) - pausedTotal)
    }

    mutating func displaySeconds(now: Date = Date(), captured: TimeInterval) -> TimeInterval {
        let wall = activeWall(now: now)
        let candidate: TimeInterval
        if !captured.isFinite || captured < 0 || captured > wall + 5 {
            Self.log.error("录音计时异常 captured=\(captured, privacy: .public) wall=\(wall, privacy: .public)")
            candidate = wall
        } else {
            candidate = min(wall, max(0, captured) + 0.75)
        }
        let value = max(lastDisplayed, candidate)
        lastDisplayed = value
        return value
    }
}

// MARK: - 看门狗

/// 只根据「文件是否还在变大」判断录音是否真的在继续。
struct CaptureWatchdog {
    enum Issue: Equatable {
        case stalled
        case inputRouteLost
    }

    static let stallSeconds: TimeInterval = 3

    private var lastFileSize: Int?
    private var lastChangeAt: TimeInterval?

    mutating func reset() {
        lastFileSize = nil
        lastChangeAt = nil
    }

    mutating func tick(
        now: TimeInterval,
        fileSize: Int,
        isPaused: Bool,
        routeLost: Bool
    ) -> Issue? {
        if routeLost { return .inputRouteLost }
        if isPaused {
            lastFileSize = fileSize
            lastChangeAt = now
            return nil
        }
        if lastFileSize != fileSize {
            lastFileSize = fileSize
            lastChangeAt = now
            return nil
        }
        guard let lastChangeAt else {
            self.lastChangeAt = now
            return nil
        }
        if now - lastChangeAt >= Self.stallSeconds {
            return .stalled
        }
        return nil
    }
}

// MARK: - 时长

enum RecordingDurationResolution: Equatable {
    case file(TimeInterval)
    case captured(TimeInterval)
    case activeWall(TimeInterval)
    case discarded

    var duration: TimeInterval? {
        switch self {
        case let .file(value), let .captured(value), let .activeWall(value):
            return value
        case .discarded:
            return nil
        }
    }
}

/// 停录/中断后的时长裁定。文件可读时长优先，其次 recorder.currentTime，
/// 再次墙钟；文件 ≤1KB 视为空文件丢弃。任何分支都不允许 >1KB 的文件落 0。
func resolveDuration(
    captured: TimeInterval,
    fileDuration: TimeInterval?,
    activeWall: TimeInterval,
    fileSize: Int
) -> RecordingDurationResolution {
    let maxDuration: TimeInterval = 24 * 60 * 60
    if let fileDuration, fileDuration.isFinite, fileDuration > 0.05, fileDuration <= maxDuration {
        return .file(fileDuration)
    }
    if captured.isFinite, captured > 0.05, captured <= maxDuration {
        return .captured(captured)
    }
    if fileSize > 1024 {
        return .activeWall(max(0, activeWall))
    }
    return .discarded
}

// MARK: - 路由判定

/// 一次路由快照：当前输入端口 + 当时可用的输入端口列表。
struct RouteSnapshot: Equatable {
    let current: InputPort?
    let available: [InputPort]
}

enum RouteAction: Equatable {
    case none
    case reapplyPreference
    case fallbackToBuiltIn
    case confirmStop
}

enum RouteReason: Equatable {
    case oldDeviceUnavailable
    case newDeviceAvailable
    case other
}

// MARK: - 录音完成事件

/// 一次录音完成后的产物。
struct FinishedRecording: Equatable {
    let localId: UUID
    let fileURL: URL
    let recordedAt: Date
    let duration: TimeInterval
}

/// 录音停止原因：区分用户主动停录与系统/来电/路由中断（都不自动续录）。
enum RBRecordingStopReason: Equatable {
    case userStop
    case interrupted
    case mediaServicesReset
    case routeLost
    case watchdogStalled

    var isInterruption: Bool { self != .userStop }
}
