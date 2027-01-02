import Combine
import XCTest
@testable import NuvioTV

/// Live TV failover, driven the way the player drives it: `LiveStreamFailoverPolicy`
/// decides which URLs to exclude, then the bridge is asked for the next stream. The
/// Retry button of the error screen runs that same request again.
@MainActor
final class IPTVLivePlaybackBridgeTests: XCTestCase {
    private var retriedURLs: Set<String> = []
    private var failedURLs: Set<String> = []

    override func tearDown() {
        IPTVLivePlaybackBridge.shared.clear()
        super.tearDown()
    }

    private func makeChannel(id: String, backupIDs: [String] = []) -> IPTVBaseChannel {
        IPTVBaseChannel(
            id: id,
            sourceID: UUID(),
            sourceName: "TestIPTV",
            rawChannelID: id,
            name: id,
            logoURL: nil,
            group: "News",
            category: "News",
            guideID: nil,
            brandColorIndex: 0,
            logoText: id.uppercased(),
            streamURL: URL(string: "https://example.test/live/\(id).m3u8"),
            backups: backupIDs.map {
                IPTVChannelBackup(
                    id: $0, sourceID: UUID(), sourceName: "BackupIPTV", rawChannelID: $0, name: $0,
                    streamURL: URL(string: "https://example.test/live/\($0).m3u8"), guideID: nil, logoURL: nil
                )
            }
        )
    }

    private func configureBridge(channels: [IPTVBaseChannel], newLinkPerRequest: Bool = false) {
        IPTVLivePlaybackBridge.shared.configure(
            channels: channels,
            favoriteChannelIDs: [],
            recentChannelIDs: [],
            currentChannelID: channels[0].id,
            guideProvider: { _ in [] },
            resolveStream: { channel, backupIndex, addonAttempt in
                let target = backupIndex == 0 ? channel.streamURL : channel.backups[backupIndex - 1].streamURL
                return IPTVResolvedLiveStream(
                    url: try XCTUnwrap(newLinkPerRequest ? target?.appending(path: UUID().uuidString) : target),
                    headers: [:],
                    channel: channel,
                    backupIndex: backupIndex,
                    addonAttempt: addonAttempt,
                    backupLabel: nil,
                    programmes: []
                )
            },
            onChannelTuned: { _ in }
        )
    }

    /// The stream at `url` failed: returns what the player loads next, nil for the error screen.
    private func failover(from url: URL, error: String? = nil) async -> URL? {
        let decision = LiveStreamFailoverPolicy.decide(
            isLive: true,
            currentURL: url.absoluteString,
            retriedURLs: retriedURLs,
            failedURLs: failedURLs,
            errorMessage: error
        )
        retriedURLs = decision.retriedURLs
        failedURLs = decision.failedURLs
        return await IPTVLivePlaybackBridge.shared.nextBackupStream(excluding: Set(decision.exclusions))?.url
    }

    func testSingleFeedChannelIsRetriedOnceBeforeTheErrorScreen() async throws {
        let channel = makeChannel(id: "solo")
        let feed = try XCTUnwrap(channel.streamURL)
        configureBridge(channels: [channel])

        let afterFirstFailure = await failover(from: feed)
        XCTAssertEqual(afterFirstFailure, feed, "The only feed must be asked for again after its first failure")

        let afterSecondFailure = await failover(from: feed)
        XCTAssertNil(afterSecondFailure, "A feed that keeps failing must end on the error screen")
    }

    func testRetryButtonReachesSingleFeedChannelAgain() async throws {
        let channel = makeChannel(id: "solo")
        let feed = try XCTUnwrap(channel.streamURL)
        configureBridge(channels: [channel])
        _ = await failover(from: feed)
        let exhausted = await failover(from: feed)
        XCTAssertNil(exhausted)

        let afterRetryPress = await failover(from: feed)
        XCTAssertEqual(afterRetryPress, feed, "Retry must ask for the only feed again")

        let afterThatFails = await failover(from: feed)
        XCTAssertNil(afterThatFails, "One press buys one attempt, not a loop")
    }

    func testRetryRefreshesOnlyTheFailedStationAndUsesItsRenewedLink() async throws {
        let bridge = IPTVLivePlaybackBridge.shared
        let channel = makeChannel(id: "expires")
        let original = try XCTUnwrap(channel.streamURL)
        let renewed = original.appending(path: "renewed")
        var link = original
        var refreshes = [String]()
        bridge.configure(
            channels: [channel], favoriteChannelIDs: [], recentChannelIDs: [],
            currentChannelID: channel.id, guideProvider: { _ in [] },
            refreshForRetry: { station in
                refreshes.append(station.id)
                link = renewed
            },
            resolveStream: { station, index, attempt in
                IPTVResolvedLiveStream(url: link, headers: [:], channel: station, backupIndex: index,
                                       addonAttempt: attempt, backupLabel: nil, programmes: [])
            }, onChannelTuned: { _ in }
        )
        let initial = await bridge.tune(to: channel)
        XCTAssertEqual(initial?.url, original)
        XCTAssertTrue(refreshes.isEmpty)
        let retry = await failover(from: original)
        XCTAssertEqual(retry, renewed)
        XCTAssertEqual(refreshes, [channel.id])
    }

