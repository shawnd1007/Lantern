import XCTest
import CoreGraphics
@testable import NuvioTV

@MainActor
private final class ReplacementDetectionTestEngine: PlaybackEngineControlling {
    var onPlaybackSuspended: ((Int64, Int64) -> Void)?
    var onFirstFrameReady: (() -> Void)?
    let audioTracks: [PlaybackTrackInfo] = []
    let subtitleTracks: [PlaybackTrackInfo] = []
    var isPlayerLoading = false
    var isPlayerPlaying = false
    var isTransportPlaying = false
    var isPlayerEnded = false
    var isAtEndOfFile = false
    var hasCoherentTimeSample = false
    var hasFirstFrameReadyForDisplay = false
    var durationMs: Int64 = 0
    var positionMs: Int64 = 0
    var bufferedMs: Int64 = 0
    var currentSpeed: Float = 1
    var currentErrorMessage = ""
    var videoFrameSize = CGSize.zero
    var playbackDebugInfo = PlaybackDebugInfo(player: "Test")
    var loadingStepMessage: String?
    var supportsAudioProcessing = false

    func loadFile(_ urlString: String) {}
    func playPlayback() {}
    func pausePlayback() {}
    func seekToMs(_ ms: Int64) {}
    func seekToMs(_ ms: Int64, exact: Bool) {}
    func setSpeed(_ speed: Float) {}
    func setAspectMode(_ mode: PlayerAspectMode) {}
    func setSubtitleDelay(_ seconds: Double) {}
    func setAudioDelay(_ seconds: Double) {}
    func setAudioVolumeGain(dB: Double) {}
    func setAudioProcessing(dialogue: EnhanceDialogueMode, reduceLoud: Bool) {}
    func selectAudio(_ trackId: Int) {}
    func selectSubtitle(_ trackId: Int) {}
    func addSubtitle(_ subtitle: NuvioSubtitle, select: Bool) {}
    func addAudioUrl(_ url: String) {}
    func applySubtitleStyle() {}
    func destroyPlayer() {}
    func refreshPlaybackState() {}
}

final class ReplacementStreamDetectionTests: XCTestCase {
    @MainActor
    func testShortClipWithoutExpectedDurationOrResumeIsNotReplacement() {
        XCTAssertFalse(PlayerViewModel.streamLooksLikeReplacement(
            loadedDuration: 90,
            pendingResumeSeconds: nil,
            expectedDurationSeconds: nil,
            isStandalonePlaybackSession: false,
            isLiveStream: false
        ))
    }

    @MainActor
    func testShortClipComparedWithKnownLongTitleIsReplacement() {
        XCTAssertTrue(PlayerViewModel.streamLooksLikeReplacement(
            loadedDuration: 90,
            pendingResumeSeconds: nil,
            expectedDurationSeconds: 2_400,
            isStandalonePlaybackSession: false,
            isLiveStream: false
        ))
    }

    @MainActor
    func testResumeBeyondLoadedDurationIsReplacement() {
        XCTAssertTrue(PlayerViewModel.streamLooksLikeReplacement(
            loadedDuration: 90,
            pendingResumeSeconds: 600,
            expectedDurationSeconds: nil,
            isStandalonePlaybackSession: false,
            isLiveStream: false
        ))
    }

    @MainActor
    func testFullEpisodeIsNotReplacementWhenResumeExceedsDuration() {
        XCTAssertFalse(PlayerViewModel.streamLooksLikeReplacement(
            loadedDuration: 2_525,
            pendingResumeSeconds: 3_000,
            expectedDurationSeconds: nil,
            isStandalonePlaybackSession: false,
            isLiveStream: false
        ))
    }

    @MainActor
    func testFullEpisodeIsNotReplacementWhenMuchShorterThanExpectedDuration() {
        XCTAssertFalse(PlayerViewModel.streamLooksLikeReplacement(
            loadedDuration: 2_869,
            pendingResumeSeconds: nil,
            expectedDurationSeconds: 6_000,
            isStandalonePlaybackSession: false,
            isLiveStream: false
        ))
    }

