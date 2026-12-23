//
//  RBRecordingExtensionTests.swift
//  ConduitTests
//
// Phase 3 包 C：录音扩展桥接（控制中心起停 + Live Activity + 后台意图运行时）。
// 只验证路由 / 待执行动作 / 意图执行端注入，不启动真实录音、不碰真实 Documents。
//

import AppIntents
import XCTest
@testable import Conduit

@MainActor
final class RBRecordingExtensionTests: XCTestCase {

    override func setUp() async throws {
        try await super.setUp()
        UserDefaults.standard.removeObject(forKey: RecordingIntentBridge.defaultsKey)
    }

    override func tearDown() async throws {
        UserDefaults.standard.removeObject(forKey: RecordingIntentBridge.defaultsKey)
        try await super.tearDown()
    }

    // MARK: - RecordingIntentBridge

    func testRequestThenConsumeIsOneShot() {
        XCTAssertNil(RecordingIntentBridge.consume(), "初始状态应当没有待执行动作")

        RecordingIntentBridge.request(.start, notifying: false)
        XCTAssertEqual(RecordingIntentBridge.consume(), .start)
        XCTAssertNil(RecordingIntentBridge.consume(), "消费一次后必须清空，避免重复起录")
    }

    func testRequestPostsNotification() {
        let expectation = expectation(forNotification: .rbRecordingIntent, object: nil)
        RecordingIntentBridge.request(.start)
        wait(for: [expectation], timeout: 1)
    }

    func testDiscardPendingAction() {
        RecordingIntentBridge.request(.stop, notifying: false)
        RecordingIntentBridge.discardPendingAction()
        XCTAssertNil(RecordingIntentBridge.consume(), "discard 后不得残留待执行动作")
    }

    func testURLActionParsing() {
        func action(_ string: String) -> RecordingIntentBridge.Action? {
            guard let url = URL(string: string) else { return nil }
            return RecordingIntentBridge.action(from: url)
        }

        XCTAssertEqual(action("recordbean-conduit://record"), .start)
        XCTAssertEqual(action("recordbean-conduit://start"), .start)
        XCTAssertEqual(action("recordbean-conduit://stop"), .stop)
        XCTAssertNil(action("recordbean-conduit://unknown"))
        // 旧 App 的 scheme 仍兼容。
        XCTAssertEqual(action("recordbean://record"), .start)
        XCTAssertEqual(action("recordbean://stop"), .stop)
        XCTAssertNil(action("https://example.com/record"), "非本 App 的 scheme 不该触发录音")
    }

    // MARK: - RBRecordingExtensionBridge.handle(url:)

    func testHandleURLRoutesRecordStopAndRejectsUnknown() {
        XCTAssertTrue(
            RBRecordingExtensionBridge.handle(url: URL(string: "recordbean-conduit://record")!)
        )
        XCTAssertTrue(
            RBRecordingExtensionBridge.handle(url: URL(string: "recordbean-conduit://stop")!)
        )
        XCTAssertFalse(
            RBRecordingExtensionBridge.handle(url: URL(string: "recordbean-conduit://unknown")!)
        )
        XCTAssertFalse(
            RBRecordingExtensionBridge.handle(url: URL(string: "https://example.com/record")!)
        )
    }

    // MARK: - RecordingIntentRuntime handlers

    /// 意图 perform() 必须真正调用注入的执行端（测试替身，不触发真实录音/Live Activity）。
    func testIntentPerformInvokesInstalledHandlers() async throws {
        let previous = RecordingIntentRuntime.handlers
        defer { RecordingIntentRuntime.install(previous) }

        // begin=false + isRecording=true 模拟"本来就在录"：意图走空操作成功分支，
        // 不会在测试宿主里请求 Live Activity。
        var beginCalls = 0
        var endCalls = 0
        RecordingIntentRuntime.install(
            RecordingIntentHandlers(
                beginRecording: { @MainActor in
                    beginCalls += 1
                    return false
                },
                endRecording: { @MainActor in
                    endCalls += 1
                },
                isRecording: { @MainActor in
                    true
                }
            )
        )

        _ = try await StartRecordingIntent().perform()
        XCTAssertEqual(beginCalls, 1, "有执行端时起录意图必须调 beginRecording")
        XCTAssertNil(RecordingIntentBridge.consume(), "走执行端时不该留下待执行动作")

        _ = try await StopRecordingIntent().perform()
        XCTAssertEqual(endCalls, 1, "有执行端时停录意图必须调 endRecording")
        XCTAssertNil(RecordingIntentBridge.consume())
    }

    /// activate() 幂等，并在测试宿主里也完成执行端注册（不触发真实录音）。
    func testActivateInstallsRuntimeHandlersIdempotently() {
        let previous = RecordingIntentRuntime.handlers
        defer { RecordingIntentRuntime.install(previous) }

        RBRecordingExtensionBridge.activate()
        XCTAssertNotNil(RecordingIntentRuntime.handlers, "activate 后必须安装后台意图执行端")
        RBRecordingExtensionBridge.activate()
        XCTAssertNotNil(RecordingIntentRuntime.handlers, "重复 activate 应保持幂等")
    }
}
