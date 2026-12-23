import CryptoKit
import Foundation

/// Watch ↔ iPhone 的私有协议错误。code 是可回传的稳定 reason，不包含隐私正文。
struct WatchProtocolError: Error, Equatable {
    let code: String
}

enum WatchAudioTime {
    static func string(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone.current
        return formatter.string(from: date)
    }

    static func date(from value: String) -> Date? {
        guard value.hasSuffix("Z") || value.range(of: #"[+-]\d{2}:\d{2}$"#, options: .regularExpression) != nil else {
            return nil
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}

/// transferFile 的唯一 metadata 形状。不要加入服务器地址、令牌或 Hermes 凭据。
struct WatchAudioMetadata: Codable, Equatable {
    static let schemaVersion = 1
    static let maximumFileSize: Int64 = 2_147_483_648
    static let maximumDurationMs = 86_400_000

    let schemaVersion: Int
    let localId: String
    let conversationId: String
    let recordedAt: String
    let durationMs: Int
    let fileName: String
    let fileSize: Int64
    let sha256: String
    let deviceName: String
    let appVersion: String

    init(
        localId: String,
        conversationId: String,
        recordedAt: String,
        durationMs: Int,
        fileName: String,
        fileSize: Int64,
        sha256: String,
        deviceName: String = "Apple Watch",
        appVersion: String
    ) {
        self.schemaVersion = Self.schemaVersion
        self.localId = localId
        self.conversationId = conversationId
        self.recordedAt = recordedAt
        self.durationMs = durationMs
        self.fileName = fileName
        self.fileSize = fileSize
        self.sha256 = sha256
        self.deviceName = deviceName
        self.appVersion = appVersion
    }

    private static let propertyListKeys: Set<String> = [
        "schemaVersion", "localId", "conversationId", "recordedAt", "durationMs",
        "fileName", "fileSize", "sha256", "deviceName", "appVersion"
    ]

    var propertyList: [String: Any] {
        [
            "schemaVersion": schemaVersion,
            "localId": localId,
            "conversationId": conversationId,
            "recordedAt": recordedAt,
            "durationMs": durationMs,
            "fileName": fileName,
            "fileSize": fileSize,
            "sha256": sha256,
            "deviceName": deviceName,
            "appVersion": appVersion
        ]
    }

    init(propertyList: [String: Any]) throws {
        guard Set(propertyList.keys) == Self.propertyListKeys else {
            throw WatchProtocolError(code: "invalid_metadata_fields")
        }
        do {
            let data = try PropertyListSerialization.data(
                fromPropertyList: propertyList,
                format: .binary,
                options: 0
            )
            self = try PropertyListDecoder().decode(Self.self, from: data)
            try validate()
        } catch let error as WatchProtocolError {
            throw error
        } catch {
            throw WatchProtocolError(code: "invalid_metadata_types")
        }
    }

    func validate() throws {
        guard schemaVersion == Self.schemaVersion else {
            throw WatchProtocolError(code: "unsupported_schema")
        }
        guard let localUUID = UUID(uuidString: localId),
              localId == localUUID.uuidString.lowercased() else {
            throw WatchProtocolError(code: "invalid_local_id")
        }
        guard let conversationUUID = UUID(uuidString: conversationId),
              conversationId == conversationUUID.uuidString.lowercased() else {
            throw WatchProtocolError(code: "invalid_conversation_id")
        }
        guard WatchAudioTime.date(from: recordedAt) != nil else {
            throw WatchProtocolError(code: "invalid_recorded_at")
        }
        guard durationMs > 200, durationMs <= Self.maximumDurationMs else {
            throw WatchProtocolError(code: "invalid_duration")
        }
        guard fileName == "\(localId).m4a", !fileName.contains("/"), !fileName.contains("\\") else {
            throw WatchProtocolError(code: "invalid_path")
        }
        guard fileSize > 0, fileSize <= Self.maximumFileSize else {
            throw WatchProtocolError(code: "invalid_file_size")
        }
        guard Self.isDigest(sha256) else {
            throw WatchProtocolError(code: "invalid_digest")
        }
        guard deviceName == "Apple Watch" else {
            throw WatchProtocolError(code: "invalid_device")
        }
        guard !appVersion.isEmpty, appVersion.count <= 64 else {
            throw WatchProtocolError(code: "invalid_app_version")
        }
    }

    static func isDigest(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isNumber || ("a"..."f").contains($0) }
    }
}

enum WatchAudioAckResult: String, Codable {
    case stored
    case retryLater
    case rejected
}

/// iPhone 只有在正式文件与完整 index 都提交后才发送 stored。
struct WatchAudioAck: Codable, Equatable {
    let schemaVersion: Int
    let localId: String
    let sha256: String
    let result: WatchAudioAckResult
    let reason: String?

    init(localId: String, sha256: String, result: WatchAudioAckResult, reason: String? = nil) {
        self.schemaVersion = 1
        self.localId = localId
        self.sha256 = sha256
        self.result = result
        self.reason = reason
    }

    var propertyList: [String: Any] {
        var value: [String: Any] = [
            "schemaVersion": schemaVersion,
            "localId": localId,
            "sha256": sha256,
            "result": result.rawValue
        ]
        if let reason { value["reason"] = reason }
        return value
    }

    init(propertyList: [String: Any]) throws {
        let required: Set<String> = ["schemaVersion", "localId", "sha256", "result"]
        let keys = Set(propertyList.keys)
        guard keys.isSuperset(of: required), keys.isSubset(of: required.union(["reason"])) else {
            throw WatchProtocolError(code: "invalid_ack_fields")
        }
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: propertyList, format: .binary, options: 0)
            self = try PropertyListDecoder().decode(Self.self, from: data)
            guard schemaVersion == 1,
                  let uuid = UUID(uuidString: localId),
                  localId == uuid.uuidString.lowercased(),
                  WatchAudioMetadata.isDigest(sha256) else {
                throw WatchProtocolError(code: "invalid_ack_identity")
            }
            if let reason {
                guard !reason.isEmpty, reason.count <= 128,
                      reason.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else {
                    throw WatchProtocolError(code: "invalid_ack_reason")
                }
            }
            if result == .rejected, reason == nil {
                throw WatchProtocolError(code: "invalid_ack_reason")
            }
        } catch let error as WatchProtocolError {
            throw error
        } catch {
            throw WatchProtocolError(code: "invalid_ack_types")
        }
    }
}

enum WatchAudioDigest {
    /// 流式计算，避免长录音一次性读入 Watch/iPhone 内存。
    static func sha256(fileURL: URL) throws -> String {
        guard let stream = InputStream(url: fileURL) else {
            throw WatchProtocolError(code: "file_open_failed")
        }
        stream.open()
        defer { stream.close() }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count == 0 { break }
            guard count > 0 else { throw WatchProtocolError(code: "file_read_failed") }
            buffer.withUnsafeBytes { bytes in
                if let base = bytes.baseAddress {
                    hasher.update(data: Data(bytes: base, count: count))
                }
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