    @MainActor
    func testShortLiveStreamWithoutKnownMismatchIsNotReplacement() {
        XCTAssertFalse(PlayerViewModel.streamLooksLikeReplacement(
            loadedDuration: 90,
            pendingResumeSeconds: nil,
            expectedDurationSeconds: nil,
            isStandalonePlaybackSession: false,
            isLiveStream: true
        ))
    }

    @MainActor
    func testKnownDurationMismatchIsStillDetectedForLiveStream() {
        XCTAssertTrue(PlayerViewModel.streamLooksLikeReplacement(
            loadedDuration: 90,
            pendingResumeSeconds: nil,
            expectedDurationSeconds: 2_400,
            isStandalonePlaybackSession: false,
            isLiveStream: true
        ))
    }

    @MainActor
    func testExpectedDurationIgnoresSyntheticUpNextDurationAndKeepsWatchedDuration() {
        let meta = NuvioMeta(
            id: "tt-replacement-duration",
            name: "Episode",
            type: "series",
            runtime: "8 min"
        )
        let upNextEntry = ContinueWatchingItem(
            meta: meta,
            streamUrl: "",
            position: 30,
            duration: 3_600,
            lastWatchedAt: Date(),
            season: 1,
            episode: 2,
            isUpNext: true
        )
        XCTAssertEqual(PlayerViewModel.expectedDuration(for: meta, progressItem: upNextEntry), 480)

        let watchedEntry = ContinueWatchingItem(
            meta: meta,
            streamUrl: "test://watched-episode",
            position: 300,
            duration: 2_400,
            lastWatchedAt: Date(),
            season: 1,
            episode: 1
        )
        XCTAssertEqual(PlayerViewModel.expectedDuration(for: meta, progressItem: watchedEntry), 2_400)
    }

    @MainActor
    func testExpectedDurationComesOnlyFromTheSameEpisode() {
        let meta = NuvioMeta(
            id: "tt-replacement-other-episode",
            name: "Series",
            type: "series",
            runtime: "22 min"
        )
        // Episode 110 was watched from a source that serves three episodes in one file.
        let longFileEntry = ContinueWatchingItem(
            meta: meta,
            streamUrl: "test://three-episodes-in-one-file",
            position: 600,
            duration: 4_250,
            lastWatchedAt: Date(),
            season: 1,
            episode: 110
        )

        XCTAssertEqual(
            PlayerViewModel.expectedDuration(for: meta, progressItem: longFileEntry, episode: (season: 1, episode: 110)),
            4_250
        )
        // Episode 112 is another file: the title's runtime applies.
        let expected = PlayerViewModel.expectedDuration(
            for: meta, progressItem: longFileEntry, episode: (season: 1, episode: 112)
        )
        XCTAssertEqual(expected, 1_320)
        // A single-episode file of 22 minutes is then not taken for an expired-link slate.
        XCTAssertFalse(PlayerViewModel.streamLooksLikeReplacement(
            loadedDuration: 1_344,
            pendingResumeSeconds: nil,
            expectedDurationSeconds: expected,
            isStandalonePlaybackSession: false,
            isLiveStream: false
        ))
        // Even against the other episode's length, a full episode is not a slate.
        XCTAssertFalse(PlayerViewModel.streamLooksLikeReplacement(
            loadedDuration: 1_344,
            pendingResumeSeconds: nil,
            expectedDurationSeconds: 4_250,
            isStandalonePlaybackSession: false,
            isLiveStream: false
        ))
    }

