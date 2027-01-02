import XCTest
@testable import NuvioTV

final class RecommendedStreamSortTests: XCTestCase {
    func testRecommendedSortPrioritizesResolutionThenDynamicRange() {
        let hd = NuvioStream(url: "https://example.test/hd", name: "1080p SDR", description: nil, addonName: "B")
        let ultraHD = NuvioStream(url: "https://example.test/uhd", name: "2160p SDR", description: nil, addonName: "A")
        let hdr = NuvioStream(url: "https://example.test/hdr", name: "2160p HDR", description: nil, addonName: "B")
        let sorted = StreamPickerListBuilder.sorted([hd, ultraHD, hdr], by: .recommended)
        XCTAssertEqual(sorted.map(\.id), [hdr.id, ultraHD.id, hd.id])
    }

    func testRecommendedSortKeepsInputOrderForEquivalentFacts() {
        let first = NuvioStream(url: "https://example.test/one", name: "1080p", description: nil, addonName: "A")
        let second = NuvioStream(url: "https://example.test/two", name: "1080p", description: nil, addonName: "B")
        let sorted = StreamPickerListBuilder.sorted([first, second], by: .recommended)
        XCTAssertEqual(sorted.map(\.id), [first.id, second.id])
    }

    func testAudioRankingUsesDeclaredMetadataOnly() {
        func stream(_ name: String) -> NuvioStream {
            NuvioStream(url: "https://example.test/movie", name: name, description: nil, addonName: "A")
        }
        XCTAssertGreaterThan(StreamPickerListBuilder.recommendedAudioRank(for: stream("1080p Atmos")),
                             StreamPickerListBuilder.recommendedAudioRank(for: stream("1080p DD+")))
        XCTAssertGreaterThan(StreamPickerListBuilder.recommendedAudioRank(for: stream("1080p DTS-HD MA 5.1")),
                             StreamPickerListBuilder.recommendedAudioRank(for: stream("1080p AAC")))
        XCTAssertEqual(StreamPickerListBuilder.recommendedAudioRank(for: stream("1080p")), 0)
    }

    func testBestPerResolutionKeepsLowerResolutionsAvailable() {
        let high = NuvioStream(url: "https://example.test/4k", name: "2160p", description: nil, addonName: "A")
        let standard = NuvioStream(url: "https://example.test/1080", name: "1080p", description: nil, addonName: "B")
        let low = NuvioStream(url: "https://example.test/480", name: "480p", description: nil, addonName: "B")
        let sorted = StreamPickerListBuilder.displayedStreams(
            streams: [low, standard, high], groups: [], selectedAddonId: nil,
            sortOption: .recommended, includeDebrid: false
        )
        let picks = StreamPickerListBuilder.recommendedByResolution(from: sorted)
        XCTAssertEqual(picks.map { $0.resolution }, [2160, 1080, 480])
        XCTAssertEqual(picks.map { $0.stream.id }, [high.id, standard.id, low.id])
    }

    func testEpisodeTargetRanksConfirmedBeforeUnknownAndDropsExplicitMismatchesAutomatically() {
        let target = StreamEpisodeTarget(season: 1, episode: 2)
        let wrongUHD = NuvioStream(url: "https://example.test/wrong", name: "Show S01E06 2160p", description: nil, addonName: "A")
        let unknown = NuvioStream(url: "https://example.test/unknown", name: "2160p WEB-DL", description: nil, addonName: "B")
        let confirmedHD = NuvioStream(url: "https://example.test/right", name: "Show S01E02 720p", description: nil, addonName: "C")
        let confirmedFHD = NuvioStream(url: "https://example.test/right2", name: "Show 1x02 1080p", description: nil, addonName: "D")

        let sorted = StreamPickerListBuilder.automaticStreams(
            streams: [wrongUHD, unknown, confirmedHD, confirmedFHD],
            sortOption: .recommended, includeDebrid: false, cachedOnly: false,
            preserveAddonStreams: false, episodeTarget: target
        )
        XCTAssertEqual(sorted.map(\.id), [confirmedFHD.id, confirmedHD.id, unknown.id])

        let manual = StreamPickerListBuilder.displayedStreams(
            streams: [wrongUHD, confirmedHD], groups: [], selectedAddonId: nil,
            sortOption: .recommended, includeDebrid: false,
            selectionMode: .manual, episodeTarget: target
        )
        XCTAssertEqual(manual.map(\.id), [confirmedHD.id, wrongUHD.id])

        let onlyWrong = StreamPickerListBuilder.automaticStreams(
            streams: [wrongUHD], sortOption: .recommended, includeDebrid: false,
            cachedOnly: false, preserveAddonStreams: false, episodeTarget: target
        )
        XCTAssertTrue(onlyWrong.isEmpty)
    }

