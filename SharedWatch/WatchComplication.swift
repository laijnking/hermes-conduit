import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// 表盘复杂功能的数据快照（方案 43 §6 M1）。
///
/// 为什么要有这一层，而不是让 complication 直接读 manifest：
/// 1. `WatchManifestStore.defaultStore()` 落在 **Watch App 自己的沙盒**（`Documents/watch-index.json`），
///    WidgetKit 扩展是**另一个进程 + 另一个沙盒**，读不到；
/// 2. 就算搬进 App Group，让扩展去解 manifest 也是把同步状态机的磁盘格式暴露给 UI 层——
///    这里只导出「人抬眼要看的三件事」，格式变了只改快照，不牵动扩展。
///
/// 数据链：`WatchRecordingStore.commit()` 落盘镜像 manifest → `WatchComplicationBridge.publish()`
/// 写 App Group 里的 JSON + `WidgetCenter.reloadTimelines` → 扩展 `load()` 读它。
/// App Group 不可用（未授权 / 免费签名不支持）时 `publish` / `load` 都是安全 no-op，
/// 扩展退化为静态文案 + 时间线刷新。
struct WatchComplicationSnapshot: Codable, Equatable {
    static let currentSchemaVersion = 1
    static let maximumRingSegments = 8

    var schemaVersion: Int
    /// 快照生成时刻；扩展用它判断「今天」是不是已经翻篇。
    var generatedAt: Date
    var isRecording: Bool
    /// 今天已经录了几段（含正在录的这一段，便于起录瞬间就有反馈）。
    var recordedTodayCount: Int
    /// 最近一段**已结束**录音的开始时间；nil = 还没录过。
    var lastRecordedAt: Date?
    /// 还没确认存到 iPhone 的段数，用来解释「表上还有东西没传」。
    var pendingSyncCount: Int

    /// 跨天的快照不能把昨天的段数当成今天的：日界一过就归零。
    func recordedTodayCount(on date: Date, calendar: Calendar = .current) -> Int {
        calendar.isDate(generatedAt, inSameDayAs: date) ? recordedTodayCount : 0
    }

    /// 圆环占比：0…8 段画满一圈，超过 8 段仍是满圈（表盘上不需要精确到段）。
    var ringProgress: Double {
        min(1, Double(recordedTodayCount) / Double(Self.maximumRingSegments))
    }
}

/// Watch App ↔ 表盘扩展之间的唯一通道：App Group 容器里的一个 JSON 文件。
enum WatchComplicationBridge {
    /// 与 `ios/project.yml` 里两个 target 的 entitlements 保持一致。
    static let appGroupIdentifier = "group.com.liuaj.recordbean"
    static let snapshotFileName = "watch-complication.json"
    /// 扩展里 `StaticConfiguration(kind:)` 用的同一个值，改一处即可。
    static let widgetKind = "RecordBeanWatchComplication"

    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
    }

    static var snapshotURL: URL? {
        containerURL?.appendingPathComponent(snapshotFileName)
    }

    /// 每次 manifest 真落盘后调用。写入失败（含没有 App Group）不算错误：
    /// 起停录音的成败只看 manifest，表盘只是显示层。
    @discardableResult
    static func publish(snapshot: WatchComplicationSnapshot) -> Bool {
        guard let url = snapshotURL else { return false }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(snapshot).write(to: url, options: .atomic)
            reload()
            return true
        } catch {
            return false
        }
    }

    /// 扩展侧读快照；返回 nil 表示「没有可用数据」，由界面走静态文案。
    static func load() -> WatchComplicationSnapshot? {
        guard let url = snapshotURL,
              let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(WatchComplicationSnapshot.self, from: data),
              snapshot.schemaVersion == WatchComplicationSnapshot.currentSchemaVersion else {
            return nil
        }
        return snapshot
    }

    static func reload() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
        #endif
    }
}

/// 点表盘进 App 的深链。不写起录逻辑：App 打开后由方案 43 §6-S2「打开即录」接管。
enum WatchComplicationDeepLink {
    static let scheme = "recordbean"
    static let host = "watch-record"
    /// 与 `RecorderBeanWatch/Info.plist` 的 `CFBundleURLTypes` 一致。
    static let urlString = "recordbean://watch-record"

    static var url: URL? {
        URL(string: urlString)
    }
}
