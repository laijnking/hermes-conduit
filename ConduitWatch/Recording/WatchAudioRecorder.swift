import AVFoundation
import Foundation

@MainActor
final class WatchAudioRecorder: NSObject, WatchRecorderControlling {
    private var recorder: AVAudioRecorder?
    private var interruptionObserver: NSObjectProtocol?
    var onInterruption: (() -> Void)?
    /// 中断结束：参数是系统是否建议恢复（`AVAudioSessionInterruptionOptionShouldResume`）。
    /// 方案 43 §6-M2 的自动续录只在 true 时才动手。
    var onInterruptionEnded: ((Bool) -> Void)?
    var onEnded: (() -> Void)?

    var isRecording: Bool { recorder?.isRecording == true }

    override init() {
        super.init()
    }

    func requestPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    func start(fileURL: URL) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)
        if interruptionObserver == nil {
            interruptionObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: session,
                queue: .main
            ) { [weak self] notification in
                let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                let optionRaw = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                MainActor.assumeIsolated {
                    switch raw {
                    case AVAudioSession.InterruptionType.began.rawValue:
                        self?.onInterruption?()
                    case AVAudioSession.InterruptionType.ended.rawValue:
                        let options = AVAudioSession.InterruptionOptions(rawValue: optionRaw)
                        self?.onInterruptionEnded?(options.contains(.shouldResume))
                    default:
                        break
                    }
                }
            }
        }
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000
        ]
        do {
            let next = try AVAudioRecorder(url: fileURL, settings: settings)
            next.delegate = self
            guard next.record() else {
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                throw WatchProtocolError(code: "recorder_start_failed")
            }
            recorder = next
        } catch {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
    }

    func stop() throws {
        recorder?.stop()
        recorder = nil
        try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    static func duration(of url: URL) throws -> TimeInterval {
        let file = try AVAudioFile(forReading: url)
        guard file.fileFormat.sampleRate > 0 else { throw WatchProtocolError(code: "invalid_audio") }
        return Double(file.length) / file.fileFormat.sampleRate
    }
}

extension WatchAudioRecorder: AVAudioRecorderDelegate {
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in
            if !flag { self.onEnded?() }
        }
    }
}