    @MainActor
    func testContinueWatchingResumePastReplacementSlateFailsOverInsteadOfEndingBlack() async throws {
        let coordinator = PlaybackSessionCoordinator(
            engineSettingProvider: { "AetherEngine" },
            loadDispatcher: { _, _, _ in }
        )
        let model = PlayerViewModel(sessionCoordinator: coordinator)
        let slateURL = try XCTUnwrap(URL(string: "https://slate.elfhosted.com/expired.mp4"))
        let fallbackURL = try XCTUnwrap(URL(string: "https://cdn.example.test/episode.mkv"))
        let meta = NuvioMeta(
            id: "tt-cw-slate-failover-\(UUID().uuidString)",
            name: "Series",
            type: "series",
            runtime: "60 min"
        )
        let episode = NuvioVideo(id: "\(meta.id):1:3", title: "Episode 3", season: 1, episode: 3)
        let failoverTriggered = expectation(description: "Replacement slate triggers failover")
        var capturedExclusions: [String] = []
        model.reloadCurrentStream = { _, excluded in
            capturedExclusions = excluded
            failoverTriggered.fulfill()
            return PreparedNextStream(
                url: fallbackURL,
                subtitleLine: "S1 · E3 · Episode 3",
                subtitles: []
            )
        }
        defer {
            model.cancelStartupBenchmark()
            model.shutdown()
        }

        model.load(
            url: slateURL,
            meta: meta,
            subtitle: "S1 · E3 · Episode 3",
            resumeFrom: 1_460.003,
            currentEpisode: episode
        )

        let engine = ReplacementDetectionTestEngine()
        engine.isPlayerLoading = false
        engine.isPlayerPlaying = false
        engine.isTransportPlaying = false
        engine.isPlayerEnded = true
        engine.isAtEndOfFile = true
        engine.hasFirstFrameReadyForDisplay = false
        engine.hasCoherentTimeSample = true
        engine.durationMs = 120_000
        engine.positionMs = 1_460_003

        model.pollForTesting(using: engine)

        XCTAssertTrue(model.didDetectReplacementStream)
        XCTAssertFalse(model.hasRenderedFirstFrame)
        XCTAssertEqual(model.status, .buffering, "Startup replacement detection must keep loading instead of flipping to .ended")
        await fulfillment(of: [failoverTriggered], timeout: 2)
        XCTAssertTrue(capturedExclusions.contains(slateURL.absoluteString))
    }

    @MainActor
    func testReplacementSlateIsDetectedDuringStartupBeforeFirstFrameRenders() async throws {
        let coordinator = PlaybackSessionCoordinator(
            engineSettingProvider: { "AetherEngine" },
            loadDispatcher: { _, _, _ in }
        )
        let model = PlayerViewModel(sessionCoordinator: coordinator)
        let slateURL = try XCTUnwrap(URL(string: "https://slate.elfhosted.com/expired.mp4"))
        let meta = NuvioMeta(
            id: "tt-slate-start-\(UUID().uuidString)",
            name: "Movie",
            type: "movie",
            runtime: "95 min"
        )
        let failoverTriggered = expectation(description: "Slate detected before first frame")
        model.reloadCurrentStream = { _, _ in
            failoverTriggered.fulfill()
            return nil
        }
        defer {
            model.cancelStartupBenchmark()
            model.shutdown()
        }

        model.load(
            url: slateURL,
            meta: meta,
            subtitle: "",
            resumeFrom: nil
        )

        let engine = ReplacementDetectionTestEngine()
        engine.isPlayerLoading = false
        engine.isPlayerPlaying = true
        engine.isTransportPlaying = true
        engine.hasFirstFrameReadyForDisplay = false
        engine.hasCoherentTimeSample = true
        engine.durationMs = 120_000
        engine.positionMs = 200

        model.pollForTesting(using: engine)

        XCTAssertTrue(model.didDetectReplacementStream)
        XCTAssertFalse(model.hasRenderedFirstFrame)
        await fulfillment(of: [failoverTriggered], timeout: 2)
    }

