import Foundation

/// manifest → 表盘快照的纯函数（方案 43 §6 M1）。
///
/// 单独一个文件的原因：它要读 `WatchManifest`，而表盘扩展**不编**整套同步状态机
/// （`WatchLocalState.swift` / `WatchAudioContract.swift` 只给 Watch App 与单测用），
/// 扩展只编 `WatchComplication.swift` 里的快照类型与 App Group 读写。
enum WatchComplicationSummary {
    /// 段数、最近一段、在不在录、待传几段——表盘上抬眼要看的四件事。
    /// - 正在录的这一段也算「今天的一段」，起录瞬间表盘就能变。
    /// - `lastRecordedAt` 只看**已结束**的录音，避免「最近」显示成正在录的这一段的开始时间。
    static func snapshot(
        from manifest: WatchManifest,
        now: Date,
        calendar: Calendar = .current
    ) -> WatchComplicationSnapshot {
        let recordings = manifest.recordings
        var count = recordings.filter { calendar.isDate($0.recordedAt, inSameDayAs: now) }.count
        if let active = manifest.activeRecording, calendar.isDate(active.recordedAt, inSameDayAs: now) {
            count += 1
        }
        return WatchComplicationSnapshot(
            schemaVersion: WatchComplicationSnapshot.currentSchemaVersion,
            generatedAt: now,
            isRecording: manifest.activeRecording != nil,
            recordedTodayCount: count,
            lastRecordedAt: recordings.map(\.recordedAt).max(),
            pendingSyncCount: recordings.filter { $0.state != .storedOnPhone }.count
        )
    }
}

extension WatchComplicationBridge {
    /// manifest 版本的重载放在这里，而不是 `WatchComplication.swift`：
    /// 表盘扩展不编 manifest 类型，扩展只需要 `publish(snapshot:)` / `load()`。
    @discardableResult
    static func publish(manifest: WatchManifest, now: Date = Date()) -> Bool {
        publish(snapshot: WatchComplicationSummary.snapshot(from: manifest, now: now))
    }
}