    func testEpisodeTargetParsesBoundedLabelsAndRejectsAmbiguousEvidence() {
        let target = StreamEpisodeTarget(season: 1, episode: 2)
        func stream(_ name: String, description: String? = nil) -> NuvioStream {
            NuvioStream(url: "https://example.test/item", name: name, description: description, addonName: "A")
        }
        XCTAssertEqual(target.match(for: stream("Show S01E02 1080p")), .confirmed)
        XCTAssertEqual(target.match(for: stream("Show 1x02 1080p")), .confirmed)
        XCTAssertEqual(target.match(for: stream("Season 1 Episode 2")), .confirmed)
        XCTAssertEqual(target.match(for: stream("Show S01E020")), .mismatch, "Episode 20 must not match episode 2 by prefix")
        XCTAssertEqual(target.match(for: stream("Show S01E20 S01E02")), .unknown, "Adjacent labels must both be detected")
        XCTAssertEqual(target.match(for: stream("Show S01E02", description: "Show S01E03")), .unknown)
        XCTAssertEqual(target.match(for: stream("Show S01E01-E03")), .unknown)
        XCTAssertEqual(target.match(for: stream("Show 1x01-1x03")), .unknown)
        XCTAssertEqual(target.match(filename: "Show_S01E01-E03_1080p.mkv"), .unknown)
        XCTAssertEqual(target.match(filename: "Show_1x01-1x03_1080p.mkv"), .unknown)
        XCTAssertEqual(target.match(for: stream("Show Season 1 Pack S01E02")), .unknown)
        XCTAssertEqual(target.match(for: stream("2160p UHD")), .unknown, "Quality labels carry no episode evidence")
    }

    func testEpisodeTargetURLUsesRecognizablePathFilenameAndIgnoresQueries() {
        let target = StreamEpisodeTarget(season: 1, episode: 2)
        XCTAssertEqual(target.match(url: URL(string: "https://cdn.test/Show.S01E02.mkv?token=S01E06")!), .confirmed)
        XCTAssertEqual(target.match(url: URL(string: "https://cdn.test/opaque/ab1234567890abcdefabcdef?episode=S01E02")!), .unknown)
        XCTAssertEqual(target.match(url: URL(string: "https://cdn.test/Show.S01E06.mkv")!), .mismatch)
        XCTAssertEqual(target.match(url: URL(string: "https://cdn.test/watch/S01E06?token=abc")!), .unknown)
    }

    func testEpisodeTargetCanKeepAlternateNumberingUnknown() {
        let target = StreamEpisodeTarget(season: 1, episode: 2, allowsMismatch: false)
        let alternateNumbering = NuvioStream(
            url: "https://example.test/alternate", name: "Show S01E03 1080p",
            description: nil, addonName: "A"
        )
        XCTAssertEqual(target.match(for: alternateNumbering), .unknown)
        XCTAssertEqual(target.match(for: NuvioStream(
            url: nil, name: "Show S01E02", description: nil, addonName: "A"
        )), .confirmed)
        XCTAssertNotEqual(StreamEpisodeTarget(season: 1, episode: 2), target,
                          "Picker cache identity includes the mismatch policy")
    }

    func testLastPlayedPromotionPreservesOtherOrderAndRejectsDuplicateIDs() {
        let first = NuvioStream(url: "https://example.test/first", name: "1080p", description: nil, addonName: "A")
        let played = NuvioStream(url: "https://example.test/played", name: "2160p", description: nil, addonName: "B")
        let last = NuvioStream(url: "https://example.test/last", name: "720p", description: nil, addonName: "C")
        let ordered = [first, played, last]

        let promoted = StreamPickerListBuilder.promotingPlayableSource(played.id, in: ordered)
        XCTAssertEqual(promoted.map(\.id), [played.id, first.id, last.id])

        let duplicate = NuvioStream(url: "https://example.test/played", name: "Duplicate", description: nil, addonName: "D")
        let ambiguous = [first, played, duplicate, last]
        XCTAssertEqual(StreamPickerListBuilder.promotingPlayableSource(played.id, in: ambiguous), ambiguous)
        XCTAssertNil(StreamPickerListBuilder.uniquePlayableIndex(for: played.id, in: ambiguous))

        let unavailableDuplicate = NuvioStream(
            url: played.url, name: "Duplicate", description: nil, addonName: "D", notPlayable: true
        )
        XCTAssertEqual(
            StreamPickerListBuilder.promotingPlayableSource(played.id, in: [first, played, unavailableDuplicate]),
            [first, played, unavailableDuplicate]
        )
    }

