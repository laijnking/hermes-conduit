//
//  RBRecordingCoreTests.swift
//  ConduitTests
//
// Phase 0 录音核心：音频会话协调器冲突/优先级/CallKit/重置/0.45s 延迟释放，
// 以及上传队列在 401/403/无会话/代理不可用/网络/5xx/永久错误下的保留与续传语义。
//

import AVFAudio
import XCTest
@testable import Conduit

@MainActor
final class RBRecordingCoreTests: XCTestCase {

    // MARK: - Helpers

    private func makeCoordinator() -> (VoiceAudioSessionCoordinator, RBTestVoiceSession) {
        let session = RBTestVoiceSession()
        let coordinator = VoiceAudioSessionCoordinator(session: session)
        coordinator.preferredInputHandler = { [weak session] port in
            try session?.setPreferredInput(port)
        }
        return (coordinator, session)
    }

    private func makeAdapter(
        coordinator: VoiceAudioSessionCoordinator,
        session: RBTestVoiceSession
    ) -> (RBAudioSessionManager, RBScheduledClosures) {
        let closures = RBScheduledClosures()
        let suite = "RBRecordingCoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let adapter = RBAudioSessionManager(
            coordinator: coordinator,
            session: session,
            defaults: defaults,
            schedule: { delay, body in closures.record(delay: delay, body: body) }
        )
        return (adapter, closures)
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("RBRecordingCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    private func makeUploader(
        transport: FakeUploadTransport,
        credentials: CredentialsBox,
        root: URL,
        clock: ManualClock = ManualClock(),
        schedules: UploadScheduledClosures = UploadScheduledClosures()
    ) -> BackgroundUploader {
        let recordings = root.appendingPathComponent("recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: recordings, withIntermediateDirectories: true)
        let uploader = BackgroundUploader(
            transport: transport,
            credentials: { credentials.credentials },
            stateFile: root.appendingPathComponent("upload-queue.json"),
            bodyDirectory: root.appendingPathComponent("upload-body", isDirectory: true),
            recordingsDirectory: recordings,
            scheduleRetry: { delay, work in schedules.record(delay: delay, body: work) },
            now: { clock.now }
        )
        return uploader
    }

    private func makeAudioFile(named name: String, in directory: URL, bytes: Int = 4096) -> URL {
        let recordings = directory.appendingPathComponent("recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: recordings, withIntermediateDirectories: true)
        let url = recordings.appendingPathComponent(name)
        try? Data(repeating: 0x5A, count: bytes).write(to: url)
        return url
    }

    private func makeMeta(localId: String) -> UploadMeta {
        UploadMeta(
            localId: localId,
            recordedAt: "2026-12-16T10:00:00+08:00",
            durationMs: 10000,
            deviceName: "iPhone",
            appVersion: "0.1.0",
            conversationId: nil
        )
    }

    private let recordingConfig = VoiceAudioSessionConfiguration.recordingCapture(preferHeadsetInput: true)

    // MARK: - Coordinator: priority / conflict / takeover / release

    func testRecordingCaptureConfiguresOldAudioSessionPolicyAndIsCaptureOwner() throws {
        let (coordinator, session) = makeCoordinator()

        let lease = try coordinator.acquire(.recordingCapture, configuration: recordingConfig)

        XCTAssertEqual(coordinator.appliedPolicy, .recordingCapture(recordingConfig))
        XCTAssertTrue(coordinator.hasCaptureOwner)
        XCTAssertTrue(coordinator.hasRecordingOwner)
        XCTAssertEqual(session.categoryCalls.last?.category, .playAndRecord)
        XCTAssertEqual(session.categoryCalls.last?.mode, .default)
        XCTAssertTrue(session.categoryCalls.last?.options.contains(.defaultToSpeaker) ?? false)
        XCTAssertTrue(session.categoryCalls.last?.options.contains(.allowBluetoothA2DP) ?? false)
        XCTAssertTrue(session.categoryCalls.last?.options.contains(.allowBluetooth) ?? false)
        XCTAssertEqual(session.activationCount, 1)

        coordinator.release(lease)
        XCTAssertFalse(coordinator.hasCaptureOwner)
        XCTAssertNil(coordinator.appliedPolicy)
        XCTAssertEqual(session.deactivationCount, 1)
    }

    func testRecordingCaptureRejectedWhenVoiceOrPlaybackLeaseIsHeld() throws {
        let (coordinator, session) = makeCoordinator()
        let playback = try coordinator.acquire(.standalonePlayback)
        let categoriesBefore = session.categoryCalls.count

        XCTAssertThrowsError(try coordinator.acquire(.recordingCapture, configuration: recordingConfig)) { error in
            XCTAssertEqual(error as? VoiceAudioSessionError, .audioBusy)
        }
        XCTAssertEqual(coordinator.appliedPolicy, .standalonePlayback)
        XCTAssertEqual(session.categoryCalls.count, categoriesBefore, "refused recording must not reconfigure the session")
        coordinator.release(playback)

        // A voice conversation capture also blocks recording until it ends.
        let conversation = try coordinator.acquire(.conversationCapture)
        XCTAssertThrowsError(try coordinator.acquire(.recordingCapture, configuration: recordingConfig)) { error in
            XCTAssertEqual(error as? VoiceAudioSessionError, .audioBusy)
        }
        coordinator.release(conversation)
        let recording = try coordinator.acquire(.recordingCapture, configuration: recordingConfig)
        coordinator.release(recording)
    }

    func testPlaybackVoiceAndWakeAreRefusedWhileRecording() throws {
        let (coordinator, session) = makeCoordinator()
        let recording = try coordinator.acquire(.recordingCapture, configuration: recordingConfig)
        let categoriesWhileRecording = session.categoryCalls.count

        for intent in [VoiceAudioIntent.conversationCapture, .conversationPlayback, .standalonePlayback, .mediaPlayback, .wakeListening] {
            XCTAssertThrowsError(try coordinator.acquire(intent)) { error in
                XCTAssertEqual(error as? VoiceAudioSessionError, .recordingInProgress)
            }
        }
        XCTAssertEqual(session.categoryCalls.count, categoriesWhileRecording)
        XCTAssertEqual(coordinator.appliedPolicy, .recordingCapture(recordingConfig))

        coordinator.release(recording)
        // Stopped recording: playback acquires again and the category is restored to playback.
        let playback = try coordinator.acquire(.standalonePlayback)
        XCTAssertEqual(session.categoryCalls.last?.category, .playback)
        XCTAssertEqual(coordinator.appliedPolicy, .standalonePlayback)
        coordinator.release(playback)
    }

    func testSimultaneousAcquireTakeoverReleaseRestoresPolicy() async throws {
        let (coordinator, session) = makeCoordinator()
        var gaveWay = false
        let playback = try coordinator.acquire(.standalonePlayback) { gaveWay = true }
        let media = try coordinator.acquire(.mediaPlayback)
        XCTAssertEqual(coordinator.appliedPolicy, .standalonePlayback)

        let conversation = try coordinator.acquire(.conversationCapture)
        for _ in 0..<100 where !gaveWay { await Task.yield() }
        XCTAssertTrue(gaveWay, "capture takeover notifies lower-priority owners")
        XCTAssertEqual(coordinator.appliedPolicy, .conversation)

        coordinator.release(conversation)
        XCTAssertEqual(coordinator.appliedPolicy, .standalonePlayback)
        coordinator.release(playback)
        XCTAssertEqual(coordinator.appliedPolicy, .mediaPlayback)
        coordinator.release(media)
        XCTAssertNil(coordinator.appliedPolicy)
        XCTAssertEqual(session.deactivationCount, 1, "only the last owner deactivates")
    }

    func testRecordingLeaseReleaseRestoresPriorConversationAfterItEnds() throws {
        let (coordinator, session) = makeCoordinator()
        let conversation = try coordinator.acquire(.conversationCapture)
        coordinator.release(conversation)
        let recording = try coordinator.acquire(.recordingCapture, configuration: recordingConfig)
        coordinator.release(recording)
        XCTAssertNil(coordinator.appliedPolicy)
        XCTAssertEqual(session.categoryCalls.last?.category, .playAndRecord)

        let conversationAgain = try coordinator.acquire(.conversationCapture)
        XCTAssertEqual(coordinator.appliedPolicy, .conversation)
        XCTAssertEqual(session.categoryCalls.last?.mode, .voiceChat)
        coordinator.release(conversationAgain)
    }

    // MARK: - CallKit synchronous stop

    func testConfigureForIncomingCallSynchronouslyStopsRecordingAndReleasesLease() throws {
        let (coordinator, session) = makeCoordinator()
        let recording = try coordinator.acquire(.recordingCapture, configuration: recordingConfig)
        _ = recording
        var events: [String] = []
        coordinator.recordingInterruptionHandler = {
            events.append("stopRecording")
        }

        coordinator.configureForIncomingCall()

        XCTAssertEqual(events, ["stopRecording"], "recording must be stopped synchronously inside configureForIncomingCall")
        XCTAssertFalse(coordinator.hasRecordingOwner)
        XCTAssertFalse(coordinator.hasCaptureOwner)
        XCTAssertTrue(coordinator.isInNativeCall)
        XCTAssertNil(coordinator.appliedPolicy)
        XCTAssertEqual(session.categoryCalls.last?.mode, .voiceChat)
        XCTAssertFalse(session.categoryCalls.last?.options.contains(.defaultToSpeaker) ?? true)
        // After the call starts, recording is refused; after the call ends it can acquire again.
        XCTAssertThrowsError(try coordinator.acquire(.recordingCapture, configuration: recordingConfig)) { error in
            XCTAssertEqual(error as? VoiceAudioSessionError, .recordingInCall)
        }
        coordinator.nativeCallEnded()
        let afterCall = try coordinator.acquire(.recordingCapture, configuration: recordingConfig)
        XCTAssertTrue(coordinator.hasRecordingOwner)
        coordinator.release(afterCall)
    }

    // MARK: - mediaServicesWereReset

    func testMediaServicesWereResetClearsLeasesAndAppliedPolicyWithoutDeactivating() throws {
        let (coordinator, session) = makeCoordinator()
        let recording = try coordinator.acquire(.recordingCapture, configuration: recordingConfig)
        XCTAssertNotNil(coordinator.appliedPolicy)
        session.resetRecordings()

        coordinator.handleMediaServicesWereReset()

        XCTAssertNil(coordinator.appliedPolicy)
        XCTAssertFalse(coordinator.hasCaptureOwner)
        XCTAssertFalse(coordinator.hasRecordingOwner)
        XCTAssertEqual(session.deactivationCount, 0, "must not call setActive on the invalidated session")
        // Releasing the stale lease is a no-op, and a fresh acquire works.
        coordinator.release(recording)
        let fresh = try coordinator.acquire(.standalonePlayback)
        XCTAssertEqual(coordinator.appliedPolicy, .standalonePlayback)
        XCTAssertEqual(session.categoryCalls.last?.category, .playback)
        coordinator.release(fresh)
    }

    // MARK: - Adapter: 0.45s delayed release + delegation

    func testAdapterDelaysRecordingLeaseReleaseBy045Seconds() throws {
        let (coordinator, session) = makeCoordinator()
        let (adapter, scheduled) = makeAdapter(coordinator: coordinator, session: session)

        try adapter.beginRecording()
        XCTAssertTrue(adapter.isRecordingActive)
        XCTAssertTrue(coordinator.hasRecordingOwner)

        adapter.endRecording()
        XCTAssertFalse(adapter.isRecordingActive)
        XCTAssertEqual(scheduled.entries.count, 1)
        XCTAssertEqual(scheduled.entries[0].delay, RBAudioSessionManager.deactivationDelay, accuracy: 0.001)
        XCTAssertTrue(coordinator.hasRecordingOwner, "lease must stay held during the 0.45s tail")
        XCTAssertEqual(coordinator.appliedPolicy, .recordingCapture(recordingConfig))

        scheduled.runNext()
        XCTAssertFalse(coordinator.hasRecordingOwner)
        XCTAssertNil(coordinator.appliedPolicy)
        XCTAssertEqual(session.deactivationCount, 1)
    }

    func testRestartWithinDelayReusesLeaseAndCancelsOldRelease() throws {
        let (coordinator, session) = makeCoordinator()
        let (adapter, scheduled) = makeAdapter(coordinator: coordinator, session: session)

        try adapter.beginRecording()
        adapter.endRecording()
        XCTAssertEqual(scheduled.entries.count, 1)
        let firstDelay = scheduled.entries[0]
        try adapter.beginRecording()
        // The old delayed release must be a no-op.
        firstDelay.body()
        XCTAssertTrue(coordinator.hasRecordingOwner)
        XCTAssertTrue(adapter.isRecordingActive)
        XCTAssertEqual(session.deactivationCount, 0)

        adapter.endRecording()
        scheduled.runLast()
        XCTAssertFalse(coordinator.hasRecordingOwner)
        XCTAssertNil(coordinator.appliedPolicy)
    }

    func testAdapterAcquirePlaybackDelegatesToCoordinatorAndRefusesDuringRecording() throws {
        let (coordinator, session) = makeCoordinator()
        let (adapter, scheduled) = makeAdapter(coordinator: coordinator, session: session)

        try adapter.beginRecording()
        XCTAssertFalse(adapter.acquirePlayback(), "playback cannot steal the session from recording")
        XCTAssertEqual(coordinator.appliedPolicy, .recordingCapture(recordingConfig))

        adapter.endRecording()
        XCTAssertFalse(adapter.acquirePlayback(), "recording lease still held during the 0.45s tail")
        scheduled.runLast()
        XCTAssertTrue(adapter.acquirePlayback())
        XCTAssertEqual(coordinator.appliedPolicy, .standalonePlayback)
        XCTAssertEqual(session.categoryCalls.last?.category, .playback)
        adapter.releasePlayback()
        XCTAssertNil(coordinator.appliedPolicy)
    }

    func testAdapterResetAfterMediaServicesResetClearsLeasesAndDoesNotDeactivateOldSession() throws {
        let (coordinator, session) = makeCoordinator()
        let (adapter, scheduled) = makeAdapter(coordinator: coordinator, session: session)

        try adapter.beginRecording()
        adapter.endRecording()
        XCTAssertEqual(scheduled.entries.count, 1)
        session.resetRecordings()

        adapter.resetAfterMediaServicesReset()

        XCTAssertNil(coordinator.appliedPolicy)
        XCTAssertFalse(coordinator.hasRecordingOwner)
        XCTAssertEqual(session.deactivationCount, 0, "reset must not call setActive(false)")
        // The pending 0.45s closure must be cancelled (no release/setActive).
        scheduled.runAll()
        XCTAssertEqual(session.deactivationCount, 0)

        // Can acquire again after reset.
        let lease = try coordinator.acquire(.conversationCapture)
        XCTAssertEqual(coordinator.appliedPolicy, .conversation)
        XCTAssertEqual(session.categoryCalls.last?.category, .playAndRecord)
        coordinator.release(lease)
    }

    // MARK: - try? failure must not continue

    func testRichAudioPlaybackRefusesToPlayWhileRecordingHoldsSession() throws {
        let (coordinator, _) = makeCoordinator()
        RichAudioPlayer.endPlayback()
        let recording = try coordinator.acquire(.recordingCapture, configuration: recordingConfig)

        XCTAssertFalse(RichAudioPlayer.preparePlayback(coordinator: coordinator))
        XCTAssertNil(RichAudioPlayer.shared.playing)
        XCTAssertEqual(coordinator.appliedPolicy, .recordingCapture(recordingConfig))
        XCTAssertThrowsError(try coordinator.acquire(.mediaPlayback)) { error in
            XCTAssertEqual(error as? VoiceAudioSessionError, .recordingInProgress)
        }
        coordinator.release(recording)

        XCTAssertTrue(RichAudioPlayer.preparePlayback(coordinator: coordinator))
        XCTAssertEqual(coordinator.appliedPolicy, .mediaPlayback)
        RichAudioPlayer.endPlayback()
        XCTAssertNil(coordinator.appliedPolicy)
    }

    func testHermesRingtonePreviewDoesNotPlayWhileRecordingHoldsSession() throws {
        let (coordinator, _) = makeCoordinator()
        let recording = try coordinator.acquire(.recordingCapture, configuration: recordingConfig)
        let root = try makeTempDirectory()
        let toneURL = root.appendingPathComponent("tone.wav")
        try SynthesizedTone.wav(notes: [(440, 0.2)]).write(to: toneURL)
        let preview = HermesRingtonePreview(
            coordinator: coordinator,
            center: NotificationCenter(),
            isPhoneCallInProgress: { false }
        )

        preview.play(toneURL, voiceInUse: false)

        XCTAssertFalse(preview.isPlaying, "a refused recording/playback session must not play the preview")
        XCTAssertEqual(coordinator.appliedPolicy, .recordingCapture(recordingConfig))
        // The preview took no lease of its own: releasing recording leaves nothing held.
        coordinator.release(recording)
        XCTAssertNil(coordinator.appliedPolicy)
        preview.stop()
    }

    func testFailedRecordingReconfigureReleasesExistingLease() throws {
        let (coordinator, session) = makeCoordinator()
        let (adapter, _) = makeAdapter(coordinator: coordinator, session: session)

        try adapter.beginRecording()
        XCTAssertTrue(coordinator.hasRecordingOwner)
        XCTAssertEqual(coordinator.appliedPolicy, .recordingCapture(recordingConfig))

        // A different preference changes the recording configuration; make the
        // session reject the reconfigure so it throws while the old lease is owned.
        adapter.preferHeadsetInput = false
        session.categoryError = FakeCategoryError()
        XCTAssertThrowsError(try adapter.beginRecording())

        XCTAssertFalse(adapter.isRecordingActive)
        XCTAssertFalse(coordinator.hasRecordingOwner, "catch must release the existing owned lease")
        XCTAssertNil(coordinator.appliedPolicy)
        // A later acquire is not permanently refused with audioBusy.
        session.categoryError = nil
        let lease = try coordinator.acquire(.recordingCapture, configuration: recordingConfig)
        XCTAssertTrue(coordinator.hasRecordingOwner)
        coordinator.release(lease)
    }

    func testInlineAudioClipNeverPlaysWhenPlaybackLeaseIsRefused() async throws {
        let (coordinator, _) = makeCoordinator()
        let recording = try coordinator.acquire(.recordingCapture, configuration: recordingConfig)
        let clip = ChatAudioClipPlayer(coordinator: coordinator)
        let wav = SynthesizedTone.wav(notes: [(440, 0.05)])

        clip.toggle(id: "clip-1", filename: "clip.wav", loadResult: { .loaded(wav) })
        for _ in 0..<60 {
            if clip.clip?.phase != .loading { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        // The clip may fail to construct a player in a headless test host,
        // but it must never enter .playing while recording owns the session.
        XCTAssertNotEqual(clip.clip?.phase, .playing)
        XCTAssertEqual(coordinator.appliedPolicy, .recordingCapture(recordingConfig))
        clip.stop()
        coordinator.release(recording)
    }

    // MARK: - Upload queue: transient/auth failures keep pending

    func test401KeepsPendingMarksNeedsLoginAndResumesAfterLogin() throws {
        let root = try makeTempDirectory()
        let transport = FakeUploadTransport()
        let box = CredentialsBox(UploadCredentials(baseURL: URL(string: "https://hermes.example")!, sessionToken: "old-token"))
        let uploader = makeUploader(transport: transport, credentials: box, root: root)
        let audioURL = makeAudioFile(named: "id401.m4a", in: root)
        _ = audioURL

        uploader.submit(localId: "id401", fileName: "id401.m4a", meta: makeMeta(localId: "id401"))
        uploader.waitUntilIdleForTesting()

        XCTAssertEqual(transport.started.count, 1)
        let first = transport.started[0]
        XCTAssertEqual(first.request.url?.path, "/api/plugins/recorderbean/v1/recordings")
        XCTAssertEqual(first.request.value(forHTTPHeaderField: "X-Hermes-Session-Token"), "old-token")
        XCTAssertNil(first.request.value(forHTTPHeaderField: "Authorization"), "must not send a receiver bearer token")
        XCTAssertEqual(first.request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary="), true)
        let bodyData = try Data(contentsOf: first.bodyURL)
        XCTAssertEqual(first.request.value(forHTTPHeaderField: "Content-Length"), String(bodyData.count))
        let bodyString = String(decoding: bodyData, as: UTF8.self)
        XCTAssertTrue(bodyString.contains("name=\"file\"; filename=\"id401.m4a\""))
        XCTAssertTrue(bodyString.contains("name=\"meta\""))
        XCTAssertTrue(bodyString.contains("\"localId\":\"id401\""))

        transport.finish(first.taskIdentifier, status: 401, body: Data())
        uploader.waitUntilIdleForTesting()

        XCTAssertTrue(uploader.pendingLocalIds().contains("id401"), "401 must keep local audio and pending task")
        XCTAssertEqual(uploader.pendingSnapshot(localId: "id401")?.state, .needsLogin)
        let outcomes = uploader.drainOutcomes()
        XCTAssertEqual(outcomes.last?.kind, .needsLogin)
        XCTAssertEqual(outcomes.last?.statusCode, 401)
        XCTAssertTrue(transport.started.count == 1, "needs-login tasks pause automatic retries")

        // Token rotation / sign-in: queue resumes with the new token.
        box.credentials = UploadCredentials(baseURL: URL(string: "https://hermes.example")!, sessionToken: "new-token")
        uploader.resumePending(credentials: { box.credentials })
        uploader.waitUntilIdleForTesting()

        XCTAssertEqual(transport.started.count, 2)
        XCTAssertEqual(transport.started[1].request.value(forHTTPHeaderField: "X-Hermes-Session-Token"), "new-token")
        transport.finish(transport.started[1].taskIdentifier, status: 201, body: Data(#"{"id":"srv-401","status":"received"}"#.utf8))
        uploader.waitUntilIdleForTesting()

        XCTAssertFalse(uploader.pendingLocalIds().contains("id401"))
        let final = uploader.drainOutcomes()
        XCTAssertEqual(final.last?.kind, .uploaded)
        XCTAssertEqual(final.last?.serverId, "srv-401")
        XCTAssertTrue(FileManager.default.fileExists(atPath: audioURL.path))
    }

    func test403KeepsPendingAsNeedsLogin() throws {
        let root = try makeTempDirectory()
        let transport = FakeUploadTransport()
        let box = CredentialsBox(UploadCredentials(baseURL: URL(string: "https://hermes.example")!, sessionToken: "token"))
        let uploader = makeUploader(transport: transport, credentials: box, root: root)
        makeAudioFile(named: "id403.m4a", in: root)

        uploader.submit(localId: "id403", fileName: "id403.m4a", meta: makeMeta(localId: "id403"))
        uploader.waitUntilIdleForTesting()
        transport.finish(transport.started[0].taskIdentifier, status: 403, body: Data())
        uploader.waitUntilIdleForTesting()

        XCTAssertTrue(uploader.pendingLocalIds().contains("id403"))
        XCTAssertEqual(uploader.pendingSnapshot(localId: "id403")?.state, .needsLogin)
        XCTAssertEqual(uploader.drainOutcomes().last?.kind, .needsLogin)
    }

    func testNoSessionKeepsPendingAndResumes() throws {
        let root = try makeTempDirectory()
        let transport = FakeUploadTransport()
        let box = CredentialsBox(nil)
        let uploader = makeUploader(transport: transport, credentials: box, root: root)
        makeAudioFile(named: "idnosession.m4a", in: root)

        uploader.submit(localId: "idnosession", fileName: "idnosession.m4a", meta: makeMeta(localId: "idnosession"))
        uploader.waitUntilIdleForTesting()

        XCTAssertTrue(transport.started.isEmpty, "no request without a session")
        XCTAssertTrue(uploader.pendingLocalIds().contains("idnosession"))
        XCTAssertEqual(uploader.pendingSnapshot(localId: "idnosession")?.state, .needsLogin)
        XCTAssertEqual(uploader.drainOutcomes().last?.kind, .needsLogin)

        box.credentials = UploadCredentials(baseURL: URL(string: "https://hermes.example")!, sessionToken: "token")
        uploader.resumePending(credentials: { box.credentials })
        uploader.waitUntilIdleForTesting()
        XCTAssertEqual(transport.started.count, 1)
        transport.finish(transport.started[0].taskIdentifier, status: 201, body: Data(#"{"id":"srv-no","status":"received"}"#.utf8))
        uploader.waitUntilIdleForTesting()
        XCTAssertTrue(uploader.pendingLocalIds().isEmpty)
    }

    func testTransientNetworkAnd5xxNeverDropPendingEvenAfterMaxAttempts() throws {
        let root = try makeTempDirectory()
        let transport = FakeUploadTransport()
        let box = CredentialsBox(UploadCredentials(baseURL: URL(string: "https://hermes.example")!, sessionToken: "token"))
        let clock = ManualClock()
        let schedules = UploadScheduledClosures()
        let uploader = makeUploader(transport: transport, credentials: box, root: root, clock: clock, schedules: schedules)
        makeAudioFile(named: "idnet.m4a", in: root)

        uploader.submit(localId: "idnet", fileName: "idnet.m4a", meta: makeMeta(localId: "idnet"))
        uploader.waitUntilIdleForTesting()

        // 8 consecutive network errors: well past the old maxAttempts = 6.
        for attempt in 1...8 {
            let started = transport.lastStarted(for: "idnet")
            XCTAssertNotNil(started)
            transport.finish(started!.taskIdentifier, error: URLError(.notConnectedToInternet))
            uploader.waitUntilIdleForTesting()

            XCTAssertTrue(uploader.pendingLocalIds().contains("idnet"), "network error must never remove pending (attempt \(attempt))")
            XCTAssertEqual(uploader.pendingSnapshot(localId: "idnet")?.state, .retrying)
            XCTAssertEqual(schedules.entries.count, 1, "a capped-backoff retry is scheduled")
            let delay = schedules.entries[0].delay
            XCTAssertLessThanOrEqual(delay, BackgroundUploader.maxBackoff)
            if attempt >= BackgroundUploader.maxAttempts {
                XCTAssertEqual(delay, BackgroundUploader.maxBackoff, accuracy: 0.001, "backoff stays capped, never drops the task")
            }
            let outcome = uploader.drainOutcomes().last
            XCTAssertEqual(outcome?.kind, .transient)
            clock.advance(by: delay + 0.1)
            schedules.runNext()
            uploader.waitUntilIdleForTesting()
        }

        // Proxy unavailable (502/503/504) is also transient and stays pending.
        for status in [502, 503, 504] {
            let started = transport.lastStarted(for: "idnet")
            XCTAssertNotNil(started)
            transport.finish(started!.taskIdentifier, status: status, body: Data())
            uploader.waitUntilIdleForTesting()
            XCTAssertTrue(uploader.pendingLocalIds().contains("idnet"))
            let outcome = uploader.drainOutcomes().last
            XCTAssertEqual(outcome?.kind, .transient)
            XCTAssertEqual(outcome?.proxyUnavailable, true)
            XCTAssertEqual(schedules.entries.count, 1)
            clock.advance(by: schedules.entries[0].delay + 0.1)
            schedules.runNext()
            uploader.waitUntilIdleForTesting()
        }

        // A subsequent 500 also stays pending; then success empties the queue.
        let started500 = transport.lastStarted(for: "idnet")!
        transport.finish(started500.taskIdentifier, status: 500, body: Data())
        uploader.waitUntilIdleForTesting()
        XCTAssertTrue(uploader.pendingLocalIds().contains("idnet"))
        XCTAssertEqual(uploader.drainOutcomes().last?.kind, .transient)
        clock.advance(by: schedules.entries[0].delay + 0.1)
        schedules.runNext()
        uploader.waitUntilIdleForTesting()

        let final = transport.lastStarted(for: "idnet")!
        transport.finish(final.taskIdentifier, status: 201, body: Data(#"{"id":"srv-net","status":"received"}"#.utf8))
        uploader.waitUntilIdleForTesting()
        XCTAssertFalse(uploader.pendingLocalIds().contains("idnet"))
        XCTAssertEqual(uploader.drainOutcomes().last?.kind, .uploaded)
    }

    func testPermanentErrors400413415MarkFailedAndKeepLocalAudio() throws {
        for status in [400, 413, 415] {
            let root = try makeTempDirectory()
            let transport = FakeUploadTransport()
            let box = CredentialsBox(UploadCredentials(baseURL: URL(string: "https://hermes.example")!, sessionToken: "token"))
            let uploader = makeUploader(transport: transport, credentials: box, root: root)
            let localId = "id\(status)"
            let audioURL = makeAudioFile(named: "\(localId).m4a", in: root)

            uploader.submit(localId: localId, fileName: "\(localId).m4a", meta: makeMeta(localId: localId))
            uploader.waitUntilIdleForTesting()
            transport.finish(transport.started[0].taskIdentifier, status: status, body: Data(#"{"detail":"bad request"}"#.utf8))
            uploader.waitUntilIdleForTesting()

            XCTAssertFalse(uploader.pendingLocalIds().contains(localId), "permanent \(status) leaves the upload queue")
            let outcome = uploader.drainOutcomes().last
            XCTAssertEqual(outcome?.kind, .permanent)
            XCTAssertEqual(outcome?.statusCode, status)
            XCTAssertTrue(FileManager.default.fileExists(atPath: audioURL.path), "local audio must survive a permanent error")
        }
    }

    // MARK: - Store: index/status transitions + local audio preservation

    func testStore401PausesAndResumesAfterLoginThenUploads() async throws {
        let root = try makeTempDirectory()
        let transport = FakeUploadTransport()
        let box = CredentialsBox(UploadCredentials(baseURL: URL(string: "https://hermes.example")!, sessionToken: "old-token"))
        let uploader = makeUploader(transport: transport, credentials: box, root: root)
        let store = RecordingStore(
            documents: root,
            uploader: uploader,
            credentials: { box.credentials },
            configureUploaderCallback: false
        )
        let localId = UUID()
        let fileURL = store.newFileURL(for: localId)
        try Data(repeating: 0x11, count: 4096).write(to: fileURL)
        store.upsertFinished(
            FinishedRecording(localId: localId, fileURL: fileURL, recordedAt: Date(), duration: 10),
            interrupted: false
        )
        XCTAssertEqual(store.pendingCount, 1)
        store.enqueueUpload(localId: localId)
        uploader.waitUntilIdleForTesting()

        transport.finish(transport.started[0].taskIdentifier, status: 401, body: Data())
        uploader.waitUntilIdleForTesting()
        store.applyPendingOutcomes()

        XCTAssertEqual(store.recordings.first?.status, .needsLogin)
        XCTAssertEqual(store.pendingCount, 1)
        XCTAssertTrue(store.hasLocalAudio(store.recordings[0]))
        XCTAssertTrue(uploader.pendingLocalIds().contains(localId.uuidString.lowercased()))

        // Rotate token and refresh: queue resumes with the new token.
        box.credentials = UploadCredentials(baseURL: URL(string: "https://hermes.example")!, sessionToken: "new-token")
        store.refreshPending()
        uploader.waitUntilIdleForTesting()
        XCTAssertEqual(transport.started.count, 2)
        XCTAssertEqual(transport.started[1].request.value(forHTTPHeaderField: "X-Hermes-Session-Token"), "new-token")
        transport.finish(transport.started[1].taskIdentifier, status: 201, body: Data(#"{"id":"srv-store","status":"received"}"#.utf8))
        uploader.waitUntilIdleForTesting()
        store.applyPendingOutcomes()

        XCTAssertEqual(store.recordings.first?.status, .uploaded)
        XCTAssertEqual(store.recordings.first?.serverId, "srv-store")
        XCTAssertEqual(store.pendingCount, 0)
        XCTAssertTrue(store.hasLocalAudio(store.recordings[0]), "Phase 0 keeps local audio")
    }

    func testStorePermanentErrorMarksFailedButKeepsLocalAudio() throws {
        let root = try makeTempDirectory()
        let transport = FakeUploadTransport()
        let box = CredentialsBox(UploadCredentials(baseURL: URL(string: "https://hermes.example")!, sessionToken: "token"))
        let uploader = makeUploader(transport: transport, credentials: box, root: root)
        let store = RecordingStore(
            documents: root,
            uploader: uploader,
            credentials: { box.credentials },
            configureUploaderCallback: false
        )
        let localId = UUID()
        let fileURL = store.newFileURL(for: localId)
        try Data(repeating: 0x22, count: 4096).write(to: fileURL)
        store.upsertFinished(
            FinishedRecording(localId: localId, fileURL: fileURL, recordedAt: Date(), duration: 10),
            interrupted: false
        )
        store.enqueueUpload(localId: localId)
        uploader.waitUntilIdleForTesting()
        transport.finish(transport.started[0].taskIdentifier, status: 413, body: Data())
        uploader.waitUntilIdleForTesting()
        store.applyPendingOutcomes()

        XCTAssertEqual(store.recordings.first?.status, .failed)
        XCTAssertTrue(store.recordings.first?.lastError?.contains("413") ?? false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path), "permanent error must not delete local audio")
        XCTAssertFalse(uploader.pendingLocalIds().contains(localId.uuidString.lowercased()))
        XCTAssertEqual(store.pendingCount, 1, "failed local recording is still shown as pending handling")
    }

    // MARK: - Controller: CallKit sync stop / start conflict

    func testControllerCallKitInterruptionStopsRecordingSynchronouslyAndSaves() async throws {
        let (coordinator, session) = makeCoordinator()
        let (adapter, scheduled) = makeAdapter(coordinator: coordinator, session: session)
        let root = try makeTempDirectory()
        let transport = FakeUploadTransport()
        let box = CredentialsBox(nil)
        let uploader = makeUploader(transport: transport, credentials: box, root: root)
        let store = RecordingStore(
            documents: root,
            uploader: uploader,
            credentials: { box.credentials },
            configureUploaderCallback: false
        )
        let recorder = RBAudioRecorder(
            sessionManager: adapter,
            chime: RBNoOpRecordingChime(),
            sleep: { _ in },
            makeRecorder: { url, _ in
                try? Data(repeating: 0x33, count: 4096).write(to: url)
                return FakeRecorderBackend(url: url)
            }
        )
        let controller = RBRecordingController(
            coordinator: coordinator,
            sessionManager: adapter,
            recorder: recorder,
            store: store,
            credentialProvider: { box.credentials },
            healthProbe: { _ in .notSignedIn },
            permissionProvider: { true }
        )

        try await controller.start()
        XCTAssertEqual(controller.phase, .recording(elapsed: 0))
        XCTAssertTrue(coordinator.hasRecordingOwner)
        XCTAssertEqual(coordinator.appliedPolicy, .recordingCapture(recordingConfig))

        // CallKit start (HermesNativeCalls.swift calls configureForIncomingCall()) must stop and save synchronously.
        coordinator.configureForIncomingCall()

        XCTAssertEqual(controller.phase, .idle)
        XCTAssertFalse(coordinator.hasRecordingOwner)
        XCTAssertTrue(coordinator.isInNativeCall)
        XCTAssertEqual(session.categoryCalls.last?.mode, .voiceChat)
        XCTAssertFalse(session.categoryCalls.last?.options.contains(.defaultToSpeaker) ?? true)
        XCTAssertEqual(store.recordings.count, 1)
        XCTAssertEqual(store.recordings.first?.interrupted, true)
        XCTAssertTrue(store.hasLocalAudio(store.recordings[0]))
        XCTAssertEqual(controller.alertMessage, RBRecordingLocalization.incomingCallInterrupted)
        // Pending 0.45s release timer was cancelled; no deactivation of the CallKit session.
        scheduled.runAll()
        XCTAssertEqual(session.deactivationCount, 0)
        // No automatic re-record.
        XCTAssertFalse(recorder.isRecording)
        XCTAssertEqual(store.recordings.count, 1)
        // No session configured: the saved local recording waits for login, never lost.
        uploader.waitUntilIdleForTesting()
        store.applyPendingOutcomes()
        XCTAssertEqual(store.recordings.first?.status, .needsLogin)
        XCTAssertTrue(store.hasLocalAudio(store.recordings[0]))

        coordinator.nativeCallEnded()
    }

    func testControllerStartRejectedWhilePlaybackLeaseHeld() async throws {
        let (coordinator, session) = makeCoordinator()
        let (adapter, _) = makeAdapter(coordinator: coordinator, session: session)
        let root = try makeTempDirectory()
        let transport = FakeUploadTransport()
        let box = CredentialsBox(nil)
        let uploader = makeUploader(transport: transport, credentials: box, root: root)
        let store = RecordingStore(documents: root, uploader: uploader, credentials: { box.credentials }, configureUploaderCallback: false)
        let recorder = RBAudioRecorder(sessionManager: adapter, chime: RBNoOpRecordingChime(), sleep: { _ in })
        let controller = RBRecordingController(
            coordinator: coordinator,
            sessionManager: adapter,
            recorder: recorder,
            store: store,
            credentialProvider: { box.credentials },
            healthProbe: { _ in .notSignedIn },
            permissionProvider: { true }
        )
        let playback = try coordinator.acquire(.standalonePlayback)

        do {
            try await controller.start()
            XCTFail("starting a recording while playback holds the session must be refused")
        } catch {
            XCTAssertEqual(error as? VoiceAudioSessionError, .audioBusy)
        }
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertTrue(store.recordings.isEmpty)
        XCTAssertEqual(coordinator.appliedPolicy, .standalonePlayback)
        coordinator.release(playback)
    }

    // MARK: - API / credentials / URL / bridge

    func testPluginURLUsesHermesProxyPrefixAndRejectsTraversal() throws {
        let base = URL(string: "https://hermes.51jhow.com")!
        let url = try RecordingAPI.pluginURL(baseURL: base, path: "recordings")
        XCTAssertEqual(url.absoluteString, "https://hermes.51jhow.com/api/plugins/recorderbean/v1/recordings")
        XCTAssertThrowsError(try RecordingAPI.pluginURL(baseURL: base, path: "../api/v1/recordings"))
        XCTAssertThrowsError(try RecordingAPI.pluginURL(baseURL: base, path: "/api/v1/recordings"))
        XCTAssertThrowsError(try RecordingAPI.pluginURL(baseURL: base, path: "https://evil.example/x"))
    }

    func testHealthSemanticsClassifyStatuses() {
        XCTAssertEqual(RecordingAPI.classifyFailure(status: 401), .needsLogin)
        XCTAssertEqual(RecordingAPI.classifyFailure(status: 403), .needsLogin)
        XCTAssertEqual(RecordingAPI.classifyFailure(status: 408), .transient)
        XCTAssertEqual(RecordingAPI.classifyFailure(status: 429), .transient)
        XCTAssertEqual(RecordingAPI.classifyFailure(status: 500), .transient)
        XCTAssertEqual(RecordingAPI.classifyFailure(status: 502), .transient)
        XCTAssertEqual(RecordingAPI.classifyFailure(status: 503), .transient)
        XCTAssertEqual(RecordingAPI.classifyFailure(status: 504), .transient)
        XCTAssertEqual(RecordingAPI.classifyFailure(status: 400), .permanent)
        XCTAssertEqual(RecordingAPI.classifyFailure(status: 413), .permanent)
        XCTAssertEqual(RecordingAPI.classifyFailure(status: 415), .permanent)
        XCTAssertTrue(RecordingAPI.isProxyUnavailable(status: 502))
        XCTAssertFalse(RecordingAPI.isProxyUnavailable(status: 500))
    }

    func testCredentialStoreUsesInjectedKeychainAndBaseURL() {
        let originalTokenStore = RBRecordingCredentialStore.tokenStore
        let originalResolver = RBRecordingCredentialStore.baseURLResolver
        let originalDashboardResolver = RBRecordingCredentialStore.dashboardResolver
        defer {
            RBRecordingCredentialStore.tokenStore = originalTokenStore
            RBRecordingCredentialStore.baseURLResolver = originalResolver
            RBRecordingCredentialStore.dashboardResolver = originalDashboardResolver
        }
        let store = RBRecordingInMemoryTokenStore()
        RBRecordingCredentialStore.tokenStore = store
        RBRecordingCredentialStore.baseURLResolver = { URL(string: "https://hermes.51jhow.com") }
        RBRecordingCredentialStore.dashboardResolver = { nil }
        RBRecordingCredentialStore.clearSavedBaseURL()

        XCTAssertNil(RBRecordingCredentialStore.loadUploadCredentials())
        XCTAssertTrue(RBRecordingCredentialStore.saveDeploymentSessionToken(" deploy-token "))
        XCTAssertEqual(store.load(), "deploy-token")
        let credentials = RBRecordingCredentialStore.loadUploadCredentials()
        XCTAssertEqual(credentials?.baseURL.absoluteString, "https://hermes.51jhow.com")
        XCTAssertEqual(credentials?.sessionToken, "deploy-token")
        RBRecordingCredentialStore.clearDeploymentSessionToken()
        XCTAssertNil(RBRecordingCredentialStore.loadUploadCredentials())
    }

    func testSaveConnectionPersistsAndEmptyTokenKeepsSameHost() {
        let originalTokenStore = RBRecordingCredentialStore.tokenStore
        let originalDashboardResolver = RBRecordingCredentialStore.dashboardResolver
        defer {
            RBRecordingCredentialStore.tokenStore = originalTokenStore
            RBRecordingCredentialStore.dashboardResolver = originalDashboardResolver
            RBRecordingCredentialStore.clearDeploymentSessionToken()
            RBRecordingCredentialStore.clearSavedBaseURL()
        }
        let store = RBRecordingInMemoryTokenStore()
        RBRecordingCredentialStore.tokenStore = store
        RBRecordingCredentialStore.dashboardResolver = { nil }
        RBRecordingCredentialStore.clearDeploymentSessionToken()
        RBRecordingCredentialStore.clearSavedBaseURL()

        XCTAssertTrue(RBRecordingCredentialStore.saveConnection(baseURL: "hermes.51jhow.com", sessionToken: " deploy-token "))
        XCTAssertEqual(store.load(), "deploy-token")
        XCTAssertTrue(RBRecordingCredentialStore.hasStoredSessionToken())
        XCTAssertEqual(RBRecordingCredentialStore.savedConnectionURLString(), "https://hermes.51jhow.com")

        // 留空 token + 同 host 地址：沿用已保存 token
        XCTAssertTrue(RBRecordingCredentialStore.saveConnection(baseURL: "https://hermes.51jhow.com/", sessionToken: ""))
        XCTAssertEqual(store.load(), "deploy-token")

        // 换 host 且 token 留空：拒绝，避免旧 token 配错服务器
        XCTAssertFalse(RBRecordingCredentialStore.saveConnection(baseURL: "https://other.example", sessionToken: ""))
        XCTAssertEqual(store.load(), "deploy-token")
        XCTAssertEqual(RBRecordingCredentialStore.savedConnectionURLString(), "https://hermes.51jhow.com")
    }

    func testLibraryRecordingDecodesServerListAndFormats() throws {
        let json = """
        {"ok":true,"items":[{"id":"72a25d92-e28b-4cdb-932a-30aa9e260b02","title":"测试标题","status":"summarized","recordedAt":"2026-12-16T16:54:40+08:00","durationMs":12780,"category":"其他","summary":"一句话概括","tags":["工作"],"hasNote":true},{"id":"rec-2","status":"transcribing","durationSeconds":3.5}]}
        """
        let decoded = try JSONDecoder().decode(RBRecordingListResponse.self, from: Data(json.utf8))
        let items = try XCTUnwrap(decoded.items)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].displayTitle, "测试标题")
        XCTAssertEqual(items[0].durationText, "00:12")
        XCTAssertEqual(items[0].statusName, "已整理")
        XCTAssertFalse(items[0].isProcessing)
        XCTAssertEqual(items[0].durationText, "00:12")
        XCTAssertEqual(items[1].displayTitle, "未命名录音")
        XCTAssertEqual(items[1].durationText, "00:03")
        XCTAssertTrue(items[1].isProcessing)
    }

    func testBackgroundBridgeRecognizesRecordingUploadIdentifier() {
        var wrongCalled = false
        XCTAssertFalse(RBRecordingBackgroundBridge.handleEventsForBackgroundURLSession(identifier: "com.example.other") {
            wrongCalled = true
        })
        XCTAssertFalse(wrongCalled, "another session's completion handler must be left to its owner")
        XCTAssertEqual(BackgroundUploader.sessionIdentifier, "com.liuaj.conduit.recording-upload")
        // Matching identifier is claimed; the shared uploader stores the handler.
        var called = false
        XCTAssertTrue(RBRecordingBackgroundBridge.handleEventsForBackgroundURLSession(
            identifier: BackgroundUploader.sessionIdentifier
        ) {
            called = true
        })
        _ = called
    }
}

// MARK: - Test doubles

private struct FakeCategoryError: Error {}

@MainActor
private final class RBTestVoiceSession: VoiceAudioSessionControlling, RBAudioSessionControlling {
    var isOtherAudioPlaying = false
    var isOutputOnBuiltInSpeaker = false
    var isOutputOnBuiltInReceiver = false
    var availableInputs: [AVAudioSessionPortDescription]?
    var preferredInput: AVAudioSessionPortDescription?
    var currentRoute: AVAudioSessionRouteDescription { AVAudioSession.sharedInstance().currentRoute }
    var preferredInputCalls: [String?] = []

    struct CategoryCall: Equatable {
        let category: AVAudioSession.Category
        let mode: AVAudioSession.Mode
        let options: AVAudioSession.CategoryOptions
    }

    private(set) var categoryCalls: [CategoryCall] = []
    private(set) var activationCalls: [(active: Bool, options: AVAudioSession.SetActiveOptions)] = []
    var categoryError: Error?
    var activateError: Error?

    var activationCount: Int { activationCalls.filter { $0.active }.count }
    var deactivationCount: Int { activationCalls.filter { !$0.active }.count }

    func resetRecordings() {
        categoryCalls.removeAll()
        activationCalls.removeAll()
    }

    func setCategory(
        _ category: AVAudioSession.Category,
        mode: AVAudioSession.Mode,
        options: AVAudioSession.CategoryOptions
    ) throws {
        if let categoryError { throw categoryError }
        categoryCalls.append(CategoryCall(category: category, mode: mode, options: options))
    }

    func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws {
        if active, let activateError { throw activateError }
        activationCalls.append((active, options))
    }

    func isConfigured(as configuration: VoiceAudioSessionConfiguration) -> Bool {
        guard let last = categoryCalls.last else { return false }
        return last.category == configuration.category
            && last.mode == configuration.mode
            && last.options.isSuperset(of: configuration.options)
            && last.options.contains(.defaultToSpeaker) == configuration.options.contains(.defaultToSpeaker)
    }

    func overrideOutputToSpeaker() throws {
        isOutputOnBuiltInSpeaker = true
    }

    func clearOutputOverride() throws {
        isOutputOnBuiltInSpeaker = false
    }

    func setPreferredInput(_ port: AVAudioSessionPortDescription?) throws {
        preferredInputCalls.append(port?.uid)
        preferredInput = port
    }
}

@MainActor
private final class RBScheduledClosures {
    private(set) var entries: [(delay: TimeInterval, body: @MainActor () -> Void)] = []

    func record(delay: TimeInterval, body: @escaping @MainActor () -> Void) {
        entries.append((delay, body))
    }

    func runNext() {
        guard !entries.isEmpty else { return }
        let entry = entries.removeFirst()
        entry.body()
    }

    func runLast() {
        guard let entry = entries.popLast() else { return }
        entry.body()
    }

    func runAll() {
        let all = entries
        entries.removeAll()
        for entry in all { entry.body() }
    }
}

@MainActor
private final class FakeRecorderBackend: RBAudioRecordingBackend {
    var isMeteringEnabled = false
    var currentTime: TimeInterval = 1.5
    let url: URL

    init(url: URL) { self.url = url }

    func prepareToRecord() -> Bool { true }
    func record() -> Bool { true }
    func pause() {}
    func stop() {}
    func updateMeters() {}
    func averagePower(forChannel channelNumber: Int) -> Float { -30 }
}

private final class UploadScheduledClosures: @unchecked Sendable {
    struct Entry {
        let delay: TimeInterval
        let body: () -> Void
    }

    private let lock = NSLock()
    private var stored: [Entry] = []

    var entries: [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func record(delay: TimeInterval, body: @escaping () -> Void) {
        lock.lock()
        stored.append(Entry(delay: delay, body: body))
        lock.unlock()
    }

    func runNext() {
        lock.lock()
        let entry = stored.isEmpty ? nil : stored.removeFirst()
        lock.unlock()
        entry?.body()
    }

    func runAll() {
        lock.lock()
        let all = stored
        stored.removeAll()
        lock.unlock()
        for entry in all { entry.body() }
    }
}

private final class CredentialsBox {
    var credentials: UploadCredentials?
    init(_ credentials: UploadCredentials?) { self.credentials = credentials }
}

private final class ManualClock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(by interval: TimeInterval) { now = now.addingTimeInterval(interval) }
}

private final class FakeUploadTransport: RBUploadTransport {
    struct Started {
        let taskIdentifier: Int
        let localId: String
        let request: URLRequest
        let bodyURL: URL
    }

    var onTaskEvent: ((RBUploadTaskEvent) -> Void)?
    var onBackgroundEventsFinished: (() -> Void)?
    private(set) var started: [Started] = []
    private(set) var cancelled: [Int] = []
    private var alive: [String: Int] = [:]
    private var nextIdentifier = 1
    private var localIdsByIdentifier: [Int: String] = [:]

    func resumeSession() {}

    func startUpload(_ request: URLRequest, bodyFileURL: URL, localId: String) -> Int {
        let identifier = nextIdentifier
        nextIdentifier += 1
        started.append(Started(taskIdentifier: identifier, localId: localId, request: request, bodyURL: bodyFileURL))
        alive[localId] = identifier
        localIdsByIdentifier[identifier] = localId
        return identifier
    }

    func cancelUpload(taskIdentifier: Int) {
        cancelled.append(taskIdentifier)
        if let localId = localIdsByIdentifier[taskIdentifier], alive[localId] == taskIdentifier {
            alive.removeValue(forKey: localId)
        }
    }

    func currentTasks(completion: @escaping ([String: Int]) -> Void) {
        completion(alive)
    }

    func finish(_ taskIdentifier: Int, status: Int, body: Data) {
        let response = HTTPURLResponse(
            url: URL(string: "https://hermes.example/api/plugins/recorderbean/v1/recordings")!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: nil
        )!
        finish(taskIdentifier, response: response, data: body, error: nil)
    }

    func finish(_ taskIdentifier: Int, error: Error) {
        finish(taskIdentifier, response: nil, data: Data(), error: error)
    }

    private func finish(_ taskIdentifier: Int, response: HTTPURLResponse?, data: Data, error: Error?) {
        let localId = localIdsByIdentifier[taskIdentifier]
        if let localId, alive[localId] == taskIdentifier { alive.removeValue(forKey: localId) }
        onTaskEvent?(RBUploadTaskEvent(
            taskIdentifier: taskIdentifier,
            localId: localId,
            response: response,
            data: data,
            error: error
        ))
    }

    func lastStarted(for localId: String) -> Started? {
        started.last { $0.localId == localId }
    }
}
