import XCTest
@testable import NuvioTV

final class ContinueWatchingIdentityTests: XCTestCase {
    private func row(
        id: String,
        imdb: String = "tt7000001",
        date: TimeInterval,
        upNext: Bool = false
    ) -> ContinueWatchingItem {
        ContinueWatchingItem(
            meta: NuvioMeta(id: id, name: "Identity fixture", imdbId: imdb, type: "series"),
            streamUrl: "",
            position: 100,
            duration: 1_800,
            lastWatchedAt: Date(timeIntervalSince1970: date),
            season: 1,
            episode: 2,
            isUpNext: upNext
        )
    }

    func testResolvedAliasesKeepNewestPlaybackInEitherOrder() {
        let older = row(id: "simkl:7001", date: 10)
        let newer = row(id: "tt7000001", date: 20)
        for input in [[older, newer], [newer, older]] {
            let result = ContinueWatchingBuilder.deduplicatingResolvedIdentities(input)
            XCTAssertEqual(result.count, 1)
            XCTAssertEqual(result.first?.meta.id, newer.meta.id)
        }
    }

    func testRealPlaybackWinsOverNewerUpNextAlias() {
        let playback = row(id: "simkl:7001", date: 10)
        let seed = row(id: "tt7000001", date: 20, upNext: true)
        for input in [[playback, seed], [seed, playback]] {
            let result = ContinueWatchingBuilder.deduplicatingResolvedIdentities(input)
            XCTAssertEqual(result.count, 1)
            XCTAssertEqual(result.first?.isUpNextEntry, false)
        }
    }

    func testDistinctKnownIdentitiesWithSameTitleRemainSeparate() {
        let first = row(id: "tt7000001", date: 10)
        let second = row(id: "tt7000002", imdb: "tt7000002", date: 20)
        XCTAssertEqual(
            ContinueWatchingBuilder.deduplicatingResolvedIdentities([first, second]).count,
            2
        )
    }

    func testPersistedFirstPageAliasCannotResurrectAfterRemoval() {
        let persisted = row(id: "tt7000001", date: 10)
        let laterAlias = row(id: "simkl:7001", date: 20)
        let memory = ContinueWatchingBuilder.memoryOnlyItems(
            from: [laterAlias],
            persistedItemIDs: [persisted.meta.id],
            persistedItems: [persisted]
        )
        XCTAssertTrue(memory.isEmpty)
        XCTAssertTrue(ContinueWatchingBuilder.mergeMemoryOnlyItems(memory, with: []).isEmpty)
    }

    func testCurrentStoreWinsAcrossAliasesEvenWhenMemoryIsNewer() {
        let stored = row(id: "tt7000001", date: 10)
        let memory = row(id: "simkl:7001", date: 20)
        let result = ContinueWatchingBuilder.mergeMemoryOnlyItems([memory], with: [stored])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.meta.id, stored.meta.id)
        XCTAssertEqual(result.first?.lastWatchedAt, stored.lastWatchedAt)
    }

    func testResumeCardRetainsEpisodeAndProgressAcrossRelaunch() throws {
        let item = ContinueWatchingItem(
            meta: NuvioMeta(id: "tt7000001", name: "Night Shift", type: "series"),
            streamUrl: "", position: 600, duration: 1800, lastWatchedAt: Date(),
            season: 2, episode: 5, episodeTitleOverride: "Daybreak",
            episodeThumbnailOverride: "https://example.org/still.jpg"
        )
        let restored = try JSONDecoder().decode(ContinueWatchingItem.self, from: JSONEncoder().encode(item))
        let card = TVResumeCard(restored)
        XCTAssertEqual(card.title, "Night Shift")
        XCTAssertEqual(card.episode, "S02 E05")
        XCTAssertEqual(card.episodeTitle, "Daybreak")
        XCTAssertEqual(restored.progress, 1.0 / 3, accuracy: 0.001)
        XCTAssertEqual(restored.resumePosition, 600)
        XCTAssertEqual(restored.episodeArtworkURL, item.episodeArtworkURL)
    }

    func testResumeCardsDistinguishMoviesFromMissingEpisodeMetadata() {
        func card(_ type: String) -> TVResumeCard {
            TVResumeCard(ContinueWatchingItem(
                meta: NuvioMeta(id: "tt7000001", name: "Evening", type: type),
                streamUrl: "", position: 90, duration: 0, lastWatchedAt: Date()
            ))
        }
        XCTAssertNil(card("movie").episode)
        XCTAssertEqual(card("movie").title, "Evening")
        XCTAssertNotNil(card("series").episode)
        XCTAssertNil(card("series").episodeTitle)
        XCTAssertEqual(TVResumeCard(row(id: "tt7000001", date: 1, upNext: true)).episode, "S01 E02")
    }
}