    @MainActor
    func testPickerMatchesHistoryAcrossDuplicateSourceIDsWithoutCollapsingRows() {
        let first = NuvioStream(url: "https://example.test/played", name: "2160p", description: nil, addonName: "B")
        let duplicate = NuvioStream(url: first.url, name: "2160p", description: nil, addonName: "D")
        let unavailableDuplicate = NuvioStream(
            url: first.url, name: "Action", description: nil, addonName: "A", notPlayable: true
        )
        let pickerRows = [unavailableDuplicate, first, duplicate]
        let rowFocusIDs = StreamPickerListBuilder.rowFocusIDs(for: pickerRows)

        XCTAssertEqual(pickerRows.count, 3, "Different add-on rows and headers remain available")
        XCTAssertEqual(Set(rowFocusIDs).count, pickerRows.count)
        XCTAssertEqual(StreamPickerListBuilder.firstPlayableIndex(for: first.id, in: pickerRows), 1)
        XCTAssertEqual(
            StreamPickerListBuilder.uniquePlayableSourceIDs(in: pickerRows),
            [first.id],
            "History matching receives one deterministic candidate ID"
        )
        let promoted = StreamPickerListBuilder.promotingPlayableSource(at: 1, in: pickerRows)
        XCTAssertEqual(promoted, [first, unavailableDuplicate, duplicate])
        XCTAssertEqual(
            StreamPickerListBuilder.promotingRowFocusIDs(at: 1, in: rowFocusIDs).first,
            rowFocusIDs[1]
        )

        let enriched = NuvioStream(
            url: first.url, name: "2160p HDR", description: "New metadata", addonName: "B",
            addonLogoURL: "https://example.test/logo.png", isCached: true
        )
        XCTAssertEqual(
            StreamPickerListBuilder.rowFocusIDs(for: [enriched]).first,
            StreamPickerListBuilder.rowFocusIDs(for: [first]).first,
            "Progressive metadata must not change a source row's focus identity"
        )

        let sameAddonDuplicate = NuvioStream(
            url: first.url, name: "1080p", description: nil, addonName: "B"
        )
        let sourceOrder = [first, sameAddonDuplicate]
        let sourceOrderIDs = StreamPickerListBuilder.rowFocusIDs(for: sourceOrder)
        XCTAssertEqual(
            StreamPickerListBuilder.rowFocusIDs(
                for: [sameAddonDuplicate, first],
                inSourceOrder: sourceOrder
            ),
            [sourceOrderIDs[1], sourceOrderIDs[0]],
            "Sorting must preserve duplicate row identities assigned from source order"
        )

        let suiteName = "RecommendedStreamSortTests.\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suiteName)!
        defer { store.removePersistentDomain(forName: suiteName) }
        LastManualSourceStore.remember(
            sourceID: first.id, profileID: "profile", metaID: "movie", type: "movie",
            season: nil, episode: nil, store: store
        )
        let match = LastManualSourceStore.lastPlayedMatch(
            in: StreamPickerListBuilder.uniquePlayableSourceIDs(in: pickerRows),
            profileID: "profile", metaID: "movie", type: "movie",
            season: nil, episode: nil, store: store
        )
        XCTAssertEqual(match?.sourceID, first.id)
    }

