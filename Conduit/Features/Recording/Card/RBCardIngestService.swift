import CryptoKit
import Foundation

/// raw Opus 的统一落盘位置：Documents/card/raw/<文件名>。
/// GATT / PNote / 入库服务三处必须共用，禁止各自拼路径。
enum CardRawStorage {
    static func directory(
        documents: URL? = nil,
        fileManager: FileManager = .default
    ) -> URL {
        let base = documents ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("card/raw", isDirectory: true)
    }

    /// 只允许扁平文件名：去掉目录部分，拒掉空名与 ..。
    static func sanitize(_ name: String) -> String {
        let base = (name as NSString).lastPathComponent
        let cleaned = base.replacingOccurrences(of: "/", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            return "card.opus"
        }
        return cleaned
    }

    static func url(for name: String, documents: URL? = nil, fileManager: FileManager = .default) -> URL {
        directory(documents: documents, fileManager: fileManager)
            .appendingPathComponent(sanitize(name), isDirectory: false)
    }
}

/// Documents/card/raw/<stem>.cardmeta.json 的内容（D33）。
/// 它是「raw 归属哪张卡、归属哪个本地录音」的唯一凭据；rawFileName 是反查 raw 的唯一依据。
struct CardMetaStub: Codable, Equatable {
    enum Status: String, Codable {
        case downloading
        case complete
        case ingested
    }

    enum NameSource: String, Codable {
        case card
        case legacyLocal
        case unknown
    }

    var serial: String
    var cardName: String
    var byteCount: Int64
    /// 卡片文件列表里的标称大小；byteCount 是实际落盘大小。
    /// 旧 stub 没有这个字段，读出来是 nil，回退用 byteCount。
    var listedByteCount: Int64?
    var rawSHA256: String?
    var recordedAt: Date
    var status: Status
    var nameSource: NameSource
    var aliases: [String]
    var rawFileName: String
    var localId: String?
    var frameSize: Int?
    var probeState: String?

    init(
        serial: String,
        cardName: String,
        byteCount: Int64,
        listedByteCount: Int64? = nil,
        rawSHA256: String? = nil,
        recordedAt: Date,
        status: Status,
        nameSource: NameSource = .card,
        aliases: [String] = [],
        rawFileName: String,
        localId: String? = nil,
        frameSize: Int? = nil,
        probeState: String? = nil
    ) {
        self.serial = serial
        self.cardName = cardName
        self.byteCount = byteCount
        self.listedByteCount = listedByteCount
        self.rawSHA256 = rawSHA256
        self.recordedAt = recordedAt
        self.status = status
        self.nameSource = nameSource
        self.aliases = aliases
        self.rawFileName = rawFileName
        self.localId = localId
        self.frameSize = frameSize
        self.probeState = probeState
    }

    enum CodingKeys: String, CodingKey {
        case serial, cardName, byteCount, listedByteCount, rawSHA256, recordedAt, status, nameSource
        case aliases, rawFileName, localId, frameSize, probeState
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serial = (try? c.decodeIfPresent(String.self, forKey: .serial)) ?? ""
        cardName = (try? c.decodeIfPresent(String.self, forKey: .cardName)) ?? ""
        byteCount = (try? c.decodeIfPresent(Int64.self, forKey: .byteCount)) ?? 0
        listedByteCount = try? c.decodeIfPresent(Int64.self, forKey: .listedByteCount)
        rawSHA256 = try? c.decodeIfPresent(String.self, forKey: .rawSHA256)
        let recorded = try? c.decodeIfPresent(Date.self, forKey: .recordedAt)
        recordedAt = recorded ?? Date(timeIntervalSince1970: 0)
        let rawStatus = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? ""
        status = Status(rawValue: rawStatus) ?? .downloading
        let rawSource = (try? c.decodeIfPresent(String.self, forKey: .nameSource)) ?? ""
        nameSource = NameSource(rawValue: rawSource) ?? .unknown
        aliases = (try? c.decodeIfPresent([String].self, forKey: .aliases)) ?? []
        rawFileName = (try? c.decodeIfPresent(String.self, forKey: .rawFileName)) ?? ""
        localId = try? c.decodeIfPresent(String.self, forKey: .localId)
        frameSize = try? c.decodeIfPresent(Int.self, forKey: .frameSize)
        probeState = try? c.decodeIfPresent(String.self, forKey: .probeState)
    }
}

