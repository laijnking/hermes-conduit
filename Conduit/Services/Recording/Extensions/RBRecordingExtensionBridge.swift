//
//  RBRecordingExtensionBridge.swift
//  Conduit
//
// Phase 3 包 C：把控制中心 / Live Activity / 后台意图接到新录音核心
// `RBRecordingController.shared`。App 启动时由 `didFinishLaunching` 调
// `activate()` 注册执行端与停录收尾，不能依赖 SwiftUI View body。
//

import Combine
import Foundation
import os

@MainActor
enum RBRecordingExtensionBridge {
    private static let log = Logger(subsystem: "com.liuaj.conduit", category: "recording.intent")

    /// 本进程启动时刻，只用于收掉上一次进程（崩溃 / 被杀）留下的 Live Activity。
    private static let processStartedAt = Date()

    /// `activate()` 幂等闸门。
    private static var activated = false

    /// 停录收尾观察者：任何一条停录路径（意图、URL、界面按钮、来电中断）都要收掉卡片。
    private static var cancellables: Set<AnyCancellable> = []
    private static var phaseWasRecording = false

    /// 单元测试宿主里不接触真实 `RBRecordingController.shared`（会建/读真实 Documents），
    /// 也不启动真实录音；测试用 `RecordingIntentRuntime.install` 装测试替身。
    private static var isRunningUnitTests: Bool {
        NSClassFromString("XCTestCase") != nil
    }

    // MARK: - App 启动注册

    /// 在 `didFinishLaunching` 里调用一次。幂等；安装后台起停执行端、
    /// 停录收尾观察者，并对账冷启动前残留的 Live Activity。
    static func activate() {
        guard !activated else { return }
        activated = true

        installRuntimeHandlers()

        // 测试宿主不碰共享控制器（其初始化会读写真实 Documents）也不动 ActivityKit；
        // 测试需要验证的意图回调由测试替身直接注入 `RecordingIntentRuntime`。
        guard !isRunningUnitTests else {
            log.notice("xctest_host_skip_controller_observation")
            return
        }

        observePhase()
        Task { @MainActor in
            await RecordingLiveActivity.endStale(before: processStartedAt)
        }
    }

    // MARK: - 后台意图执行端

    private static func installRuntimeHandlers() {
        RecordingIntentRuntime.install(
            RecordingIntentHandlers(
                beginRecording: { @MainActor in
                    guard !isRunningUnitTests else {
                        throw RecordingIntentFailure.notStarted("单元测试宿主不启动真实录音")
                    }
                    let controller = RBRecordingController.shared
                    // 已经在录：不新建第二段、不重置计时，交给意图当"空操作成功"处理。
                    guard !controller.isRecording else { return false }
                    do {
                        try await controller.start()
                    } catch {
                        throw RecordingIntentFailure.notStarted(
                            failureReason(for: error, controller: controller)
                        )
                    }
                    // 以 controller 实际状态为准，避免静默失败被当成成功。
                    guard controller.isRecording else {
                        throw RecordingIntentFailure.notStarted(
                            controller.alertMessage ?? "开始录音失败"
                        )
                    }
                    log.info("后台意图起录成功")
                    return true
                },
                endRecording: { @MainActor in
                    guard !isRunningUnitTests else { return }
                    let controller = RBRecordingController.shared
                    guard controller.isRecording else { return }
                    await controller.stop()
                    log.info("后台意图停录")
                },
                isRecording: { @MainActor in
                    guard !isRunningUnitTests else { return false }
                    return RBRecordingController.shared.isRecording
                }
            )
        )
    }

    /// 离开 recording 阶段（停录、失败、来电打断）后收掉 Live Activity。
    private static func observePhase() {
        let controller = RBRecordingController.shared
        phaseWasRecording = controller.isRecording
        controller.$phase
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { phase in
                MainActor.assumeIsolated {
                    let recording: Bool
                    if case .recording = phase {
                        recording = true
                    } else {
                        recording = false
                    }
                    let leftRecording = phaseWasRecording && !recording
                    phaseWasRecording = recording
                    guard leftRecording else { return }
                    Task { @MainActor in
                        await RecordingLiveActivity.endAll()
                    }
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - URL 深链

    /// `recordbean-conduit://record` → 异步起录；`recordbean-conduit://stop` → 停录。
    /// 只做路由与返回是否识别，未知 URL 返回 false。
    static func handle(url: URL) -> Bool {
        guard let action = RecordingIntentBridge.action(from: url) else {
            log.notice("忽略未知录音链接 scheme=\(url.scheme ?? "nil", privacy: .public)")
            return false
        }
        guard !isRunningUnitTests else { return true }
        switch action {
        case .start:
            Task { @MainActor in
                await startFromURL()
            }
        case .stop:
            Task { @MainActor in
                await stopFromURL()
            }
        }
        return true
    }

    private static func startFromURL() async {
        let controller = RBRecordingController.shared
        guard !controller.isRecording else { return }
        do {
            try await controller.start()
            log.info("链接起录成功")
        } catch {
            let reason = failureReason(for: error, controller: controller)
            if controller.alertMessage?.isEmpty ?? true {
                controller.alertMessage = reason
            }
            log.error("链接起录失败 reason=\(reason, privacy: .public)")
        }
    }

    private static func stopFromURL() async {
        let controller = RBRecordingController.shared
        guard controller.isRecording else { return }
        await controller.stop()
        log.info("链接停录完成")
    }

    private static func failureReason(for error: Error, controller: RBRecordingController) -> String {
        if let message = controller.alertMessage, !message.isEmpty {
            return message
        }
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            return description
        }
        let description = error.localizedDescription
        return description.isEmpty ? "开始录音失败" : description
    }
}