    @MainActor
    func testPrematureStartupEOFBeyondReplacementThresholdFailsOverAndSurfacesErrorWhenExhausted() async throws {
        let coordinator = PlaybackSessionCoordinator(
            engineSettingProvider: { "AetherEngine" },
            loadDispatcher: { _, _, _ in }
        )
        let model = PlayerViewModel(sessionCoordinator: coordinator)
        let brokenURL = try XCTUnwrap(URL(string: "https://cdn.example.test/short-cut.mkv"))
        let meta = NuvioMeta(
            id: "tt-premature-eof-\(UUID().uuidString)",
            name: "Movie",
            type: "movie"
        )
        let failoverTriggered = expectation(description: "Premature EOF triggers failover")
        model.reloadCurrentStream = { _, _ in
            failoverTriggered.fulfill()
            return nil
        }
        defer {
            model.cancelStartupBenchmark()
            model.shutdown()
        }

        model.load(
            url: brokenURL,
            meta: meta,
            subtitle: "",
            resumeFrom: 2_680
        )
        XCTAssertNotNil(model.loadWatchdogTask)

        let engine = ReplacementDetectionTestEngine()
        engine.isPlayerLoading = false
        engine.isPlayerPlaying = false
        engine.isPlayerEnded = true
        engine.isAtEndOfFile = true
        engine.hasFirstFrameReadyForDisplay = false
        engine.hasCoherentTimeSample = true
        engine.durationMs = 2_650_000
        engine.positionMs = 2_680_000

        model.pollForTesting(using: engine)

        XCTAssertFalse(model.didDetectReplacementStream)
        XCTAssertEqual(model.status, .buffering)
        await fulfillment(of: [failoverTriggered], timeout: 2)
        for _ in 0..<20 where model.status == .buffering {
            await Task.yield()
        }
        guard case .error = model.status else {
            return XCTFail("Exhausted premature startup EOF must surface an error overlay")
        }
        XCTAssertNil(model.loadWatchdogTask)
    }

    func testStatusOverlayPolicyKeepsLoadingOverlayOnEndedStartupAndHidesAfterPlayback() {
        XCTAssertEqual(
            PlayerStatusOverlayPolicy.resolve(
                hasErrorDiagnostic: false,
                hasPendingLivePreviewHandoff: false,
                status: .ended,
                isLoadingOverlayVisible: true,
                hasRenderedFirstFrame: false,
                hasRebufferProgress: false
            ),
            .loadingOverlay
        )
        XCTAssertEqual(
            PlayerStatusOverlayPolicy.resolve(
                hasErrorDiagnostic: false,
                hasPendingLivePreviewHandoff: false,
                status: .ended,
                isLoadingOverlayVisible: false,
                hasRenderedFirstFrame: true,
                hasRebufferProgress: false
            ),
            .hidden
        )
        XCTAssertEqual(
            PlayerStatusOverlayPolicy.resolve(
                hasErrorDiagnostic: true,
                hasPendingLivePreviewHandoff: false,
                status: .error("Failed"),
                isLoadingOverlayVisible: true,
                hasRenderedFirstFrame: false,
                hasRebufferProgress: false
            ),
            .errorDiagnostic
        )
    }
}

final class PlaybackStallMonitorTests: XCTestCase {
    func testFrozenClockBuffersThenReconnectsOnce() {
        for live in [true, false] {
            var monitor = PlaybackStallMonitor()
            for second in 0...(live ? 8 : 15) {
                let action = monitor.observe(generation: 1, position: 120, uptime: Double(second), eligible: true, live: live)
                XCTAssertEqual(action, second < 2 ? .none : second == (live ? 8 : 15) ? .reconnect : .buffering)
            }
            XCTAssertEqual(monitor.observe(generation: 1, position: 120, uptime: 16, eligible: true, live: live), .none)
        }
    }

    func testMotionPauseSeekAndGenerationChangeStopRecovery() {
        var monitor = PlaybackStallMonitor()
        func sample(_ t: Double, _ p: Double, _ eligible: Bool = true, _ generation: UInt64 = 1) -> PlaybackStallMonitor.Action {
            monitor.observe(generation: generation, position: p, uptime: t, eligible: eligible, live: true)
        }
        XCTAssertEqual(sample(0, 10), .none)
        XCTAssertEqual(sample(3, 10), .buffering)
        XCTAssertEqual(sample(4, 11), .none)
        XCTAssertEqual(sample(7, 11, false), .none)
        XCTAssertEqual(sample(10, 11), .none)
        XCTAssertEqual(sample(13, 93), .none)
        XCTAssertEqual(sample(16, 93, true, 2), .none)
        XCTAssertEqual(sample(66, 93, true, 2), .none)
        for i in 1...30 {
            XCTAssertEqual(sample(66 + Double(i), 93 + Double(i), true, 2), i == 30 ? .stable : .none)
        }
    }

