import AppIntents
import SwiftUI
import WidgetKit

/// 控制中心里的两个按钮直接用 App 侧的 `StartRecordingIntent` / `StopRecordingIntent`
/// （定义在 `RecordingShared/RecordingIntents.swift`，App 与扩展两个 target 都编译）。
///
/// 这里**不要**再在扩展里定义一份"控制中心专用"意图：只属于扩展的 AppIntent
/// 让系统拒绝执行 `openAppWhenRun`，真机点按钮表现为"按了没反应"
/// （`LNActionExecutorErrorDomain error 2018`，见 Apple 论坛 758637）。
struct RecordControl: ControlWidget {
    static let kind = "com.liuaj.conduit.control.record"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: StartRecordingIntent()) {
                Label("开始录音", systemImage: "mic.fill")
            }
        }
        .displayName("开始录音")
        .description("点一下直接在后台开始录音（不跳 App），锁屏出现录音中卡片，停止后自动上传到 Mac。")
    }
}

/// 控制中心里的「录音豆·停止」按钮：录完随手一按就停，随后自动上传。
struct StopControl: ControlWidget {
    static let kind = "com.liuaj.conduit.control.stop"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: StopRecordingIntent()) {
                Label("停止录音", systemImage: "stop.circle.fill")
            }
        }
        .displayName("停止录音")
        .description("在后台停止当前录音并开始上传，同时收掉锁屏上的录音中卡片。")
    }
}
