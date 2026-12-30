package com.nuvio.app.features.streams

import com.nuvio.app.features.player.PlayerSettingsUiState
import com.nuvio.app.features.player.nextSourceFallbackCandidate
import com.nuvio.app.features.player.playerSourceIdentityKey
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class AutomaticSourcesTest {
    private fun source(provider: String, label: String, path: String = label) = StreamItem(
        addonName = provider,
        addonId = provider,
        name = label,
        url = "https://example.invalid/$path",
    )

    private fun ranked(rows: List<StreamItem>, mode: StreamAutoPlayMode = StreamAutoPlayMode.BEST_QUALITY) =
        StreamAutoPlaySelector.evaluateAutoPlayStream(
            streams = rows,
            mode = mode,
            regexPattern = "",
            source = StreamAutoPlaySource.ALL_SOURCES,
            installedAddonNames = emptySet(),
            selectedAddons = emptySet(),
            selectedPlugins = emptySet(),
            season = 1,
            episode = 2,
        ).readyStreams

    @Test
    fun evidenceOutranksQualityAndExcludesMismatchedEpisodes() {
        val unknown = source("A", "2160p")
        val wrong = source("B", "S01E020 4K")
        val confirmed = source("C", "1x02 720p")
        val full = source("D", "Season 1 Episode 2 1080p")
        val rows = listOf(unknown, wrong, confirmed, full)
        assertEquals(listOf(full, confirmed, unknown), ranked(rows))
        assertEquals(emptyList(), ranked(rows, StreamAutoPlayMode.MANUAL))
        assertEquals(emptyList(), ranked(listOf(wrong)))
    }

    @Test
    fun rangesAndOpaqueTicketsAreUnknownAndFilenameWins() {
        for (label in listOf("Show S01E02-E03", "1x01-1x02", "Season 1 Pack S01E02", "S01E02 S01E03")) {
            assertEquals(EpisodeEvidence.UNKNOWN, source("A", label).episodeEvidence(1, 2))
        }
        val opaque = source("A", "1080p", "token?file=S01E03.mkv")
        assertEquals(EpisodeEvidence.UNKNOWN, opaque.episodeEvidence(1, 2))
        val file = source("A", "1080p", "Title%20S01E02.mkv?token=S01E03")
        assertEquals(EpisodeEvidence.CONFIRMED, file.episodeEvidence(1, 2))
        val mismatch = file.copy(behaviorHints = StreamBehaviorHints(filename = "Title.S01E03.mkv"))
        assertEquals(EpisodeEvidence.MISMATCH, mismatch.episodeEvidence(1, 2))
    }

    @Test
    fun eitherProviderCanFailWithoutRestartingDiscovery() {
        for ((first, second) in listOf("Usenet" to "Debrid", "Debrid" to "Usenet")) {
            val high = source(first, "2160p", "high")
            val medium = source(second, "1080p", "medium")
            val queue = ranked(listOf(medium, high, high))
            val original = requireNotNull(queue.automaticHead())
            assertEquals(first, original.addonName)
            val rest = requireNotNull(original.automaticPlan).remaining
            assertEquals(listOf(medium), rest)
            fun next(tried: Set<String>) = nextSourceFallbackCandidate(
                streams = queue,
                settings = PlayerSettingsUiState(streamAutoPlayMode = StreamAutoPlayMode.BEST_QUALITY),
                triedKeys = tried,
                failedAddonId = first,
                failedInfoHash = null,
                installedAddonNames = setOf(first, second),
                debridEnabled = false,
                activeResolverProviderId = null,
                season = 1,
                episode = 2,
            )
            val failed = setOfNotNull(original.playerSourceIdentityKey())
            assertEquals(medium, next(failed))
            assertNull(next(failed + requireNotNull(medium.playerSourceIdentityKey())))
            assertEquals(emptyList(), rest.automaticHead()?.automaticPlan?.remaining)
        }
    }

    @Test
    fun atMostTwoDistinctNzbsInEveryAutomaticQueue() {
        val news = (1..3).map { source("Usenet", "1080p", "n$it") }
        val other = source("Debrid", "720p")
        for (mode in listOf(StreamAutoPlayMode.BEST_QUALITY, StreamAutoPlayMode.FIRST_STREAM)) {
            val queue = ranked(listOf(news.first()) + news + other, mode)
            assertEquals(news.take(2) + other, queue)
        }
    }
}
