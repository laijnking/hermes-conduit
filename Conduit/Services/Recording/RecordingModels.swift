//
//  RecordingModels.swift
//  Conduit
//
//  Phase 0 录音核心的数据模型与错误态。
//

import Foundation

// MARK: - 上传状态

/// 一条录音的本地上传状态。
enum UploadStatus: String, Codable {
    case pending
    case uploading
    case uploaded
    case failed
    /// 401/403/无会话：保留队列并暂停自动重试，登录或轮换 token 后续传。
    case needsLogin = "needs_login"

    var displayName: String {
        RBRecordingLocalization.uploadStatusName(self)
    }
}

/// 写入 Documents/index.json 的本机录音元数据。
struct Recording: Codable, Identifiable, Hashable {
    let localId: UUID
    var fileName: String
    var recordedAt: Date
    var durationMs: Int
    var conversationId: String?
    var status: UploadStatus
    var serverId: String?
    var lastError: String?
    /// 本机文件自身不完整（缺 moov）：永不自动上传。
    var localFailure: String?
    /// 因来电/系统中断/音频服务重启而停止的标记（不自动续录）。
    var interrupted: Bool?
    var source: String?
    var deviceName: String?
    var appVersion: String?

    var id: UUID { localId }

    var durationText: String {
        let totalSeconds = max(0, durationMs) / 1000
        return String(format: "%02d:%02d", totalSeconds / 60, totalSeconds % 60)
    }
}

// MARK: - 上传失败分类

/// 一次失败的性质，决定队列是保留、暂停还是移出。
enum UploadFailureKind: String, Codable, Equatable {
    /// 网络错误、5xx、代理 502/503/504、响应解码异常：保留 pending，按上限退避重试，绝不移出。
    case transient
    /// 401/403/无会话：保留 pending，标「需重新登录」，暂停自动重试。
    case needsLogin = "needs_login"
    /// 400/413/415 等请求本身错误：标失败，移出上传队列，但保留本地音频。
    case permanent
}

// MARK: - 连接 / 队列健康态

/// 录音模块对 Hermes 连接与上传队列的健康判断（不做 receiver 直连 fallback）。
enum RBRecordingHealth: Equatable {
    case unknown
    /// Hermes 连接可用。
    case ready
    /// 未登录 / 未配置 Hermes 连接。
    case notSignedIn
    /// 有凭据但被 401/403/无会话拒绝：需重新登录，本地队列保留。
    case needsRelogin
    /// Hermes 连接可达但代理不可用（502/503/504）。
    case proxyUnavailable
    /// 网络不可达。
    case offline
}

// MARK: - 错误

enum RBRecordingError: LocalizedError, Equatable {
    case microphonePermissionDenied
    case alreadyRecording
    case microphoneUnavailable
    case storeUnavailable
    case captureFailed(String)

    var errorDescription: String? {
        RBRecordingLocalization.messages(for: self)
    }
}

/// 错误与提示文案集中在此，避免在 `errorDescription` 内散落会绕过本地化目录检查的字面量。
enum RBRecordingLocalization {
    static func uploadStatusName(_ status: UploadStatus) -> String {
        switch status {
        case .pending: return "待上传"
        case .uploading: return "上传中"
        case .uploaded: return "已上传"
        case .failed: return "失败"
        case .needsLogin: return "需重新登录"
        }
    }

    static func inputDeviceLabel(_ device: RecordingInputDevice) -> String {
        switch device {
        case .builtIn:
            return "手机麦克风"
        case let .bluetooth(isApple):
            return isApple ? "耳机（Apple）" : "耳机（蓝牙）"
        case .wired:
            return "耳机（有线）"
        case .usb:
            return "外接麦克风"
        case .card:
            return "A5 录音卡"
        case .unknown:
            return "麦克风"
        }
    }

    static func messages(for error: RBRecordingError) -> String {
        switch error {
        case .microphonePermissionDenied:
            return "需要麦克风权限才能录音，请在系统设置中允许。"
        case .alreadyRecording:
            return "正在录音中。"
        case .microphoneUnavailable:
            return "麦克风当前不可用，请稍后再试。"
        case .storeUnavailable:
            return "本地录音存储不可用。"
        case let .captureFailed(message):
            return message
        }
    }

    static let recordingBusyByOther = "正在使用语音或播放，暂时不能开始录音；请先结束后再试。"
    static let recordingInProgress = "正在录音，暂时不能播放或使用语音；请先停止录音。"
    static let recordingInCall = "通话期间不能开始录音。"
    static let needsRelogin = "会话已失效，请重新登录 Hermes；本地待传音频已保留。"
    static let notSignedIn = "尚未登录 Hermes；录音会先保存在本机，登录后自动续传。"
    static let proxyUnavailable = "Hermes 代理暂不可用；本地待传音频已保留，恢复后自动续传。"
    static let offline = "当前网络不可用；本地待传音频已保留，恢复后自动续传。"
    static let incomingCallInterrupted = "录音已被来电中断并保存，不会自动续录。"
    static let connectionSaveFailed = "连接信息保存失败：请检查地址与 token。"
    static let systemInterrupted = "录音被系统中断，已自动停止并保存。"
    static let mediaServicesReset = "音频服务已重启，录音已中断并保存前段。"
    static let routeLost = "麦克风已断开，已停止录音。"
    static let watchdogStalled = "录音已停止增长，已自动停止并保存前段。"
    static let emptyRecordingDiscarded = "录音文件为空，已丢弃。"
}