    func testBufferingVisibleAfterFirstFrameWithoutEngineProgress() {
        XCTAssertEqual(PlayerStatusOverlayPolicy.resolve(hasErrorDiagnostic: false, hasPendingLivePreviewHandoff: false,
            status: .buffering, isLoadingOverlayVisible: false, hasRenderedFirstFrame: true,
            hasRebufferProgress: false), .bufferingSpinner)
    }

    func testReconnectMatchesRotatedURLOnlyForUnambiguousRelease() {
        func stream(_ name: String) -> NuvioStream {
            NuvioStream(url: "https://example.test/" + name, name: nil, description: nil,
                        addonName: "Torrentio TB", filename: "episode.mkv")
        }
        let a = stream("a"), b = stream("b")
        func match(_ rows: [NuvioStream], _ id: String) -> String? {
            PlayerViewModel.refreshedSource(in: rows, id: id, addon: "Torrentio TB", filename: "episode.mkv")?.id
        }
        XCTAssertEqual(match([b], a.id), b.id)
        XCTAssertEqual(match([a, b], a.id), a.id)
        XCTAssertNil(match([a, b], "expired"))
        XCTAssertNil(match([], a.id))
    }
}

extension PlaybackStallMonitorTests {
    @MainActor
    func testStalledEpisodeReconnectsOnceAtSamePositionBeforeFallback() async throws {
        let reopened = expectation(description: "Second load of the same release")
        var requests = [PlaybackLoadRequest]()
        let coordinator = PlaybackSessionCoordinator(engineSettingProvider: { "MPVKit" }, loadDispatcher: { request, _, _ in
            requests.append(request)
            if requests.count == 2 { reopened.fulfill() }
        })
        let model = PlayerViewModel(sessionCoordinator: coordinator)
        defer { model.cancelStartupBenchmark(); model.shutdown() }
        let url = try XCTUnwrap(URL(string: "https://example.test/episode.mkv"))
        let meta = NuvioMeta(id: "test-" + UUID().uuidString, name: "Series", type: "series")
        let episode = NuvioVideo(id: meta.id + ":1:4", title: "Four", season: 1, episode: 4)
        let fallback = expectation(description: "Advance only after the reconnect fails")
        model.reloadCurrentStream = { item, excluded in
            XCTAssertEqual(item?.id, episode.id)
            XCTAssertTrue(excluded.contains(url.absoluteString))
            fallback.fulfill()
            return nil
        }
        model.load(url: url, meta: meta, subtitle: "S1 · E4 · Four",
                   httpHeaders: ["X-Fixture": "test"], resumeFrom: nil, currentEpisode: episode)
        let engine = ReplacementDetectionTestEngine()
        engine.isPlayerPlaying = true
        engine.isTransportPlaying = true
        engine.hasFirstFrameReadyForDisplay = true
        engine.hasCoherentTimeSample = true
        engine.durationMs = 2_400_000
        engine.positionMs = 142_000
        for tick in 0...21 {
            model.pollForTesting(using: engine, uptime: Double(tick))
            if tick == 3 { XCTAssertEqual(model.status, .buffering) }
        }
        XCTAssertTrue(model.isReloadingStream)
        XCTAssertNil(model.currentErrorDiagnostic)
        await fulfillment(of: [reopened], timeout: 4)
        XCTAssertEqual(requests.last?.videoURL, url)
        XCTAssertEqual(requests.last?.resumePositionSeconds, 142)
        XCTAssertEqual(requests.last?.httpHeaders["X-Fixture"], "test")
        engine.currentErrorMessage = "Connection interrupted"
        model.pollForTesting(using: engine)
        await fulfillment(of: [fallback], timeout: 2)
        XCTAssertEqual(requests.count, 2)
    }
}

