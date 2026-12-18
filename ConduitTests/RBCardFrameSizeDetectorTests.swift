import XCTest
@testable import Conduit

final class CardFrameSizeDetectorTests: XCTestCase {
    private let longBytes = 19_899_240
    private let longDurationMs = 9_949_620

    func testCB08LongRecordingUsesVerifiedA5FrameSize() {
        let result = CardFrameSizeDetector.detect(
            byteCount: longBytes,
            durationMs: longDurationMs,
            persistedFrameSize: nil,
            modelName: "CB08",
            serial: "sD1A1CD0000ED"
        )
        XCTAssertEqual(result, .known(frameSize: 40, source: .model, durationMs: longDurationMs))
    }

    func testCB08WithInconsistentDurationIsAmbiguous() {
        let result = CardFrameSizeDetector.detect(
            byteCount: longBytes,
            durationMs: 60_000,
            persistedFrameSize: nil,
            modelName: "CB08",
            serial: "sD1A1CD0000ED"
        )
        XCTAssertEqual(result, .ambiguous(candidates: [40], durationMs: 60_000))
    }

    func testUnknownModelStillWaitsForProbe() {
        let result = CardFrameSizeDetector.detect(
            byteCount: 4_000,
            durationMs: 2_000,
            persistedFrameSize: nil,
            modelName: "XYZ",
            serial: "unknown"
        )
        XCTAssertEqual(result, .pendingProbe(bytes: 4_000))
    }
}
