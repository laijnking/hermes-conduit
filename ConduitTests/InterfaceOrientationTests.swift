import Foundation
import XCTest

final class InterfaceOrientationTests: XCTestCase {
    private let appBundleIdentifier = "com.milim.relay"

    private func appInfoDictionary() throws -> [String: Any] {
        // 录音豆 Conduit overlay 的 bundle id 是 com.liuaj.conduit（与旧 App 共存），
        // 不是上游的 com.milim.relay；测试宿主即 App，回退到 main bundle。
        let bundle = try XCTUnwrap(Bundle(identifier: appBundleIdentifier) ?? Bundle.main)
        let infoData = try Data(contentsOf: bundle.bundleURL.appendingPathComponent("Info.plist"))
        return try XCTUnwrap(
            PropertyListSerialization.propertyList(from: infoData, options: [], format: nil) as? [String: Any]
        )
    }

    /// The iPhone lists landscape so a bot's screen in full screen can turn
    /// sideways; `InterfaceOrientationGate` keeps every other screen in
    /// portrait (#2172), and HermesClientTests checks the gate.
    func testIPhoneOrientationsListLandscapeForTheGate() throws {
        let info = try appInfoDictionary()
        XCTAssertEqual(
            info["UISupportedInterfaceOrientations"] as? [String],
            [
                "UIInterfaceOrientationPortrait",
                "UIInterfaceOrientationLandscapeLeft",
                "UIInterfaceOrientationLandscapeRight"
            ]
        )
    }

    func testIPadOrientationsIncludeBothLandscapeDirections() throws {
        let info = try appInfoDictionary()
        XCTAssertEqual(
            info["UISupportedInterfaceOrientations~ipad"] as? [String],
            [
                "UIInterfaceOrientationPortrait",
                "UIInterfaceOrientationPortraitUpsideDown",
                "UIInterfaceOrientationLandscapeLeft",
                "UIInterfaceOrientationLandscapeRight"
            ]
        )
        XCTAssertNil(info["UIRequiresFullScreen"])
    }
}