@MainActor
final class LanternPlaybackRecoveryTests: XCTestCase {
    func testPauseSurvivesLatePlayingLoadingAndErrorSamplesUntilPlay() throws {
        for duration in [5, 20, 60, 120] {
            let coordinator = PlaybackSessionCoordinator(engineSettingProvider: { "MPVKit" }, loadDispatcher: { _, _, _ in })
            let model = PlayerViewModel(sessionCoordinator: coordinator)
            defer { model.cancelStartupBenchmark(); model.shutdown() }
            model.reloadCurrentStream = { _, _ in XCTFail("Unexpected source switch"); return nil }
            let url = try XCTUnwrap(URL(string: "https://example.test/test.mkv"))
            model.load(url: url, meta: NuvioMeta(id: UUID().uuidString, name: "Fixture", type: "movie"),
                       subtitle: "", httpHeaders: [:], resumeFrom: nil, currentEpisode: nil)
            let engine = ReplacementDetectionTestEngine()
            engine.isPlayerPlaying = true
            engine.isTransportPlaying = true
            engine.hasCoherentTimeSample = true
            engine.hasFirstFrameReadyForDisplay = true
            engine.durationMs = 900_000
            engine.positionMs = 70_000
            model.pollForTesting(using: engine, uptime: 0)
            model.pause()
            for tick in 1...duration {
                engine.isPlayerLoading = tick % 2 == 0
                engine.currentErrorMessage = tick % 3 == 0 ? "Connection lost" : ""
                model.pollForTesting(using: engine, uptime: Double(tick))
                XCTAssertEqual(model.status, .paused)
                XCTAssertFalse(model.isReloadingStream)
            }
            engine.currentErrorMessage = ""
            engine.isPlayerLoading = false
            model.play()
            engine.positionMs += 500
            model.pollForTesting(using: engine, uptime: Double(duration + 1))
            XCTAssertEqual(model.status, .playing)
            XCTAssertFalse(model.isReloadingStream)
        }
    }

    func testLiveAudioWithNoPictureCannotCountAsRecovery() {
        var monitor = PlaybackStallMonitor()
        for tick in 0...8 {
            let action = monitor.observe(generation: 1, position: Double(tick), uptime: Double(tick),
                                         eligible: true, live: true, missingVideo: true)
            XCTAssertEqual(action, tick == 8 ? .reconnect : tick >= 2 ? .buffering : .none)
        }
        for tick in 9...39 {
            let action = monitor.observe(generation: 2, position: Double(tick), uptime: Double(tick),
                                         eligible: true, live: true, missingVideo: tick < 12)
            XCTAssertNotEqual(action, .reconnect)
            XCTAssertNotEqual(action, .stable)
        }
    }
}

extension PlaybackStallMonitorTests {
    func testBoundedNativeReconnectGraceDoesNotOverlapShortEngineRetry() {
        for live in [true, false] {
            var monitor = PlaybackStallMonitor()
            let deadline = live ? 16 : 23
            for tick in 0...deadline {
                let action = monitor.observe(generation: 7, position: 145, uptime: Double(tick),
                                             eligible: true, live: live, engineReconnecting: true)
                XCTAssertEqual(action, tick < 2 ? .none : tick == deadline ? .reconnect : .buffering)
            }
        }
    }

