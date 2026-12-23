import Foundation
import WatchConnectivity

@MainActor
final class WatchConnectivityService: NSObject, WatchFileTransferring {
    weak var store: WatchRecordingStore?
    private let session: WCSession? = WCSession.isSupported() ? WCSession.default : nil
    /// ConduitWatch 的 WatchLink 已经占用 WCSession.default 的唯一 delegate；
    /// 这里用转发代理把它保留为主 delegate，同时把录音同步回调分发给自己。
    private var sessionProxy: RBWatchSessionDelegateProxy?

    var outstandingLocalIds: Set<String> {
        guard let session else { return [] }
        return Set(session.outstandingFileTransfers.compactMap { transfer in
            guard let plist = transfer.file.metadata else { return nil }
            return try? WatchAudioMetadata(propertyList: plist).localId
        })
    }

    func activate() {
        guard let session else { return }
        if sessionProxy == nil {
            let proxy = RBWatchSessionDelegateProxy()
            if let existing = session.delegate, !(existing is RBWatchSessionDelegateProxy) {
                proxy.primary = existing
            }
            proxy.recording = self
            sessionProxy = proxy
            session.delegate = proxy
        }
        session.activate()
        // 若 WatchLink 已先激活完成，补一次激活回调，避免录音同步一直停在未激活态。
        if session.activationState == .activated {
            Task { @MainActor [weak self] in
                self?.store?.connectivityDidActivate()
            }
        }
    }

    func enqueue(fileURL: URL, metadata: WatchAudioMetadata) throws {
        guard let session else { throw WatchProtocolError(code: "watchconnectivity_unavailable") }
        try metadata.validate()
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw WatchProtocolError(code: "recording_file_missing")
        }
        // activated 后即可排队；isReachable 只用于展示，不作为 transferFile 门槛。
        guard !outstandingLocalIds.contains(metadata.localId) else { return }
        session.transferFile(fileURL, metadata: metadata.propertyList)
    }
}

extension WatchConnectivityService: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        Task { @MainActor in
            if activationState == .activated, error == nil {
                self.store?.connectivityDidActivate()
            } else {
                self.store?.connectivityDidFail()
            }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.store?.reachabilityDidChange() }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let localId = try? WatchAudioMetadata(propertyList: fileTransfer.file.metadata ?? [:]).localId
        Task { @MainActor in
            guard let localId else { return }
            if error != nil {
                self.store?.markTransientFailure(localId: localId, reason: "transfer_failed")
            }
            // 成功仅表示系统投递结束；必须等待 iPhone 的 stored ack。
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        let ack = try? WatchAudioAck(propertyList: userInfo)
        Task { @MainActor in
            guard let ack else { return }
            self.store?.applyAck(ack)
        }
    }
}


/// WCSession.default 只有一个（weak）delegate：既保留 ConduitWatch 语音通话的
/// WatchLink 回调，也转发录音豆同步需要的激活/可达/文件传输/回执回调。
private final class RBWatchSessionDelegateProxy: NSObject, WCSessionDelegate {
    weak var primary: WCSessionDelegate?
    weak var recording: WatchConnectivityService?

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        primary?.session(session, activationDidCompleteWith: activationState, error: error)
        recording?.session(session, activationDidCompleteWith: activationState, error: error)
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        primary?.sessionReachabilityDidChange?(session)
        recording?.sessionReachabilityDidChange(session)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        primary?.session?(session, didReceiveApplicationContext: applicationContext)
    }

    func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        if let primary {
            primary.session?(session, didReceiveMessage: message, replyHandler: replyHandler)
        } else {
            replyHandler([:])
        }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        recording?.session(session, didReceiveUserInfo: userInfo)
    }

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        recording?.session(session, didFinish: fileTransfer, error: error)
    }
}
