//
//  RBRecordingBackgroundBridge.swift
//  Conduit
//
// P0-4b 在 ConduitAppDelegate 的
// application(_:handleEventsForBackgroundURLSession:completionHandler:)
// 转发到这里；返回 true 表示该 identifier 由录音后台上传处理。
//

import Foundation

enum RBRecordingBackgroundBridge {
    static func handleEventsForBackgroundURLSession(
        identifier: String,
        completionHandler: @escaping () -> Void
    ) -> Bool {
        guard identifier == BackgroundUploader.sessionIdentifier else { return false }
        BackgroundUploader.shared.setBackgroundCompletionHandler(completionHandler)
        return true
    }
}
