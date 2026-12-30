package com.nuvio.app.features.library

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.nuvio.app.core.ui.ScreenActivityEffect
import com.nuvio.app.features.home.components.ContinueWatchingCard
import com.nuvio.app.features.home.components.HomeEmptyStateCard
import com.nuvio.app.features.watchprogress.ContinueWatchingItem
import com.nuvio.app.features.watchprogress.ContinueWatchingPreferencesUiState
import kotlinx.coroutines.delay
import nuvio.composeapp.generated.resources.Res
import nuvio.composeapp.generated.resources.compose_settings_page_continue_watching
import org.jetbrains.compose.resources.stringResource

internal data class LibraryWatchingEntry(val item: ContinueWatchingItem, val id: String, val watchedAt: Long)

internal fun libraryWatchingEntries(
    items: List<ContinueWatchingItem>,
    lastWatchedById: Map<String, Long>,
): List<LibraryWatchingEntry> = items.map { item ->
    val id = item.parentMetaId.ifBlank { item.videoId }
    LibraryWatchingEntry(item, id, lastWatchedById[id] ?: 0L)
}.sortedWith(compareByDescending<LibraryWatchingEntry> { it.watchedAt }.thenBy { it.id })

internal fun LazyListScope.libraryWatchingContent(
    entries: List<LibraryWatchingEntry>,
    preferences: ContinueWatchingPreferencesUiState,
    columns: Int,
    onClick: ((ContinueWatchingItem) -> Unit)?,
    onLongPress: ((ContinueWatchingItem) -> Unit)?,
) {
    if (entries.isEmpty()) {
        item {
            HomeEmptyStateCard(
                title = stringResource(Res.string.compose_settings_page_continue_watching),
                message = "Start a movie or show to pick up where you left off.",
                modifier = Modifier.padding(horizontal = 16.dp),
            )
        }
        return
    }
    items(entries.chunked(columns), key = { "watching-row:${it.first().id}" }) { row ->
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            row.forEach { entry ->
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    ContinueWatchingCard(
                        item = entry.item,
                        useEpisodeThumbnails = preferences.useEpisodeThumbnails,
                        blurNextUp = preferences.blurNextUp,
                        onClick = onClick?.let { action -> { action(entry.item) } },
                        onLongClick = onLongPress?.let { action -> { action(entry.item) } },
                        fillWidth = true,
                    )
                    if (entry.watchedAt > 0L) LastWatched(entry.watchedAt)
                }
            }
            repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
        }
    }
}

@Composable
private fun LastWatched(watchedAt: Long) {
    var now by remember { mutableStateOf(LibraryClock.nowEpochMs()) }
    ScreenActivityEffect(Unit) { active ->
        if (!active) return@ScreenActivityEffect
        while (true) {
            now = LibraryClock.nowEpochMs()
            delay(60_000L)
        }
    }
    val tint = MaterialTheme.colorScheme.onSurfaceVariant
    Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.Schedule, contentDescription = "Last watched", tint = tint, modifier = Modifier.size(14.dp))
        Text(lastWatchedLabel(watchedAt, now), color = tint, style = MaterialTheme.typography.labelMedium)
    }
}

internal fun lastWatchedLabel(watchedAt: Long, now: Long): String {
    val minutes = (now - watchedAt).coerceAtLeast(0L) / 60_000
    return when {
        minutes < 1 -> "Just now"
        minutes < 60 -> "$minutes min ago"
        minutes < 1_440 -> "${minutes / 60} hr ago"
        minutes < 2_880 -> "1 day ago"
        else -> "${minutes / 1_440} days ago"
    }
}
