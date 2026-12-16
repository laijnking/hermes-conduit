//
//  RBRecordingChime.swift
//  Conduit
//
// 起录 / 停录提示音。旧 App 用 Resources/chime-{start,stop}.wav；新 App
// 不新增资源文件，复用 Conduit 已有的 SynthesizedTone 在代码里合成短音，
// 通过录音会话当前的 .playAndRecord 输出播放，不额外开会话。
//

import AVFAudio
import Foundation

@MainActor
protocol RBRecordingChimePlaying: AnyObject {
    @discardableResult
    func play(_ kind: RBRecordingChime.Kind) -> Bool
}

@MainActor
final class RBRecordingChime: RBRecordingChimePlaying {
    enum Kind {
        case start
        case stop
    }

    /// 提示音大致时长，调用方据此决定「先播完再起录」的等待时间。
    static let startDuration: TimeInterval = 0.11
    static let stopDuration: TimeInterval = 0.31

    /// 旧 App 资源存在时优先用资源；新 App 没有资源时合成同长度的提示音。
    static let fallbackStartNotes: [(Double, Double)] = [(880, 0.09)]
    static let fallbackStopNotes: [(Double, Double)] = [(880, 0.09), (0, 0.03), (660, 0.16)]

    private var player: AVAudioPlayer?

    @discardableResult
    func play(_ kind: Kind) -> Bool {
        let resourceName = kind == .start ? "chime-start" : "chime-stop"
        let url = Bundle.main.url(forResource: resourceName, withExtension: "wav")
        do {
            let newPlayer: AVAudioPlayer
            if let url {
                newPlayer = try AVAudioPlayer(contentsOf: url)
            } else {
                let notes = kind == .start ? Self.fallbackStartNotes : Self.fallbackStopNotes
                newPlayer = try AVAudioPlayer(data: SynthesizedTone.wav(notes: notes, level: 0.55))
            }
            newPlayer.volume = 0.55
            newPlayer.prepareToPlay()
            newPlayer.play()
            player = newPlayer
            return true
        } catch {
            return false
        }
    }
}

/// 测试与无音频环境使用：不播放任何声音，但保留「是否播过」的记录。
@MainActor
final class RBNoOpRecordingChime: RBRecordingChimePlaying {
    private(set) var played: [RBRecordingChime.Kind] = []

    @discardableResult
    func play(_ kind: RBRecordingChime.Kind) -> Bool {
        played.append(kind)
        return false
    }
}
