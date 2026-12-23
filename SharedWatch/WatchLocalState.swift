import Foundation

enum WatchRecordingState: String, Codable {
    case recording
    case finalizing
    case pendingSync
    case queued
    case storedOnPhone
    case syncFailed
    case interrupted
}

struct WatchActiveRecording: Codable, Equatable {
    var phase: WatchRecordingState
    let localId: String
    let conversationId: String
    let recordedAt: Date
    let fileName: String

    init(localId: String, conversationId: String, recordedAt: Date, fileName: String, phase: WatchRecordingState = .recording) {
        self.phase = phase
        self.localId = localId
        self.conversationId = conversationId
        self.recordedAt = recordedAt
        self.fileName = fileName
    }
}

struct WatchRecording: Codable, Equatable {
    let localId: String
    let conversationId: String
    let recordedAt: Date
    let fileName: String
    var fileSize: Int64
    var durationMs: Int
    var sha256: String
    var state: WatchRecordingState
    var retryAttempt: Int
    var nextRetryAt: Date?
    var lastError: String?
    var failureIsPermanent: Bool

    func metadata(appVersion: String) throws -> WatchAudioMetadata {
        let metadata = WatchAudioMetadata(
            localId: localId,
            conversationId: conversationId,
            recordedAt: WatchAudioTime.string(from: recordedAt),
            durationMs: durationMs,
            fileName: fileName,
            fileSize: fileSize,
            sha256: sha256,
            appVersion: appVersion
        )
        try metadata.validate()
        return metadata
    }
}

struct WatchManifest: Codable, Equatable {
    let schemaVersion: Int
    var activeRecording: WatchActiveRecording?
    var recordings: [WatchRecording]

    init(schemaVersion: Int = 1, activeRecording: WatchActiveRecording? = nil, recordings: [WatchRecording] = []) {
        self.schemaVersion = schemaVersion
        self.activeRecording = activeRecording
        self.recordings = recordings
    }
}

/// JSON + Data.atomic；JSON 编码失败也在替换正式 manifest 之前抛出。
final class WatchManifestStore {
    let fileURL: URL
    let recordingsDirectory: URL
    private let writer: (Data, URL) throws -> Void
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(
        fileURL: URL,
        recordingsDirectory: URL,
        writer: ((Data, URL) throws -> Void)? = nil
    ) {
        self.fileURL = fileURL
        self.recordingsDirectory = recordingsDirectory
        self.writer = writer ?? { data, url in
            try data.write(to: url, options: .atomic)
        }
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        decoder.dateDecodingStrategy = .iso8601
    }

    static func defaultStore() -> WatchManifestStore {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return WatchManifestStore(
            fileURL: documents.appendingPathComponent("watch-index.json"),
            recordingsDirectory: documents.appendingPathComponent("recordings", isDirectory: true)
        )
    }

    func load() throws -> WatchManifest {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return WatchManifest()
        }
        let data = try Data(contentsOf: fileURL)
        let manifest = try decoder.decode(WatchManifest.self, from: data)
        guard manifest.schemaVersion == 1 else { throw WatchProtocolError(code: "unsupported_manifest_schema") }
        return manifest
    }

    func save(_ manifest: WatchManifest) throws {
        let parent = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: recordingsDirectory, withIntermediateDirectories: true)
        let data = try encoder.encode(manifest)
        try writer(data, fileURL)
    }
}
