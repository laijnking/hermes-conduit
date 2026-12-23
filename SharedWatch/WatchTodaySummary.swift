import Foundation

/// Watch 首屏、传输页、表盘共用的「今天」口径（方案 46 §3）。
///
/// 单独一个纯函数文件的原因：**同一套数字要出现在三个地方**（待命屏的「今天 42 分钟」、
/// 传输页的「3/5 段」、表盘圆环的「2:03」）。三处各写一遍算法必然打架，
/// 所以只在这里算，View 与表盘都调它。
///
/// 口径（与方案 46 一致，改这里等于改全部界面）：
/// - 今日累计**含正在录的这一段**（起录瞬间数字就要动）；
/// - 「已传」= `state == .storedOnPhone`，其余四种状态都算「待传」；
/// - 段数按段算，一个会话多段就是多段（不合并）。
enum WatchTodaySummary {

    /// 一天的汇总。所有字段都由 manifest 现算，不缓存、不落盘。
    struct Today: Equatable {
        /// 今日累计毫秒（已结束的段 + 正在录的这一段已录时长）。
        var totalMs: Int = 0
        /// 今日段数（含正在录的这一段）。
        var segmentCount: Int = 0
        /// 今天第一段的起录时间；今天还没录过为 nil。
        var firstStartedAt: Date?
        /// 已存到 iPhone 的段数。
        var sentCount: Int = 0
        /// 还在表上的段数（待传 / 排队 / 失败 / 被打断）。
        var pendingCount: Int = 0
        /// 最近一条被打断的录音（「被打断」屏要用它显示时长与「听最后一条」）。
        var lastInterrupted: WatchRecording?
        /// 正在录的这一段已录毫秒；没在录为 0。
        var activeElapsedMs: Int = 0

        var isEmpty: Bool { segmentCount == 0 }

        /// 「42 分钟」/「1 小时 05 分」——待命屏与已存屏的主数字。
        var minuteText: String {
            let minutes = totalMs / 60_000
            if minutes < 60 { return "\(minutes) 分钟" }
            let hours = minutes / 60
            let rest = minutes % 60
            return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分"
        }

        /// 「2:03」——表盘与紧凑位置用的小时:分钟。
        var clockText: String {
            let minutes = totalMs / 60_000
            return String(format: "%d:%02d", minutes / 60, minutes % 60)
        }
    }

    /// 今日汇总。
    /// - Parameters:
    ///   - now: 注入时间，单测可固定；`activeElapsedMs` 由它推出来。
    static func today(
        _ manifest: WatchManifest,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Today {
        var summary = Today()

        for recording in manifest.recordings where calendar.isDate(recording.recordedAt, inSameDayAs: now) {
            summary.totalMs += max(0, recording.durationMs)
            summary.segmentCount += 1
            if recording.state == .storedOnPhone {
                summary.sentCount += 1
            } else {
                summary.pendingCount += 1
            }
            if recording.state == .interrupted {
                if let previous = summary.lastInterrupted {
                    if recording.recordedAt > previous.recordedAt { summary.lastInterrupted = recording }
                } else {
                    summary.lastInterrupted = recording
                }
            }
        }

        if let active = manifest.activeRecording {
            // 正在录的这一段也算今天的一段：段数与累计分钟在起录瞬间就该变。
            let elapsedMs = max(0, Int(now.timeIntervalSince(active.recordedAt) * 1000))
            summary.activeElapsedMs = elapsedMs
            summary.totalMs += elapsedMs
            summary.segmentCount += 1
            // 正在录的段不进「待传」：它是「本次」，界面单独一行显示。
            summary.firstStartedAt = active.recordedAt
        }

        for recording in manifest.recordings where calendar.isDate(recording.recordedAt, inSameDayAs: now) {
            if let first = summary.firstStartedAt {
                if recording.recordedAt < first { summary.firstStartedAt = recording.recordedAt }
            } else {
                summary.firstStartedAt = recording.recordedAt
            }
        }

        return summary
    }

    /// 一次会话（同名 `conversationId`）的传输进度：传输页「正在送回 iPhone 3 / 5 段」。
    /// 只数**已经结束**的段：正在录的那段还没收尾，谈不上传。
    static func session(
        _ manifest: WatchManifest,
        conversationId: String
    ) -> (sent: Int, total: Int) {
        let mine = manifest.recordings.filter { $0.conversationId == conversationId }
        let sent = mine.filter { $0.state == .storedOnPhone }.count
        return (sent, mine.count)
    }

    /// 一共还有几段没送到 iPhone（设置页「待传 N 段」、待命屏「N 段在表上等 iPhone」）。
    static func pending(_ manifest: WatchManifest) -> Int {
        manifest.recordings.filter { $0.state != .storedOnPhone }.count
    }
}

/// 时长/时钟的统一格式，避免各 View 自己 `String(format:)`。
enum WatchDurationText {
    /// 「4:12」——录音中计时；满 1 小时转「3:45:12」，不再把分钟累加成「225:12」。
    ///
    /// 压测（2026-12-14 20:26，`work/watch-ui-2026-12-14/stress-shots-before/recording.png`）
    /// 用 13512s 探出来：不封顶的分钟位在长会话里既难看又容易被读成「225 分钟」。
    static func clock(_ ms: Int) -> String {
        let seconds = max(0, ms / 1000)
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// 「12:04」——被打断那一段的时长（分钟可能到三位，别截断）。
    static func duration(_ ms: Int) -> String {
        let seconds = max(0, ms / 1000)
        let minutes = seconds / 60
        if minutes >= 60 {
            return String(format: "%d:%02d:%02d", minutes / 60, minutes % 60, seconds % 60)
        }
        return String(format: "%d:%02d", minutes, seconds % 60)
    }

    /// 「4 分 12 秒」——VoiceOver 专用。
    ///
    /// 为什么不能直接用 `clock`/`duration`：冒号会被读成比例（「四比十二」），
    /// 时长语义在听感上完全丢失（见 `docs/方案/46` §9）。
    static func spoken(_ ms: Int) -> String {
        let seconds = max(0, ms / 1000)
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let rest = seconds % 60
        if hours > 0 {
            return minutes > 0 ? "\(hours) 小时 \(minutes) 分" : "\(hours) 小时"
        }
        if minutes > 0 {
            return rest > 0 ? "\(minutes) 分 \(rest) 秒" : "\(minutes) 分"
        }
        return "\(rest) 秒"
    }

    /// 文件的「12.4 MB」。
    static func bytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useKB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(0, bytes))
    }
}
