import Combine
import SwiftUI
import WatchKit

/// 手表端首屏：设计稿 `design/watch-ui/` 的六态 + 设置 + 全部记录，全部由真实数据驱动。
///
/// 布局不用 `NavigationStack`：watchOS 的系统导航条会吃掉 44pt 并重复显示时间，
/// 与设计稿 368×448 的顶栏冲突；这里用 `route` 状态自己切屏，返回键由设置/记录页自带。
struct RBWatchRootView: View {
    @ObservedObject var store: WatchRecordingStore

    @State private var now = Date()
    @State private var route: WatchRoute = RBWatchRootView.initialRoute
    @State private var batteryLevel: Float = RBWatchRootView.initialBatteryLevel
    @State private var didAttemptAutoStart = false
    @State private var undoWindowOpenedAt: Date?
    /// 电量告急屏上点了「仍然继续」：本次录音不再弹回告急屏。
    @State private var userKeptRecording = false
    /// 低于 10% 的自动保存只做一次，避免每秒重复 stop。
    @State private var didAutoStopForBattery = false
    /// 传输中屏上点了「稍后再说」：本次会话未传完也不再挡着首屏。
    @State private var postponedSyncingConversation = String?.none
    @StateObject private var preview = WatchAudioPreview()
    @AppStorage(WatchPreferences.autoResumeKey) private var autoResume = true
    /// 已看过「已存 iPhone」屏的那一段：记住 newest localId，下次打开回到「待命」。
    @AppStorage(WatchPreferences.newestSettledKey) private var settledNewestLocalId = ""
    @Environment(\.scenePhase) private var scenePhase

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack(alignment: .topTrailing) {
            switch route {
            case .main:
                mainScreen
            case .settings:
                WatchSettingsScreen(
                    store: store,
                    onBack: { route = .main },
                    onOpenRecords: { route = .records }
                )
            case .records:
                WatchRecordListView(store: store, onBack: { route = .settings })
            }

            if route == .main {
                settingsButton
            }
        }
        // 齿轮必须落在顶栏那一条（y≈0–26pt）：ZStack 默认从安全区下方起算，
        // 会让它掉到计时/标题行上压字（2026-12-14 19:54 录音中屏截图实测）。
        .ignoresSafeArea(edges: .top)
        .watchScreen()
        .onChange(of: scenePhase) { _, phase in
            // 退到后台也算看过「已存 iPhone」，再打开是「待命」。
            if phase == .background, screenState == .done { settleNewest() }
        }
        .onReceive(timer) { tick in
            now = tick
            refreshBattery(tick)
            // 撤销窗口过期就把起点清掉，避免残留状态影响下一次打开即录。
            if let openedAt = undoWindowOpenedAt, !WatchUndoWindow.isOpen(openedAt: openedAt, now: tick) {
                undoWindowOpenedAt = nil
            }
            enforceBatteryAutoStop()
        }
        .task {
            // 打开即录（方案 43 §6-S2）。
#if DEBUG
            // 真机抓图钩子优先：设了 RB_AUTO_RECORD_SECONDS 就由它自己管起停，不走打开即录。
            if await autoRecordForDeviceTest() { return }
#endif
            await autoStartOnOpen()
        }
        .onChange(of: store.isRecorderRunning) { _, running in
            // 重新开录是一次新的会话：允许告急屏与「稍后再说」重新出现。
            if running {
                userKeptRecording = false
                postponedSyncingConversation = nil
                didAutoStopForBattery = false
            }
        }
    }

    // MARK: - 路由

    private enum WatchRoute {
        case main
        case settings
        case records
    }

    private static var initialRoute: WatchRoute {
#if DEBUG
        if WatchScreenshotFixture.wantsSettingsRoute { return .settings }
        if WatchScreenshotFixture.wantsRecordsRoute { return .records }
#endif
        return .main
    }

    private static var initialBatteryLevel: Float {
#if DEBUG
        if let override = WatchScreenshotFixture.batteryOverride { return Float(override) }
#endif
        return WKInterfaceDevice.current().batteryLevel
    }

    private var settingsButton: some View {
        Button {
            route = .settings
        } label: {
            Image(systemName: "gearshape")
                .font(RBWatchTheme.Text.smStrong)
                .foregroundStyle(RBWatchTheme.Palette.muted)
                .frame(width: RBWatchTheme.Layout.settingsButton, height: RBWatchTheme.Layout.settingsButton)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("watch-open-settings")
        .accessibilityLabel("设置")
        .padding(.trailing, RBWatchTheme.Layout.clockReserve)
        // 右上角是系统时钟（watchOS 自带，y≈0–22pt）：齿轮与时钟同排但让开时钟宽度，
        // 压在时钟上会叠字；下移一行又会压到第一张卡片（2026-12-14 两次截图实测）。
        .padding(.top, RBWatchTheme.Space.s1)
    }

    // MARK: - 六态

    private var today: WatchTodaySummary.Today {
        var summary = WatchTodaySummary.today(store.manifest, now: now)
#if DEBUG
        // 夹具把运行态置真时，本次计时要从夹具写的 activeRecording.recordedAt 起算，
        // 否则录音中屏永远 0:00（真机上这条分支不会走）。
        // watchOS 模拟器起不了真麦克风，`store.activate()` 又会把没有真实录音文件的
        // activeRecording 恢复成「被打断」并清空，所以本次计时只能由夹具给秒数。
        if fixtureForcesRecording {
            let seconds = Double(ProcessInfo.processInfo.environment["RB_WATCH_ACTIVE_SECONDS"] ?? "") ?? WatchScreenshotFixture.activeSecondsDefault
            summary.activeElapsedMs = Int(max(0, seconds) * 1000)
            summary.totalMs += summary.activeElapsedMs
            summary.segmentCount += 1
        }
#endif
        return summary
    }

    private var latestSentRows: [WatchDoneScreen.Row] {
        store.recordings
            .sorted { $0.recordedAt > $1.recordedAt }
            .prefix(3)
            .map { record in
                // 表上只知道「已存 iPhone / 待传 / 失败」；「到 Mac」需要 iPhone 回传 Mac 收据，
                // 当前 manifest 没有该字段（见 docs/方案/46 未完成项），所以第三态先不伪造。
                let state = rowStatus(for: record.state)
                return WatchDoneScreen.Row(
                    id: record.localId,
                    time: WatchTimeText.hhmm(record.recordedAt),
                    duration: WatchDurationText.duration(record.durationMs),
                    isSent: record.state == .storedOnPhone,
                    status: state.text,
                    statusColor: state.color
                )
            }
    }

    private func rowStatus(for state: WatchRecordingState) -> (text: String, color: Color) {
        switch state {
        case .storedOnPhone:
            return ("已存", RBWatchTheme.Palette.success)
        case .syncFailed:
            // 红＝失败、金＝待传，颜色在读屏里不存在，词必须分开（a11y 审计 2026-12-14）。
            return ("同步失败", RBWatchTheme.Palette.rec)
        default:
            return ("待传", RBWatchTheme.Palette.warning)
        }
    }

    private var activeElapsedMs: Int? {
        guard let active = store.activeRecording else { return nil }
        return Int(max(0, now.timeIntervalSince(active.recordedAt)) * 1000)
    }

    private var sessionConversationId: String? {
        store.activeRecording?.conversationId ?? store.recordings.first?.conversationId
    }

    private var sessionProgress: (sent: Int, total: Int) {
        WatchTodaySummary.session(store.manifest, conversationId: sessionConversationId ?? "")
    }

    private var interruptedRecord: WatchRecording? { today.lastInterrupted }

    private var newestLocalId: String? {
        store.recordings.max { $0.recordedAt < $1.recordedAt }?.localId
    }

    /// 「已存 iPhone」是一次性确认屏：看过（或 App 退到后台）之后就回「待命」。
    private var newestSettled: Bool {
        guard let newestLocalId else { return false }
        return settledNewestLocalId == newestLocalId
    }

    private func settleNewest() {
        if let newestLocalId { settledNewestLocalId = newestLocalId }
    }

    /// 电量未知（WKInterfaceDevice 返回 -1）时按「读数不可用」处理，不编数字。
    private var batteryReading: Double? {
#if DEBUG
        // 模拟器上 `WKInterfaceDevice.batteryLevel` 恒为 -1，抓图时由夹具给读数。
        if let override = WatchScreenshotFixture.batteryOverride { return override }
#endif
        return batteryLevel >= 0 ? Double(batteryLevel) : nil
    }

    private var screenState: WatchScreenState {
        let session = sessionProgress
        return WatchScreenResolver.resolve(
            WatchScreenInputs(
                isRecording: store.isRecorderRunning || fixtureForcesRecording,
                today: today,
                battery: batteryReading,
                newestInterrupted: interruptedRecord,
                pendingCount: today.pendingCount,
                sessionSent: session.sent,
                sessionTotal: session.total,
                keepRecordingOnLowBattery: userKeptRecording,
                postponedSession: postponedSyncingConversation == sessionConversationId,
                newestSettled: newestSettled
            )
        )
    }

    @ViewBuilder
    private var mainScreen: some View {
        VStack(spacing: 0) {
            switch screenState {
            case .idle:
                WatchIdleScreen(
                    today: today,
                    battery: batteryReading,
                    sentCount: today.sentCount,
                    pendingCount: today.pendingCount,
                    onStart: { startRecording() }
                )
            case .recording:
                WatchRecordingScreen(
                    today: today,
                    battery: batteryReading,
                    pendingCount: today.pendingCount,
                    canPin: false,
                    onPin: {},
                    onStop: { store.stop() }
                )
            case .syncing:
                WatchSyncingScreen(
                    sent: sessionProgress.sent,
                    total: sessionProgress.total,
                    onLater: { postponedSyncingConversation = sessionConversationId }
                )
            case .done:
                WatchDoneScreen(
                    today: today,
                    rows: latestSentRows,
                    onContinue: {
                        settleNewest()
                        startRecording()
                    }
                )
            case .stopped:
                if let interruptedRecord {
                    WatchStoppedScreen(
                        interrupted: interruptedRecord,
                        battery: batteryReading,
                        canPreview: previewableURL != nil,
                        onPreview: { togglePreview() },
                        onResume: { startRecording() }
                    )
                }
            case .lowBattery:
                WatchLowBatteryScreen(
                    today: today,
                    battery: batteryReading,
                    onKeepRecording: {
                        userKeptRecording = true
                        if !store.isRecorderRunning { startRecording() }
                    },
                    onStop: { store.stop() }
                )
            }

            if let openedAt = visibleUndoWindowOpenedAt {
                undoCapsule(openedAt: openedAt)
            }
            if let status = visibleAutoResumeStatus {
                autoResumeLine(status)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, RBWatchTheme.Space.s4)
        .padding(.bottom, RBWatchTheme.Space.s2)
        // 「未连手机」不再是屏底一行（审计：会把它下面三屏挤过 224pt），改由顶栏图标表达。
        .environment(\.watchOfflineHint, showsOfflineHint)
        .accessibilityIdentifier("watch-state-\(screenState.rawValue)")
    }

    // MARK: - 打开即录与撤销

    /// 打开即录：本次界面生命周期只尝试一次。意图的 pending 动作由 App 的 onAppear 先行消费，
    /// 这里只在「没人要求停止、也还没在录」时接上，不会和意图链路双起录。
    private func autoStartOnOpen() async {
        guard !didAttemptAutoStart else { return }
        didAttemptAutoStart = true
        guard WatchAutoStartPolicy.shouldAutoStart(
            isRecorderRunning: store.isRecorderRunning,
            isFinalizing: store.isFinalizing,
            hasActiveRecording: store.activeRecording != nil,
            lastError: store.lastError,
            lastStopIntentAt: WatchPendingAction.lastStopRequestedAt(),
            now: Date()
        ) else { return }
        await store.start()
        // 权限被拒、写盘失败、或被并发的意图起录抢先：没真的开始就没有可撤销的东西。
        guard store.isRecorderRunning else { return }
        let openedAt = Date()
        now = openedAt
        undoWindowOpenedAt = openedAt
    }

    private func startRecording() {
        guard !store.isRecorderRunning else { return }
        Task { await store.start() }
    }

    /// 有原件压在表上、却还没跟 iPhone 连上 = 顶栏加一个斜杠手机图标。
    private var showsOfflineHint: Bool {
        !store.connectivityActivated && today.pendingCount > 0
    }

    private var visibleUndoWindowOpenedAt: Date? {
        guard store.isRecorderRunning,
              let openedAt = undoWindowOpenedAt,
              WatchUndoWindow.isOpen(openedAt: openedAt, now: now) else { return nil }
        return openedAt
    }

    /// 3 秒撤销胶囊：点它 = 停止并丢弃这一段，不留文件、不入队。
    private func undoCapsule(openedAt: Date) -> some View {
        Button {
            undoingAutoStart()
        } label: {
            HStack(spacing: RBWatchTheme.Space.s1) {
                Text("不录了")
                    .font(RBWatchTheme.Text.caption)
                Spacer(minLength: 0)
                Text("\(WatchUndoWindow.remainingSeconds(openedAt: openedAt, now: now))")
                    .font(RBWatchTheme.Text.caption)
                    .monospacedDigit()
            }
            .foregroundStyle(RBWatchTheme.Palette.muted)
            .padding(.horizontal, RBWatchTheme.Space.s3)
            .frame(height: RBWatchTheme.Layout.undoCapsule)
            .background(
                RoundedRectangle(cornerRadius: RBWatchTheme.Radius.sm, style: .continuous)
                    .fill(RBWatchTheme.Palette.surface2)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("watch-undo-auto-record")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "取消这次自动录音，还剩 \(WatchUndoWindow.remainingSeconds(openedAt: openedAt, now: now)) 秒"
        )
        .padding(.top, RBWatchTheme.Space.s2)
    }

    private func undoingAutoStart() {
        // 秒表每秒才刷一次，窗口过期后按钮可能还挂在屏上不到 1 秒：这里按真实时间再判一次，
        // 过期就不许撤销（与胶囊显示共用 `WatchUndoWindow`，不会两套口径）。
        guard let openedAt = undoWindowOpenedAt,
              WatchUndoWindow.isOpen(openedAt: openedAt, now: Date()) else {
            undoWindowOpenedAt = nil
            return
        }
        undoWindowOpenedAt = nil
        store.discardActiveRecording()
    }

    // MARK: - 打断续录状态行

    private var visibleAutoResumeStatus: WatchAutoResumeStatus? {
        switch store.autoResumeStatus {
        case .idle:
            return nil
        case .resumed:
            return WatchAutoResumePolicy.resumedBannerIsVisible(
                changedAt: store.autoResumeStatusChangedAt,
                now: now
            ) ? .resumed : nil
        case .resuming, .reminder:
            return store.autoResumeStatus
        }
    }

    @ViewBuilder
    private func autoResumeLine(_ status: WatchAutoResumeStatus) -> some View {
        if status == .reminder {
            // 自动续录没成功：这一行本身就是「点一下继续」。
            Button {
                Task {
                    await store.start()
                    if store.isRecorderRunning { store.setAutoResumeStatus(.idle) }
                }
            } label: {
                HStack(spacing: RBWatchTheme.Space.s1) {
                    Image(systemName: "mic.badge.plus")
                        .font(.system(size: RBWatchTheme.Layout.rowIcon, weight: .semibold))
                    Text(status.displayText ?? "")
                        .font(RBWatchTheme.Text.xs)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(RBWatchTheme.Palette.warning)
                .padding(.horizontal, RBWatchTheme.Space.s3)
                .frame(height: RBWatchTheme.Layout.statusRow)
                .background(
                    RoundedRectangle(cornerRadius: RBWatchTheme.Radius.sm, style: .continuous)
                        .fill(RBWatchTheme.Palette.surface)
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("watch-auto-resume-status")
            .accessibilityLabel("被打断，点一下继续录音")
            .padding(.top, RBWatchTheme.Space.s2)
        } else {
            HStack(spacing: RBWatchTheme.Space.s1) {
                if status == .resuming {
                    ProgressView()
                        .scaleEffect(RBWatchTheme.Layout.spinnerScale)
                } else {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .font(.system(size: RBWatchTheme.Layout.rowIcon))
                }
                Text(status.displayText ?? "")
                    .font(RBWatchTheme.Text.xs)
                Spacer(minLength: 0)
            }
            .foregroundStyle(status == .resumed ? RBWatchTheme.Palette.success : RBWatchTheme.Palette.muted)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("watch-auto-resume-status")
            .padding(.top, RBWatchTheme.Space.s2)
        }
    }

    // MARK: - 电量

    private func refreshBattery(_ tick: Date) {
#if DEBUG
        if let override = WatchScreenshotFixture.batteryOverride {
            batteryLevel = Float(override)
            if !store.isRecorderRunning { didAutoStopForBattery = false }
            return
        }
#endif
        let level = WKInterfaceDevice.current().batteryLevel
        if level >= 0 { batteryLevel = level }
        if !store.isRecorderRunning { didAutoStopForBattery = false }
    }

    /// 掉到 10% 自动保存并停止（`WatchBatteryGuard.autoStopLevel` 是唯一真源，界面文案同源）。
    private func enforceBatteryAutoStop() {
        guard !didAutoStopForBattery,
              WatchBatteryGuard.shouldAutoStop(level: Double(batteryLevel), isRecording: store.isRecorderRunning) else {
            return
        }
        didAutoStopForBattery = true
        store.stop()
    }

    // MARK: - 听最后一条

    private var previewableURL: URL? {
        if let interrupted = interruptedRecord, let url = store.localFileURL(for: interrupted) {
            return url
        }
        if let latest = store.recordings.sorted(by: { $0.recordedAt > $1.recordedAt }).first {
            return store.localFileURL(for: latest)
        }
        return nil
    }

    private var previewableRecordId: String? {
        if let interrupted = interruptedRecord { return interrupted.localId }
        return store.recordings.sorted(by: { $0.recordedAt > $1.recordedAt }).first?.localId
    }

#if DEBUG
    /// 夹具覆盖「正在录」：模拟器里 watchOS 拿不到可用麦克风，`store.start()` 起不来，
    /// 录音中屏在模拟器上只能靠它把运行态置真；计时、今日累计、待传段数仍由
    /// `WatchTodaySummary` 从夹具 manifest 真算（夹具只写数据，不写数字）。
    private var fixtureForcesRecording: Bool {
        let forced: [WatchScreenshotFixture.Scenario] = [.recording, .lowBattery]
        return forced.contains(WatchScreenshotFixture.requested ?? .idle) && !store.isRecorderRunning
    }
#endif

    private func togglePreview() {
        guard let url = previewableURL, let id = previewableRecordId, !store.isRecorderRunning else { return }
        preview.toggle(url: url, localId: id)
    }

#if DEBUG
    /// 仅供真机/自动化抓图：`devicectl device process launch -e RB_AUTO_RECORD_SECONDS=150` 启动即开录，
    /// 到点自动停。watchOS 没有触摸注入，录音中态截图只能靠这个钩子跑。只在 Debug 编译。
    private func autoRecordForDeviceTest() async -> Bool {
        guard let raw = ProcessInfo.processInfo.environment["RB_AUTO_RECORD_SECONDS"],
              let seconds = Double(raw), seconds > 0 else { return false }
        guard !store.isRecorderRunning else { return true }
        await store.start()
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        if store.isRecorderRunning { store.stop() }
        return true
    }
#endif
}


/// 表盘复杂功能点开 ConduitWatch 的深链。ConduitWatch/Info.plist 只注册了
/// `conduitwatch` scheme，所以旧的 `recordbean://watch-record` 统一换到这里；
/// 表盘扩展（RecordingWidgets）使用同一个 URL。
enum RBWatchDeepLink {
    static let scheme = "conduitwatch"
    static let host = "watch-record"
    static let watchRecordURL = URL(string: "\(scheme)://\(host)")!

    static func isWatchRecord(_ url: URL) -> Bool {
        url.scheme?.lowercased() == scheme && url.host?.lowercased() == host
    }
}

/// 从 ConduitWatch 首页 NavigationLink 或深链进入录音豆录音页时的入口包装：
/// 与旧 RecorderBeanWatchApp 一样在出现/回前台时消费意图动作并刷新表盘快照。
struct RBWatchRecordingEntryView: View {
    @EnvironmentObject private var model: WatchAppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        RBWatchRootView(store: model.store)
            .onAppear {
                model.consumePendingAction()
                model.store.refreshComplicationSnapshot()
            }
            .onChange(of: scenePhase, initial: false) { _, phase in
                if phase == .active {
                    model.consumePendingAction()
                    model.store.refreshComplicationSnapshot()
                }
            }
    }
}