    func testPreferAV1SourcesAppliesOnlyWhenHardwareAV1DecodeIsSupported() {
        let fourthGen = AppleTVCapability(
            maxResolution: 2160,
            supportsHDR: true,
            supportsDolbyVision: true,
            supportsHEVCHardwareDecode: true,
            supportsAV1HardwareDecode: true
        )
        let thirdGen = AppleTVCapability(
            maxResolution: 2160,
            supportsHDR: true,
            supportsDolbyVision: true,
            supportsHEVCHardwareDecode: true,
            supportsAV1HardwareDecode: false
        )

        let hevcRemux4K = NuvioStream(
            url: "https://example.test/4k-hevc.mkv",
            name: "Movie 2160p BluRay REMUX HEVC DV | 48 GB",
            description: "x265 Dolby Vision",
            addonName: "Torrentio"
        )
        let av1WebDL4K = NuvioStream(
            url: "https://example.test/4k-av1.mkv",
            name: "Movie 2160p WEB-DL AV1 HDR | 8 GB",
            description: "AV1 10-bit",
            addonName: "Torrentio"
        )
        let av11080p = NuvioStream(
            url: "https://example.test/1080p-av1.mkv",
            name: "Movie 1080p WEB-DL AV1 | 3 GB",
            description: "AV1",
            addonName: "Torrentio"
        )

        // 4th gen with Prefer AV1 Sources ON: 4K AV1 beats 4K HEVC Remux, while 4K HEVC still beats 1080p AV1.
        let qualityOn4thGen = StreamPickerListBuilder.sorted(
            [av11080p, hevcRemux4K, av1WebDL4K],
            by: .quality,
            preferAV1Sources: true,
            capability: fourthGen
        )
        XCTAssertEqual(qualityOn4thGen.map(\.id), [av1WebDL4K.id, hevcRemux4K.id, av11080p.id])

        let recommendedOn4thGen = StreamPickerListBuilder.sorted(
            [av11080p, hevcRemux4K, av1WebDL4K],
            by: .recommended,
            preferAV1Sources: true,
            capability: fourthGen
        )
        XCTAssertEqual(recommendedOn4thGen.map(\.id), [av1WebDL4K.id, hevcRemux4K.id, av11080p.id])

        let autoOn4thGen = StreamPickerListBuilder.automaticStreams(
            streams: [hevcRemux4K, av1WebDL4K],
            sortOption: .quality,
            includeDebrid: false,
            cachedOnly: false,
            preserveAddonStreams: false,
            preferAV1Sources: true,
            capability: fourthGen
        )
        XCTAssertEqual(autoOn4thGen.first?.id, av1WebDL4K.id)

        let smartOn4thGen = SmartPlaybackSelector.bestStream(
            from: [hevcRemux4K, av1WebDL4K],
            qualityPreference: "Highest",
            subtitleLanguages: [],
            shouldMatchSubtitles: false,
            preferAV1Sources: true,
            capability: fourthGen
        )
        XCTAssertEqual(smartOn4thGen?.id, av1WebDL4K.id)

        // 4th gen with Prefer AV1 Sources OFF: higher-quality/larger HEVC Remux stays first.
        let qualityDisabledOn4thGen = StreamPickerListBuilder.sorted(
            [av1WebDL4K, hevcRemux4K],
            by: .quality,
            preferAV1Sources: false,
            capability: fourthGen
        )
        XCTAssertEqual(qualityDisabledOn4thGen.map(\.id), [hevcRemux4K.id, av1WebDL4K.id])

        // <4th gen even with synced Prefer AV1 Sources ON: HEVC stays preferred over AV1.
        let qualityOn3rdGen = StreamPickerListBuilder.sorted(
            [av1WebDL4K, hevcRemux4K],
            by: .quality,
            preferAV1Sources: true,
            capability: thirdGen
        )
        XCTAssertEqual(qualityOn3rdGen.map(\.id), [hevcRemux4K.id, av1WebDL4K.id])

        let smartOn3rdGen = SmartPlaybackSelector.bestStream(
            from: [av1WebDL4K, hevcRemux4K],
            qualityPreference: "Highest",
            subtitleLanguages: [],
            shouldMatchSubtitles: false,
            preferAV1Sources: true,
            capability: thirdGen
        )
        XCTAssertEqual(smartOn3rdGen?.id, hevcRemux4K.id)
    }
}

@MainActor
final class AutomaticPlaybackQueueTests: XCTestCase {
    private func source(_ kind: String, _ quality: Int, _ id: String) -> NuvioStream {
        let link = URL(string: "https://fixture.invalid/\(id)")!
        let news = kind == "Usenet"
        return NuvioStream(
            url: news ? UsenetStreamSpec(nzbURL: link).url.absoluteString : link.absoluteString,
            name: "Sample S01E02 \(quality)p", description: nil,
            addonName: news ? ManagedSource.news.rawValue : ManagedSource.library.rawValue
        )
    }