enum CardIngestError: LocalizedError, Equatable {
    case rawMissing(String)
    case emptyRaw
    case frameSizeMismatch(bytes: Int, frameSize: Int)
    case invalidFrame(index: Int, reason: String)
    case stubMissing(String)
    case stubUnreadable(String)
    case sidecarUnreadable(String)
    case oggWriteFailed(String)
    case indexWriteFailed(String)

    var errorDescription: String? {
        switch self {
        case .rawMissing(let name): return RBCardText.c16(String(describing: name))
        case .emptyRaw: return RBCardText.c17
        case .frameSizeMismatch(let bytes, let size):
            return RBCardText.c18(String(describing: bytes), String(describing: size))
        case .invalidFrame(let index, let reason):
            return RBCardText.c19(String(describing: index), String(describing: reason))
        case .stubMissing(let name): return RBCardText.c20(String(describing: name))
        case .stubUnreadable(let name): return RBCardText.c21(String(describing: name))
        case .sidecarUnreadable(let name): return RBCardText.c22(String(describing: name))
        case .oggWriteFailed(let message): return RBCardText.c23(String(describing: message))
        case .indexWriteFailed(let message): return RBCardText.c24(String(describing: message))
        }
    }
}

/// 一次「raw 已校验、Ogg 已落地、sidecar 已写」的入库材料。
/// 索引写入与 stub 收尾由 RecordingStore 负责（CardIngestService 无状态）。
struct CardIngestArtifact: Equatable {
    var localId: UUID
    var oggURL: URL
    var sidecarURL: URL
    var rawURL: URL
    var stub: CardMetaStub
    var serial: String
    var cardName: String
    var byteCount: Int64
    var rawSHA256: String
    var frameSize: Int
    var durationMs: Int
    var recordedAt: Date

    var fileName: String { oggURL.lastPathComponent }

    var deviceName: String {
        let suffix = String(serial.suffix(4))
        return "A5 录音卡 · \(suffix)"
    }

    var sourceLabel: String { "A5录音卡" }
}

/// 卡片文件 → Ogg → sidecar 的无状态 helper（D33/D34）。
enum CardIngestService {
    static let frameDurationMs = 20

    // MARK: - 身份

