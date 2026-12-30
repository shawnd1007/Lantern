package com.nuvio.app.features.library

import com.nuvio.app.features.home.MetaPreview
import com.nuvio.app.features.watchprogress.ContinueWatchingClickAction
import com.nuvio.app.features.watchprogress.ContinueWatchingItem
import com.nuvio.app.features.watchprogress.ContinueWatchingPreferencesUiState
import kotlin.test.Test
import kotlin.test.assertEquals

class LibraryWatchingContentTest {
    private fun media(id: String, nextUp: Boolean = false) = ContinueWatchingItem(
        parentMetaId = id,
        parentMetaType = "series",
        videoId = "$id:1:2",
        title = id,
        subtitle = "",
        imageUrl = null,
        isNextUp = nextUp,
        resumePositionMs = 0,
        durationMs = 0,
        progressFraction = 0f,
    )

    @Test
    fun libraryUsesViewingTimeEvenForPremiereAlertsAndUpcomingTitles() {
        val alert = media("new", nextUp = true).copy(isReleaseAlert = true, released = "2030-05-01")
        val entries = libraryWatchingEntries(
            listOf(alert, media("unknown"), media("beta"), media("alpha")),
            mapOf("beta" to 800L, "alpha" to 800L, "new" to 200L),
        )
        assertEquals(listOf("alpha", "beta", "new", "unknown"), entries.map { it.id })
        assertEquals(listOf(800L, 800L, 200L, 0L), entries.map { it.watchedAt })
        assertEquals(alert, entries[2].item)
    }

    @Test
    fun clockHandlesSkewAndElapsedBoundaries() {
        val now = 500_000_000L
        assertEquals("Just now", lastWatchedLabel(now + 500, now))
        assertEquals("1 min ago", lastWatchedLabel(now - 60_000, now))
        assertEquals("1 hr ago", lastWatchedLabel(now - 3_600_000, now))
        assertEquals("1 day ago", lastWatchedLabel(now - 86_400_000, now))
        assertEquals("2 days ago", lastWatchedLabel(now - 172_800_000, now))
    }

    @Test
    fun upcomingEpisodesDefaultToDetails() {
        assertEquals(ContinueWatchingClickAction.DETAILS_FOR_UPCOMING, ContinueWatchingPreferencesUiState().clickAction)
    }

    @Test
    fun serverShelfSupportsTitleAndNewestLeavingUndatedItemsLast() {
        val items = listOf(
            MetaPreview(id = "2", type = "movie", name = "Beta", releaseInfo = "1999"),
            MetaPreview(id = "1", type = "movie", name = "Alpha"),
            MetaPreview(id = "3", type = "movie", name = "Gamma", rawReleaseDate = "2025-07-12"),
        )
        assertEquals(listOf("1", "2", "3"), sortServerItems(items, ServerShelfSort.TITLE).map { it.id })
        assertEquals(listOf("3", "2", "1"), sortServerItems(items, ServerShelfSort.NEWEST).map { it.id })
    }
}
