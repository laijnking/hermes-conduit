import Foundation

/// 电量相关的阈值与文案（方案 46 §2/§3）。
///
/// 只做判断，不碰录音：真正的「自动停止」由界面在电量检查点调用
/// `store.stop()`，这样电量逻辑能在单测里跑，不需要真的把表用到没电。
///
/// 阈值只有三处，别再散落魔法数字：
/// - 10%：掉到这里自动保存并停止（`lowbattery.html` 的原话）；
/// - 20%：进入「电量告急」屏；
/// - 15%：低于它不自动续录——**这一条的真源在 `WatchAutoResumePolicy.minimumBatteryLevel`**
///   （M2 已实现，这里只引用而不重复定义，避免两个 0.15）。
enum WatchBatteryGuard {

    /// 「掉到 10% 会自动保存并停止，不会丢这段」。
    static let autoStopLevel: Double = 0.10

    /// 进入「电量告急」屏的门槛。
    static let warningLevel: Double = 0.20

    /// 每掉 1% 能录多少分钟。**未测算**：没有一次完整放电实测之前不许编数字，
    /// 界面据此显示「未测算」而不是「还能录约 3 小时」。
    /// 公式（实测定标后填这里即可全界面生效）：
    ///   可录分钟 = 当前电量% × `minutesPerPercent`
    static let minutesPerPercent: Double? = nil

    /// `WKInterfaceDevice.batteryLevel` 在未知时返回负数（-1），统一转成 nil。
    static func level(from raw: Float) -> Double? {
        guard raw >= 0, raw <= 1 else { return nil }
        // WKInterfaceDevice 给的是 Float（0.7799999…），显示与判据统一到 1% 精度。
        return (Double(raw) * 100).rounded() / 100
    }

    /// 入口归一：`WKInterfaceDevice` 未知时给 -1，调用方哪天漏转也不能变成「-100%」或误判告急。
    /// （边界单测 2026-12-14 发现只有 `level(from:)` 做归一，其余入口裸用 Double。）
    private static func normalized(_ level: Double?) -> Double? {
        guard let level, level >= 0, level <= 1 else { return nil }
        return level
    }

    /// 录音中且电量掉到 10% 以下 → 该自动保存并停止。
    static func shouldAutoStop(level: Double?, isRecording: Bool) -> Bool {
        guard isRecording, let level = normalized(level) else { return false }
        return level <= autoStopLevel
    }

    /// 是否进入「电量告急」屏（20% 及以下）。
    static func isLow(level: Double?) -> Bool {
        guard let level = normalized(level) else { return false }
        return level <= warningLevel
    }

    /// 「表 20%」；电量读不到时 nil，界面显示「电量未读取」。
    static func percentText(level: Double?) -> String? {
        guard let level = normalized(level) else { return nil }
        return "\(Int((level * 100).rounded()))%"
    }

    /// 待命 / 录音中 / 被打断三屏共用的一行：「表 78% · 还能录约 3 小时」。
    /// 电量读不到时给「电量未读取」；有电量但没基线时写「未测算」，**不编数字**。
    static func composeBatteryLine(level: Double?, separator: String = " · ") -> String {
        guard let percent = percentText(level: level) else { return "电量未读取" }
        if let remaining = remainingText(level: level) {
            return "表 \(percent)\(separator)\(remaining)"
        }
        return "表 \(percent)\(separator)还能录多久：未测算"
    }

    /// 「还能录约 3 小时」；没有基线时返回 nil —— 调用方必须显示「未测算」。
    static func remainingText(level: Double?, minutesPerPercent baseline: Double? = minutesPerPercent) -> String? {
        guard let level = normalized(level), let baseline, baseline > 0 else { return nil }
        let totalMinutes = Int((level * 100) * baseline)
        if totalMinutes < 60 { return "还能录约 \(totalMinutes) 分钟" }
        let hours = Double(totalMinutes) / 60
        if hours < 10 { return String(format: "还能录约 %.1f 小时", hours) }
        return "还能录约 \(Int(hours)) 小时"
    }
}
