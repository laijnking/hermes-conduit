import CryptoKit
import Foundation

/// Ogg Opus 封装器（从 work/sonicloud_opensdk 的 ogg_opus_writer.dart 移植）。
///
/// 与 Dart 版的唯一实质差异：serial 不再随机，而是由 rawSHA256 + frameSize 确定性派生，
/// 保证同一段 raw 两次封装得到完全相同的字节（D33/D40）。
struct OggOpusWriter {
    enum Failure: LocalizedError, Equatable {
        case emptyPacket
        case invalidPacket(String)
        case tooManySegments
        case closedAlready

        var errorDescription: String? {
            switch self {
            case .emptyPacket: return RBCardText.c36
            case .invalidPacket(let reason): return RBCardText.c37(String(describing: reason))
            case .tooManySegments: return RBCardText.c38
            case .closedAlready: return RBCardText.c39
            }
        }
    }

    static let sampleRate: Int64 = 48_000
    static let serialSalt = "ogg-serial|"

    /// 由 raw 的 SHA256（小写十六进制）与帧长派生 Ogg serial。0 视为非法值改为 1。
    static func deterministicSerial(rawSHA256: String, frameSize: Int) -> UInt32 {
        let digest = SHA256.hash(data: Data((serialSalt + rawSHA256 + "|\(frameSize)").utf8))
        let bytes = Array(digest.prefix(4))
        let value = UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3])
        return value == 0 ? 1 : value
    }

    /// 按 TOC 求一个 Opus 包在 48k 下的采样数（与 Dart 实现一致）。
    static func packetSampleCount(_ packet: Data) throws -> Int {
        guard let first = packet.first else { throw Failure.emptyPacket }
        let config = Int(first >> 3)
        let code = Int(first & 0x03)
        let frames: Int
        if code == 0 {
            frames = 1
        } else if code != 3 {
            frames = 2
        } else {
            guard packet.count >= 2 else { throw Failure.invalidPacket("缺少帧数字节") }
            frames = Int(packet[packet.startIndex + 1] & 0x3F)
        }
        let samplesPerFrame: Int
        if config >= 16 {
            samplesPerFrame = 120 << (config & 0x03)
        } else if config >= 12 {
            samplesPerFrame = 480 << (config & 0x01)
        } else {
            samplesPerFrame = [480, 960, 1920, 2880][config & 0x03]
        }
        guard frames > 0 else { throw Failure.invalidPacket("帧数为 0") }
        let samples = frames * samplesPerFrame
        guard samples <= 5760 else { throw Failure.invalidPacket("单包超过 120ms") }
        return samples
    }

    let serial: UInt32
    let inputSampleRate: UInt32
    private(set) var totalSamples: Int64 = 0

    private var buffer = Data()
    private var pageBody = Data()
    private var pageSegments: [UInt8] = []
    private var pageSamples = 0
    private var pageSequence: UInt32 = 0
    private var closed = false

    init(serial: UInt32, inputSampleRate: UInt32 = 16_000, vendor: String = "Soni SDK Demo") {
        self.serial = serial == 0 ? 1 : serial
        self.inputSampleRate = inputSampleRate

        var head = Data("OpusHead".utf8)
        head.append(1)                                   // version
        head.append(1)                                   // channel count (mono)
        head.append(contentsOf: [0, 0])                  // pre-skip
        head.append(contentsOf: littleEndian(inputSampleRate))
        head.append(contentsOf: [0, 0])                  // output gain
        head.append(0)                                   // channel mapping family
        appendPage(flags: 0x02, granule: 0, segments: [UInt8(head.count)], body: head)

        var tags = Data("OpusTags".utf8)
        let vendorBytes = Data(vendor.utf8)
        tags.append(contentsOf: littleEndian(UInt32(vendorBytes.count)))
        tags.append(vendorBytes)
        tags.append(contentsOf: [0, 0, 0, 0])            // user comment count
        appendPage(flags: 0, granule: 0, segments: [UInt8(tags.count)], body: tags)
    }

    mutating func addPacket(_ packet: Data) throws {
        guard !closed else { throw Failure.closedAlready }
        let samples = try Self.packetSampleCount(packet)
        let segmentCount = packet.count / 255 + 1
        guard segmentCount <= 255 else { throw Failure.tooManySegments }

        if !pageSegments.isEmpty, pageSamples >= 48_000 || pageSegments.count + segmentCount > 255 {
            emitAudioPage(flags: 0)
        }

        var remaining = packet.count
        while remaining >= 255 {
            pageSegments.append(255)
            remaining -= 255
        }
        pageSegments.append(UInt8(remaining))
        pageBody.append(packet)
        pageSamples += samples
        totalSamples += Int64(samples)

        if buffer.count + pageBody.count >= 64 * 1024 {
            flush()
        }
    }

    mutating func addPackets(_ packets: [Data]) throws {
        for packet in packets { try addPacket(packet) }
    }

    /// 结束流：写 EOS 页并返回完整 Ogg 字节。
    mutating func close() throws -> Data {
        guard !closed else { return buffer }
        emitAudioPage(flags: 0x04)
        flush()
        closed = true
        return buffer
    }

    var durationMs: Int { Int(totalSamples * 1000 / Self.sampleRate) }

    // MARK: - 分页

    private mutating func emitAudioPage(flags: UInt8) {
        appendPage(flags: flags, granule: totalSamples, segments: pageSegments, body: pageBody)
        pageSegments = []
        pageBody = Data()
        pageSamples = 0
    }

    /// 页在 appendPage 时已经落到 buffer，这里保留接口与 Dart 版对齐。
    private mutating func flush() {}

    private mutating func appendPage(flags: UInt8, granule: Int64, segments: [UInt8], body: Data) {
        var page = Data("OggS".utf8)
        page.append(0)                                   // stream structure version
        page.append(flags)
        page.append(contentsOf: littleEndian(UInt64(bitPattern: granule)))
        page.append(contentsOf: littleEndian(serial))
        page.append(contentsOf: littleEndian(pageSequence))
        page.append(contentsOf: [0, 0, 0, 0])            // CRC placeholder
        page.append(UInt8(segments.count))
        page.append(contentsOf: segments)
        page.append(body)

        let checksum = Self.crc32(page)
        page.replaceSubrange(22..<26, with: littleEndian(checksum))
        buffer.append(page)
        pageSequence &+= 1
    }

    // MARK: - 字节序 / CRC

    private func littleEndian<T: FixedWidthInteger>(_ value: T) -> [UInt8] {
        withUnsafeBytes(of: value.littleEndian) { Array($0) }
    }

    private static let crcTable: [UInt32] = (0..<256).map { index -> UInt32 in
        var crc = UInt32(index) << 24
        for _ in 0..<8 {
            crc = (crc & 0x8000_0000) != 0 ? (crc << 1) ^ 0x04C1_1DB7 : (crc << 1)
        }
        return crc
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0
        for byte in data {
            crc = (crc << 8) ^ crcTable[Int(((crc >> 24) ^ UInt32(byte)) & 0xFF)]
        }
        return crc
    }
}