    func testSwitchingChannelsWhileResolvingDropsStaleBackup() async throws {
        let bridge = IPTVLivePlaybackBridge.shared
        let first = makeChannel(id: "one", backupIDs: ["alternate"])
        let second = makeChannel(id: "two")
        bridge.configure(
            channels: [first, second], favoriteChannelIDs: [], recentChannelIDs: [],
            currentChannelID: first.id, guideProvider: { _ in [] },
            resolveStream: { station, index, attempt in
                bridge.markChannelTuned(second)
                return IPTVResolvedLiveStream(
                    url: try XCTUnwrap(station.backups[0].streamURL), headers: [:], channel: station,
                    backupIndex: index, addonAttempt: attempt, backupLabel: nil, programmes: []
                )
            }, onChannelTuned: { _ in }
        )
        let stale = await failover(from: try XCTUnwrap(first.streamURL))
        XCTAssertNil(stale)
        XCTAssertEqual(bridge.currentChannelID, second.id)
        XCTAssertEqual(bridge.currentBackupIndex, 0)
    }

    func testCancellationStopsRetryWithoutExhaustingChannel() async throws {
        let channel = makeChannel(id: "cancel")
        let feed = try XCTUnwrap(channel.streamURL)
        configureBridge(channels: [channel])
        let retry = Task { @MainActor in
            await IPTVLivePlaybackBridge.shared.nextBackupStream(excluding: [])
        }
        await Task.yield()
        retry.cancel()
        let cancelled = await retry.value
        XCTAssertNil(cancelled)
        let excluded = await IPTVLivePlaybackBridge.shared.nextBackupStream(excluding: [feed.absoluteString])
        XCTAssertNil(excluded)
    }

    func testLiveResolverTimeoutAllowsRetryAndRejectsLateBackup() async throws {
        let bridge = IPTVLivePlaybackBridge.shared
        let station = makeChannel(id: "slow", backupIDs: ["late"])
        let initial = try XCTUnwrap(station.streamURL)
        let stale = try XCTUnwrap(station.backups[0].streamURL)
        let fresh = initial.appending(path: "renewed")
        let timedOut = expectation(description: "Retry is available while the old provider is still suspended")
        let retried = expectation(description: "New stream loaded")
        let returned = expectation(description: "Cancelled provider finally returned")
        var pending: CheckedContinuation<Void, Never>?
        bridge.configure(channels: [station], favoriteChannelIDs: [], recentChannelIDs: [],
                         currentChannelID: station.id, guideProvider: { _ in [] }, resolveStream: { channel, index, attempt in
            // Simulate a provider that does not stop when cancellation is requested.
            await withCheckedContinuation { pending = $0 }
            return IPTVResolvedLiveStream(url: stale, headers: [:], channel: channel,
                                          backupIndex: index, addonAttempt: attempt, backupLabel: nil, programmes: [])
        }, onChannelTuned: { _ in })
        var loads = [URL]()
        let coordinator = PlaybackSessionCoordinator(engineSettingProvider: { "MPVKit" }, loadDispatcher: { request, _, _ in
            loads.append(request.videoURL)
            if request.videoURL == fresh { retried.fulfill() }
        })
        let model = PlayerViewModel(sessionCoordinator: coordinator)
        let observer = model.$status.first { if case .error = $0 { return true }; return false }
            .sink { _ in timedOut.fulfill() }
        defer {
            observer.cancel()
            model.cancelStartupBenchmark()
            model.shutdown()
            pending?.resume()
        }
        model.liveResolverTimeout = .milliseconds(150)
        model.reloadCurrentStream = { _, exclusions in
            let backup = await bridge.nextBackupStream(excluding: Set(exclusions))
            XCTAssertNil(backup)
            XCTAssertTrue(Task.isCancelled)
            returned.fulfill()
            return PreparedNextStream(url: stale, subtitleLine: "", subtitles: [])
        }
        model.load(url: initial, meta: NuvioMeta(id: "iptv:slow", name: station.name, type: "channel"),
                   subtitle: "", resumeFrom: nil, playbackOrigin: .liveTV)
        model.retryCurrentPlayback()
        await fulfillment(of: [timedOut], timeout: 3)
        XCTAssertFalse(model.isReloadingStream)
        XCTAssertFalse(model.isSwitchingSource)
        XCTAssertEqual(loads, [initial])
        let delayed = try XCTUnwrap(pending)
        model.reloadCurrentStream = { _, exclusions in
            XCTAssertTrue(exclusions.isEmpty)
            return PreparedNextStream(url: fresh, subtitleLine: "", subtitles: [])
        }
        model.retryCurrentPlayback()
        await fulfillment(of: [retried], timeout: 3)
        pending = nil
        delayed.resume()
        await fulfillment(of: [returned], timeout: 3)
        XCTAssertEqual(bridge.currentBackupIndex, 0)
        XCTAssertEqual(loads, [initial, fresh])
    }

