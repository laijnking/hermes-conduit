import Foundation

/// 录音卡链路的轻量诊断日志。只写 App 沙盒 Documents/card-probe.log，
/// 便于真机没有 Xcode 时用 devicectl 取回；不参与业务状态。
enum CardDiagLog {
    static let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("card-probe.log")

    private static let lock = NSLock()

    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        try? "".write(to: url, atomically: true, encoding: .utf8)
    }

    static func log(_ line: String) {
        print(line)
        lock.lock()
        defer { lock.unlock() }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let text = "[\(stamp)] \(line)\n"
        guard let data = text.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}
