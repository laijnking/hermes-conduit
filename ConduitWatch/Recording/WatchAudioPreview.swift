import AVFoundation
import Combine

/// 「听最后一条」：在表上直接播本地 m4a（方案 46 §1 屏 6）。
///
/// 只在**没在录音**时可用：录音中抢 audio session 会把正在录的段搞坏。
/// 播放器自己收尾，不依赖 delegate，避免 watchOS 挂起后回调不来。
@MainActor
final class WatchAudioPreview: ObservableObject {
    @Published private(set) var playingLocalId: String?

    private var player: AVAudioPlayer?
    private var stopTask: Task<Void, Never>?

    func isPlaying(_ localId: String) -> Bool { playingLocalId == localId }

    func toggle(url: URL, localId: String) {
        if playingLocalId == localId {
            stop()
            return
        }
        stop()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try session.setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            guard player.prepareToPlay() else {
                stop()
                return
            }
            player.play()
            self.player = player
            playingLocalId = localId
            let seconds = max(1, player.duration)
            stopTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.stop()
            }
        } catch {
            stop()
        }
    }

    func stop() {
        stopTask?.cancel()
        stopTask = nil
        player?.stop()
        player = nil
        playingLocalId = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }
}