    func testPauseCancelsLiveResolverBeforeDeadline() async throws {
        let station = makeChannel(id: "pause")
        let initial = try XCTUnwrap(station.streamURL)
        let started = expectation(description: "Looking up the next live stream")
        let cancelled = expectation(description: "Pause stopped the lookup")
        var loads = [URL]()
        let coordinator = PlaybackSessionCoordinator(engineSettingProvider: { "MPVKit" }, loadDispatcher: { request, _, _ in
            loads.append(request.videoURL)
        })
        let model = PlayerViewModel(sessionCoordinator: coordinator)
        defer { model.cancelStartupBenchmark(); model.shutdown() }
        model.reloadCurrentStream = { _, _ in
            started.fulfill()
            try? await Task.sleep(for: .seconds(60))
            XCTAssertTrue(Task.isCancelled)
            cancelled.fulfill()
            return PreparedNextStream(url: initial.appending(path: "late"), subtitleLine: "", subtitles: [])
        }
        model.load(url: initial, meta: NuvioMeta(id: "iptv:pause", name: station.name, type: "channel"),
                   subtitle: "", resumeFrom: nil, playbackOrigin: .liveTV)
        model.retryCurrentPlayback()
        await fulfillment(of: [started], timeout: 3)
        model.pause()
        await fulfillment(of: [cancelled], timeout: 3)
        XCTAssertEqual(model.status, .paused)
        XCTAssertFalse(model.isReloadingStream)
        XCTAssertFalse(model.isSwitchingSource)
        XCTAssertEqual(loads, [initial])
    }

    func testUnsupportedFormatIsNotRetriedOnItsOwn() async throws {
        let first = makeChannel(id: "first")
        let second = makeChannel(id: "second")
        // As a Stalker portal does: a new link to the same stream cannot cure a format error.
        configureBridge(channels: [first, second], newLinkPerRequest: true)
        let unsupported = "Unsupported segment format"

        let afterFirstChannel = await failover(from: try XCTUnwrap(first.streamURL), error: unsupported)
        XCTAssertNil(afterFirstChannel)

        // Zapping starts a new failover history, in the player and in the bridge.
        let tuned = await IPTVLivePlaybackBridge.shared.tune(to: second)
        retriedURLs = []
        failedURLs = []
        let afterSecondChannel = await failover(from: try XCTUnwrap(tuned?.url), error: unsupported)
        XCTAssertNil(afterSecondChannel, "The error screen of the previous channel must not grant a retry here")
    }

    func testChannelWithBackupFailsOverInTheSameOrder() async throws {
        let channel = makeChannel(id: "primary", backupIDs: ["backup"])
        let primary = try XCTUnwrap(channel.streamURL)
        let backup = try XCTUnwrap(channel.backups[0].streamURL)
        configureBridge(channels: [channel])

        var current = primary
        var loaded: [URL?] = []
        for _ in 0..<4 {
            let next = await failover(from: current)
            loaded.append(next)
            current = next ?? current
        }
        XCTAssertEqual(loaded, [backup, primary, backup, nil])
    }
}

extension IPTVLivePlaybackBridgeTests {
    func testRapidChannelClicksKeepLatestRequestEvenIfEarlierOneReturnsFirst() async {
        let bridge = IPTVLivePlaybackBridge.shared
        let channels = ["A", "B", "C"].map { makeChannel(id: $0) }
        var pending: [String: CheckedContinuation<Void, Never>] = [:]
        let firstStarted = expectation(description: "B started")
        let secondStarted = expectation(description: "C started")
        bridge.configure(channels: channels, favoriteChannelIDs: [], recentChannelIDs: [],
                         currentChannelID: "A", guideProvider: { _ in [] }, resolveStream: { channel, _, _ in
            await withCheckedContinuation { continuation in
                pending[channel.id] = continuation
                (channel.id == "B" ? firstStarted : secondStarted).fulfill()
            }
            return IPTVResolvedLiveStream(url: try XCTUnwrap(channel.streamURL), headers: [:], channel: channel,
                                          backupIndex: 0, addonAttempt: 0, backupLabel: nil, programmes: [])
        }, onChannelTuned: { _ in })
        let first = Task { await bridge.zap(delta: 1) }
        await fulfillment(of: [firstStarted], timeout: 3)
        let second = Task { await bridge.zap(delta: 1) }
        await fulfillment(of: [secondStarted], timeout: 3)
        pending["B"]?.resume()
        let stale = await first.value
        XCTAssertNil(stale)
        pending["C"]?.resume()
        let selected = await second.value
        XCTAssertEqual(selected?.channel.id, "C")
        XCTAssertEqual(bridge.currentChannelID, "C")
    }
}