    private func queue(_ streams: [NuvioStream], excluded: Set<String> = []) -> AutomaticPlaybackQueue {
        let target = StreamEpisodeTarget(season: 1, episode: 2)
        let ranked = StreamPickerListBuilder.automaticStreams(
            streams: streams, sortOption: .quality, includeDebrid: true, cachedOnly: false,
            preserveAddonStreams: false, episodeTarget: target
        )
        return AutomaticPlaybackQueue(ranked, profileID: ProfileSettings.activeProfileID,
                                      metaID: "fixture", subtitle: "S1 · E2", target: target, excluded: excluded)
    }

    private func success(_ stream: NuvioStream) -> AutomaticPlaybackQueue.Result {
        .ready(PreparedNextStream(url: URL(string: stream.id)!, subtitleLine: "S1 · E2",
                                  subtitles: [], sourceID: stream.id))
    }

    func testEpisodeFallbackDoesNotReplaceSavedPriorityOrPromoteOldRelease() async throws {
        let suite = "EpisodePriority." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let preferences = [
            StreamAddonPreference(url: ManagedSource.torboxLibrary.alias, enabled: false),
            StreamAddonPreference(url: ManagedSource.library.alias),
            StreamAddonPreference(url: ManagedSource.news.alias)
        ]
        let saved = String(decoding: try JSONEncoder().encode(preferences), as: UTF8.self)
        store.set(saved, forKey: SettingsKey.streamAddonManifestStates)
        let order = StreamPickerListBuilder.providerOrder(in: store)
        XCTAssertEqual(order, [ManagedSource.library.rawValue, ManagedSource.news.rawValue])

        let first = source("Debrid", 1080, "e2-debrid")
        let backup = source("Usenet", 1080, "e2-usenet")
        let episodeA = queue([first, backup])
        _ = await episodeA.next(token: nil) { self.success($0) }
        XCTAssertEqual(episodeA.selectionToRemember?.id, first.id)
        let replacement = await episodeA.next(token: nil) { self.success($0) }
        XCTAssertEqual(replacement?.sourceID, backup.id)
        XCTAssertNil(episodeA.selectionToRemember)
        let manualRecovery = queue([backup], excluded: [first.id])
        _ = await manualRecovery.next(token: nil) { self.success($0) }
        XCTAssertNil(manualRecovery.selectionToRemember)

        let target = StreamEpisodeTarget(season: 1, episode: 3)
        let debrid = NuvioStream(url: "https://fixture.invalid/e3-debrid", name: "Sample S01E03 1080p",
                                 description: nil, addonName: ManagedSource.library.rawValue, bingeGroup: "debrid")
        let news = NuvioStream(url: source("Usenet", 2160, "e3-usenet").url, name: "Sample S01E03 2160p",
                               description: nil, addonName: ManagedSource.news.rawValue, bingeGroup: "news")
        // Flat discovery (player) and grouped discovery (Details) share the same ranking.
        for grouped in [false, true] {
            let groups = grouped ? [AddonStreamGroup(addonId: "sample", displayName: "Sample",
                                                    streams: [news, debrid], isLoading: false, error: nil)] : []
            for sort in [StreamSortOption.quality, .default, .recommended] {
                let ranked = StreamPickerListBuilder.automaticStreams(
                    streams: [news, debrid], groups: groups, sortOption: sort, includeDebrid: true,
                    cachedOnly: false, preserveAddonStreams: true, episodeTarget: target,
                    providerOrder: StreamPickerListBuilder.providerOrder(in: store),
                    preferredTags: StreamQualityTags.parse(stream: news)
                )
                XCTAssertEqual(ranked.map(\.id), [debrid.id, news.id])
                let episodeB = AutomaticPlaybackQueue(ranked, profileID: ProfileSettings.activeProfileID,
                                                      metaID: "fixture", subtitle: "S1 · E3", target: target)
                let result = await episodeB.next(token: nil) { self.success($0) }
                XCTAssertEqual(result?.sourceID, debrid.id)
                XCTAssertEqual(episodeB.attempts, 1)
                XCTAssertEqual(episodeB.selectionToRemember?.id, debrid.id)
            }
        }
        XCTAssertEqual(store.string(forKey: SettingsKey.streamAddonManifestStates), saved)
        let reversed = StreamPickerListBuilder.automaticStreams(
            streams: [debrid, news], sortOption: .default, includeDebrid: true, cachedOnly: false,
            preserveAddonStreams: true, episodeTarget: target, providerOrder: Array(order.reversed()),
            preferredTags: StreamQualityTags.parse(stream: debrid)
        )
        XCTAssertEqual(reversed.first?.id, news.id)
    }

