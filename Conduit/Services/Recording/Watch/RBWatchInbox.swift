//
//  RBWatchInbox.swift
//  Conduit
//
//  Phase 3：Watch 录音接收入口。AppDelegate 在 didFinishLaunching 早期调用；
//  幂等，重复调用不会重复设置 WCSession delegate / 重复 activate。
//

import Foundation

enum RBWatchInbox {
    private static let lock = NSLock()
    private static var activated = false

    /// 幂等激活 WatchInboxReceiver.shared，确保 Watch 文件在 App 未前台时也能落 staging。
    static func activate() {
        lock.lock()
        if activated {
            lock.unlock()
            return
        }
        activated = true
        lock.unlock()
        WatchInboxReceiver.shared.activate()
    }
}