    /// localId = SHA256(serial|cardName|byteCount|rawSHA256|frameSize) 前 16 字节，转 RFC4122 v5 UUID。
    /// frameSize 必须参与身份：同一段 raw 用不同帧长封装是不同录音。
    static func localId(
        serial: String,
        cardName: String,
        byteCount: Int64,
        rawSHA256: String,
        frameSize: Int
    ) -> UUID {
        let seed = "\(serial)|\(cardName)|\(byteCount)|\(rawSHA256)|\(frameSize)"
        var bytes = Array(SHA256.hash(data: Data(seed.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50   // version 5
        bytes[8] = (bytes[8] & 0x3F) | 0x80   // variant 10
        let tuple: uuid_t = (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        )
        return UUID(uuid: tuple)
    }

    static func fileName(for localId: UUID) -> String {
        "\(localId.uuidString).ogg"
    }

    static func sidecarURL(localId: UUID, recordings: URL) -> URL {
        recordings.appendingPathComponent("\(localId.uuidString).card.json", isDirectory: false)
    }

    // MARK: - stub 读写

    static func stubBaseName(forRawFileName rawFileName: String) -> String {
        let sanitized = CardRawStorage.sanitize(rawFileName)
        let stem = (sanitized as NSString).deletingPathExtension
        return (stem.isEmpty ? "card" : stem) + ".cardmeta.json"
    }

    static func stubURL(forRawFileName rawFileName: String, documents: URL? = nil) -> URL {
        CardRawStorage.directory(documents: documents)
            .appendingPathComponent(stubBaseName(forRawFileName: rawFileName), isDirectory: false)
    }

    static func readStub(forRawFileName rawFileName: String, documents: URL? = nil) -> CardMetaStub? {
        readStub(at: stubURL(forRawFileName: rawFileName, documents: documents))
    }

    static func readStub(at url: URL) -> CardMetaStub? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CardMetaStub.self, from: data)
    }

    static func writeStub(_ stub: CardMetaStub, documents: URL? = nil) throws {
        let url = stubURL(forRawFileName: stub.rawFileName, documents: documents)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(stub)
        try data.write(to: url, options: [.atomic])
    }

    /// 扫描 raw 目录里的全部 stub（用于 applyCardFiles / recoverRawOnlyTasks）。
    static func allStubs(documents: URL? = nil) -> [CardMetaStub] {
        let dir = CardRawStorage.directory(documents: documents)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        return names
            .filter { $0.hasSuffix(".cardmeta.json") }
            .compactMap { readStub(at: dir.appendingPathComponent($0)) }
            .filter { !$0.rawFileName.isEmpty }
    }

    /// 原子更新 stub：读 → 改 → 写。stub 不存在时返回 nil（调用方决定是否重建）。
    @discardableResult
    static func updateStub(
        forRawFileName rawFileName: String,
        documents: URL? = nil,
        _ mutate: (inout CardMetaStub) -> Void
    ) throws -> CardMetaStub? {
        guard var stub = readStub(forRawFileName: rawFileName, documents: documents) else { return nil }
        mutate(&stub)
        try writeStub(stub, documents: documents)
        return stub
    }

    static func deleteStub(forRawFileName rawFileName: String, documents: URL? = nil) {
        try? FileManager.default.removeItem(at: stubURL(forRawFileName: rawFileName, documents: documents))
    }

    // MARK: - 校验与封装

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 原始字节必须能被帧长整除，且逐帧 TOC 合法（D40）。
    static func splitFrames(raw: Data, frameSize: Int) throws -> [Data] {
        guard !raw.isEmpty else { throw CardIngestError.emptyRaw }
        guard frameSize > 0, raw.count % frameSize == 0 else {
            throw CardIngestError.frameSizeMismatch(bytes: raw.count, frameSize: frameSize)
        }
        var frames: [Data] = []
        frames.reserveCapacity(raw.count / frameSize)
        var offset = raw.startIndex
        var index = 0
        while offset < raw.endIndex {
            let end = raw.index(offset, offsetBy: frameSize)
            let packet = raw.subdata(in: offset..<end)
            do {
                _ = try OggOpusWriter.packetSampleCount(packet)
            } catch {
                throw CardIngestError.invalidFrame(
                    index: index,
                    reason: (error as? LocalizedError)?.errorDescription ?? "\(error)"
                )
            }
            frames.append(packet)
            offset = end
            index += 1
        }
        return frames
    }

    /// raw → Ogg tmp → 原子 rename → sidecar。返回入库材料，不做索引写入。
    static func makeArtifact(
        rawURL: URL,
        stub: CardMetaStub,
        frameSize: Int,
        recordingsDirectory: URL,
        fileManager: FileManager = .default
    ) throws -> CardIngestArtifact {
        guard fileManager.fileExists(atPath: rawURL.path) else {
            throw CardIngestError.rawMissing(rawURL.lastPathComponent)
        }
        guard let raw = try? Data(contentsOf: rawURL), !raw.isEmpty else {
            throw CardIngestError.emptyRaw
        }
        let rawSHA = sha256Hex(raw)
        let cardName = stub.cardName.isEmpty ? rawURL.lastPathComponent : stub.cardName
        let byteCount = Int64(raw.count)
        let localId = localId(
            serial: stub.serial,
            cardName: cardName,
            byteCount: byteCount,
            rawSHA256: rawSHA,
            frameSize: frameSize
        )

        let frames = try splitFrames(raw: raw, frameSize: frameSize)
        var writer = OggOpusWriter(
            serial: OggOpusWriter.deterministicSerial(rawSHA256: rawSHA, frameSize: frameSize)
        )
        try writer.addPackets(frames)
        let ogg = try writer.close()

        try fileManager.createDirectory(at: recordingsDirectory, withIntermediateDirectories: true)
        let finalURL = recordingsDirectory.appendingPathComponent(fileName(for: localId), isDirectory: false)
        let tmpURL = recordingsDirectory.appendingPathComponent(".\(localId.uuidString).ogg.tmp", isDirectory: false)
        do {
            try ogg.write(to: tmpURL, options: [.atomic])
            if fileManager.fileExists(atPath: finalURL.path) {
                try fileManager.removeItem(at: finalURL)
            }
            try fileManager.moveItem(at: tmpURL, to: finalURL)
        } catch {
            try? fileManager.removeItem(at: tmpURL)
            throw CardIngestError.oggWriteFailed(error.localizedDescription)
        }

        // recordedAt 用卡片文件时间；epoch 或 0 用下载完成时间。
        let recorded = stub.recordedAt.timeIntervalSince1970 > 946_684_800 ? stub.recordedAt : Date()
        var artifact = CardIngestArtifact(
            localId: localId,
            oggURL: finalURL,
            sidecarURL: sidecarURL(localId: localId, recordings: recordingsDirectory),
            rawURL: rawURL,
            stub: stub,
            serial: stub.serial,
            cardName: cardName,
            byteCount: byteCount,
            rawSHA256: rawSHA,
            frameSize: frameSize,
            durationMs: writer.durationMs,
            recordedAt: recorded
        )
        artifact.stub.byteCount = byteCount
        artifact.stub.rawSHA256 = rawSHA
        artifact.stub.frameSize = frameSize
        artifact.stub.localId = localId.uuidString
        try writeSidecar(artifact, fileManager: fileManager)
        return artifact
    }

    struct Sidecar: Codable, Equatable {
        var localId: String
        var fileName: String
        var cardName: String
        var serial: String
        var byteCount: Int64
        var sha256: String
        var frameSize: Int
        var recordedAt: Date
        var durationMs: Int
        var deviceName: String
        var aliases: [String]
        var rawFileName: String
    }

    static func sidecar(for artifact: CardIngestArtifact) -> Sidecar {
        Sidecar(
            localId: artifact.localId.uuidString,
            fileName: artifact.fileName,
            cardName: artifact.cardName,
            serial: artifact.serial,
            byteCount: artifact.byteCount,
            sha256: artifact.rawSHA256,
            frameSize: artifact.frameSize,
            recordedAt: artifact.recordedAt,
            durationMs: artifact.durationMs,
            deviceName: artifact.deviceName,
            aliases: artifact.stub.aliases,
            rawFileName: artifact.stub.rawFileName
        )
    }

    static func writeSidecar(_ artifact: CardIngestArtifact, fileManager: FileManager = .default) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data: Data
        do {
            data = try encoder.encode(sidecar(for: artifact))
        } catch {
            throw CardIngestError.sidecarUnreadable(artifact.fileName)
        }
        do {
            try data.write(to: artifact.sidecarURL, options: [.atomic])
        } catch {
            throw CardIngestError.oggWriteFailed(error.localizedDescription)
        }
    }

    static func readSidecar(at url: URL) -> Sidecar? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Sidecar.self, from: data)
    }

    /// 从 sidecar 反推一份最小 stub（stub 丢失时重建用）。
    static func stub(from sidecar: Sidecar, status: CardMetaStub.Status = .complete) -> CardMetaStub {
        CardMetaStub(
            serial: sidecar.serial,
            cardName: sidecar.cardName,
            byteCount: sidecar.byteCount,
            rawSHA256: sidecar.sha256,
            recordedAt: sidecar.recordedAt,
            status: status,
            nameSource: .card,
            aliases: sidecar.aliases,
            rawFileName: sidecar.rawFileName,
            localId: sidecar.localId,
            frameSize: sidecar.frameSize
        )
    }
}