    func testEitherProviderCanRankFirstAndFailPreparation() async {
        for (best, backup) in [("Usenet", "Debrid"), ("Debrid", "Usenet")] {
            let first = source(best, 2160, "first")
            let second = source(backup, 1080, "second")
            let plan = queue([second, first, first])
            var attempts = [String]()
            let result = await plan.next(token: nil) { stream in
                attempts.append(stream.playbackSourceKind)
                return stream.id == first.id ? .failed : self.success(stream)
            }
            XCTAssertEqual(attempts, [best, backup])
            XCTAssertEqual(result?.sourceID, second.id)
            XCTAssertEqual(result?.subtitleLine, "S1 · E2")
            XCTAssertEqual(plan.attempts, 2)
            XCTAssertNil(plan.selectionToRemember)
        }
    }

    func testStartupFailureUsesRemainingSnapshotAndNeverRestarts() async {
        for (best, backup) in [("Usenet", "Debrid"), ("Debrid", "Usenet")] {
            let first = source(best, 2160, "first")
            let second = source(backup, 1080, "second")
            let plan = queue([second, first, first])
            let initial = await plan.next(token: nil) { self.success($0) }
            XCTAssertEqual(initial?.sourceID, first.id)
            XCTAssertEqual(plan.attempts, 1, "A successful prepare must not start the backup")
            let fallback = await initial?.automaticQueue?.next(token: nil) { self.success($0) }
            XCTAssertEqual(fallback?.sourceID, second.id)
            let exhausted = await plan.next(token: nil) { self.success($0) }
            XCTAssertNil(exhausted)
            XCTAssertEqual(plan.attempts, 2)
        }
    }

    func testTimeoutExclusionsAndExhaustionAreBounded() async {
        let excluded = source("Debrid", 2160, "excluded")
        let slow = source("Debrid", 1080, "slow")
        let news = (1...3).map { source("Usenet", 720, "news-\($0)") }
        let plan = queue([excluded, slow] + news, excluded: [excluded.id])
        let result = await plan.next(token: nil, timeout: .milliseconds(50)) { stream in
            XCTAssertNotEqual(stream.id, excluded.id)
            if stream.id == slow.id { try? await Task.sleep(for: .seconds(10)) }
            return .failed
        }
        XCTAssertNil(result)
        XCTAssertEqual(plan.attempts, 3, "One slow request and at most two indexer grabs")
    }

    func testCancellationAndProfileMismatchDoNotStartAnyProvider() async {
        let stream = source("Debrid", 1080, "sample")
        let plan = queue([stream])
        let task = Task { @MainActor in
            await plan.next(token: nil) { self.success($0) }
        }
        task.cancel()
        let result = await task.value
        XCTAssertNil(result)
        XCTAssertEqual(plan.attempts, 0)
        let other = AutomaticPlaybackQueue([stream], profileID: UUID().uuidString,
                                           metaID: "fixture", subtitle: "", target: nil)
        let mismatched = await other.next(token: nil) { self.success($0) }
        XCTAssertNil(mismatched)
        XCTAssertEqual(other.attempts, 0)
    }

    func testRateLimitedResolverDoesNotBlockIndependentUsenet() async {
        let torrents = (1...2).map { index in
            NuvioStream(url: nil, name: "Sample S01E02 2160p", description: nil, addonName: "Fixture",
                        infoHash: String(repeating: String(index), count: 40))
        }
        let backup = source("Usenet", 1080, "backup")
        let plan = queue(torrents + [backup])
        let result = await plan.next(token: nil) { stream in
            stream.isDebridResolvable ? .rateLimited : self.success(stream)
        }
        XCTAssertEqual(result?.sourceID, backup.id)
        XCTAssertEqual(plan.attempts, 2)
    }
}
