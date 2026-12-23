import Foundation
import WatchConnectivity

/// App 启动早期激活。文件回调在返回前同步完成 move + journal，再通知串行 importer。
final class WatchInboxReceiver: NSObject {
    static let shared = WatchInboxReceiver()

    private let staging: WatchInboxStaging
    private let lock = NSLock()
    private var pendingAcks: [WatchAudioAck] = []
    private var session: WCSession?
    var onStaged: ((UUID) -> Void)?

    init(staging: WatchInboxStaging = WatchInboxStaging.makeDefault()) {
        self.staging = staging
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        self.session = session
        session.delegate = self
        session.activate()
    }

    func sendAck(_ ack: WatchAudioAck) {
        lock.lock()
        if !pendingAcks.contains(ack) {
            pendingAcks.append(ack)
        }
        lock.unlock()
        flushAcks()
    }

    private func flushAcks() {
        guard let session, session.activationState == .activated else { return }
        lock.lock()
        let acknowledgements = pendingAcks
        pendingAcks.removeAll()
        lock.unlock()
        for ack in acknowledgements {
            session.transferUserInfo(ack.propertyList)
        }
    }

    private func receive(file: WCSessionFile) {
        do {
            let outcome = try staging.stage(fileURL: file.fileURL, propertyList: file.metadata ?? [:])
            if let ack = outcome.immediateAck {
                sendAck(ack)
            } else if outcome.journal.state == .staging {
                onStaged?(outcome.journal.receiptId)
            }
        } catch {
            // move 或 journal 失败均不 ack；Watch 会用同 localId/digest 补投。
        }
    }
}

extension WatchInboxReceiver: WCSessionDelegate {
    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        if activationState == .activated, error == nil {
            flushAcks()
            // 启动早期可能已有 sidecar，通知当前 Store 恢复；无 Store 时由 init 扫描。
            onStaged?(UUID())
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        receive(file: file)
    }
}