    @MainActor
    func testRecoveryUsesActualLanguageAndRoleAfterTrackNumbersChange() {
        let tracks = [
            AudioTrack(id: "1", name: "Main", language: "eng", isSelected: true),
            AudioTrack(id: "2", name: "Commentary", language: "jpn", isSelected: false),
            AudioTrack(id: "3", name: "Audio Description", language: "jpn", isSelected: false),
            AudioTrack(id: "4", name: "Surround", language: "ja", isSelected: false)
        ]
        func match(_ language: String, _ title: String) -> String? {
            PlayerViewModel.recoveryAudio(in: tracks, name: title, language: language, languageName: "")?.id
        }
        XCTAssertEqual(match("jpn", "Main"), "4")
        XCTAssertEqual(match("en", "English 5.1"), "1")
        XCTAssertEqual(match("ja", "Director Commentary"), "2")
        XCTAssertEqual(match("ja", "Descriptive"), "3")
        XCTAssertNil(match("spa", "Main"))
        XCTAssertNil(match("und", "Main"))
        XCTAssertNil(PlayerViewModel.recoveryAudio(in: [
            AudioTrack(id: "4", name: "English", language: "jpn", isSelected: true)
        ], name: "English", language: "eng", languageName: "English"))
    }
}

extension PlaybackStallMonitorTests {
    @MainActor
    func testFullBufferIdleDoesNotSwitchButTruncatedVODReopensInPlace() throws {
        let coordinator = PlaybackSessionCoordinator(engineSettingProvider: { "MPVKit" }, loadDispatcher: { _, _, _ in })
        let model = PlayerViewModel(sessionCoordinator: coordinator)
        defer { model.cancelStartupBenchmark(); model.shutdown() }
        let url = try XCTUnwrap(URL(string: "https://example.test/feature.mkv"))
        model.reloadCurrentStream = { _, _ in XCTFail("Switched away from healthy source"); return nil }
        model.load(url: url, meta: NuvioMeta(id: UUID().uuidString, name: "Movie", type: "movie"),
                   subtitle: "", resumeFrom: nil)
        let engine = ReplacementDetectionTestEngine()
        engine.hasFirstFrameReadyForDisplay = true
        engine.hasCoherentTimeSample = true
        engine.isPlayerPlaying = true
        engine.isTransportPlaying = true
        engine.durationMs = 7_200_000
        engine.playbackDebugInfo.speedMbps = 0
        for tick in 0...45 {
            engine.positionMs = Int64(3_000_000 + tick * 1000)
            engine.bufferedMs = 3_062_000
            model.pollForTesting(using: engine, uptime: Double(tick))
            XCTAssertFalse(model.isReloadingStream)
            XCTAssertEqual(model.status, .playing)
        }
        engine.isPlayerEnded = true
        engine.isAtEndOfFile = true
        engine.isPlayerPlaying = false
        engine.isTransportPlaying = false
        model.pollForTesting(using: engine, uptime: 46)
        XCTAssertTrue(model.isReloadingStream)
        XCTAssertTrue(model.recoveringInPlace)
        XCTAssertNil(model.currentErrorDiagnostic)
        model.pause()
        XCTAssertFalse(model.isReloadingStream)
        XCTAssertFalse(model.recoveringInPlace)
    }
}

extension PlaybackStallMonitorTests {
    func testHTTPResponseAfterSeventeenSecondsCanResumeWithoutReopen() {
        var monitor = PlaybackStallMonitor()
        for tick in 0...25 {
            let action = monitor.observe(generation: 1, position: 720 + Double(max(0, tick - 16)),
                uptime: Double(tick), eligible: true, live: false, waitingForHTTP: tick < 17)
            XCTAssertEqual(action, (2...16).contains(tick) ? .buffering : .none)
        }
    }

    func testRecoveryGraceIsBoundedAndSurvivesNativeRetryEnding() {
        for deadline in [21, 23, 26] {
            var monitor = PlaybackStallMonitor()
            for tick in 0...deadline {
                let action = monitor.observe(generation: 1, position: 720, uptime: Double(tick),
                    eligible: true, live: false, engineReconnecting: deadline == 23 && tick == 14,
                    waitingForHTTP: true, bufferedEnd: deadline == 26 ? 721 + Double(tick) / 3 : 0)
                XCTAssertEqual(action, tick < 2 ? .none : tick == deadline ? .reconnect : .buffering)
            }
        }
    }
}
