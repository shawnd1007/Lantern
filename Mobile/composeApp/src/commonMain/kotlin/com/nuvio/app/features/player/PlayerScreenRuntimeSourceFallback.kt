package com.nuvio.app.features.player

import co.touchlab.kermit.Logger
import com.nuvio.app.features.addons.AddonRepository
import com.nuvio.app.features.addons.enabledAddons
import com.nuvio.app.features.debrid.DebridSettingsRepository
import com.nuvio.app.features.debrid.DirectDebridPlayableResult
import com.nuvio.app.features.debrid.DirectDebridPlaybackResolver
import com.nuvio.app.features.streams.StreamAutoPlaySelector
import com.nuvio.app.features.streams.StreamItem
import com.nuvio.app.features.streams.AutomaticSourcePlan
import com.nuvio.app.features.streams.MAX_AUTOMATIC_NZBS
import com.nuvio.app.features.streams.isUsenetSource
import com.nuvio.app.features.streams.EpisodeEvidence
import com.nuvio.app.features.streams.episodeEvidence
import com.nuvio.app.features.profiles.ProfileRepository
import com.nuvio.app.features.servers.ServerPlayback
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withTimeoutOrNull
import com.nuvio.app.isIos
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private const val SOURCE_FALLBACK_POLL_COUNT = 30
private const val SOURCE_FALLBACK_POLL_INTERVAL_MS = 500L

private const val EXHAUSTED = "No eligible source could play. Choose another source or check your providers."
private val log = Logger.withTag("PlayerSourceFallback")

/**
 * Plays [stream] at [url] in place of the current source. Before playback has started the
 * pending resume position is kept, otherwise playback continues from the current position.
 */
internal fun PlayerScreenRuntime.playReplacementSource(stream: StreamItem, url: String, videoId: String) {
    if (playerSettingsUiState.streamReuseLastLinkEnabled) {
        saveDirectStreamForReuse(stream, url, videoId, activeSeasonNumber, activeEpisodeNumber)
    }
    if (activeSourceUrl == autoSelectedSourceUrl) autoSelectedSourceUrl = url
    if (initialLoadCompleted) {
        activeInitialPositionMs = playbackSnapshot.positionMs.coerceAtLeast(0L)
        activeInitialProgressFraction = null
    }
    flushWatchProgress()
    stopActiveP2pStream()
    externalSubtitles = stream.externalSubtitles
    activeSourceUrl = url
    activeSourceAudioUrl = null
    activeSourceHeaders = sanitizePlaybackHeaders(stream.behaviorHints.proxyHeaders?.request)
    activeSourceResponseHeaders = sanitizePlaybackResponseHeaders(stream.behaviorHints.proxyHeaders?.response)
    activeStreamType = stream.streamType
    activeSourceIdentityKey = stream.playerSourceIdentityKey() ?: activeSourceIdentityKey
    activeSourceFilename = stream.behaviorHints.filename
    activeStreamTitle = stream.streamLabel
    activeStreamSubtitle = stream.streamSubtitle
    activeStreamFilename = streamPlaybackFilename(stream, url)
    activeProviderName = stream.addonName
    activeProviderAddonId = stream.addonId
    activeStream = stream
    currentStreamBingeGroup = stream.behaviorHints.bingeGroup
    activeSubtitleExtras = SubtitleRequestExtras.from(stream.behaviorHints, url)
    currentStreamFilename = stream.behaviorHints.filename
    currentStreamInfoHash = stream.infoHash
    showSourcesPanel = false
    controlsVisible = true
}

/** Shows [message] as the playback error unless the next matching source is tried instead. */
internal fun PlayerScreenRuntime.showErrorUnlessSourceFallback(message: String?) {
    if (tryFallbackToNextSourceAfterError(message)) return
    errorMessage = message
    controlsVisible = !playerControlsLocked
}

/**
 * When the auto-selected source fails before playback starts, quietly plays the next source that
 * auto source selection would pick, up to the configured number of further sources. It never
 * applies to a source the user picked, and it excludes the engine switch on error.
 *
 * Returns `true` when a fallback was started and the error must not be shown yet.
 */
internal fun PlayerScreenRuntime.tryFallbackToNextSourceAfterError(message: String?): Boolean {
    if (sourceFallbackJob?.isActive == true) return true
    val settings = playerSettingsUiState
    if (!settings.streamAutoPlayFallbackActive) return false
    if (!isIos && settings.autoSwitchPlaybackEngineOnError) return false
    if (initialLoadCompleted) return false
    val failedUrl = activeSourceUrl
    if (failedUrl.isBlank() || failedUrl != autoSelectedSourceUrl) return false
    if (sourceFallbackAttempts >= settings.streamAutoPlayFallbackMaxSources) {
        if (!isIos) return false
        removeFailedStreamFromCache()
        errorMessage = EXHAUSTED
        controlsVisible = !playerControlsLocked
        return true
    }
    val videoId = activeVideoId ?: return false

    activeStream?.playerSourceIdentityKey()?.let(sourceFallbackTriedKeys::add)
    sourceFallbackTriedKeys.add("url:$failedUrl")
    if (activeStream?.isUsenetSource == true) usenetAttempts.add(failedUrl)
    val snapshot = activeStream?.automaticPlan?.remaining
    val failedInfoHash = activeStream?.p2pInfoHash ?: currentStreamInfoHash
    val failedAddonId = activeProviderAddonId
    val season = activeSeasonNumber
    val episode = activeEpisodeNumber
    errorMessage = null

    fun stillCurrent() = activeSourceUrl == failedUrl && autoSelectedSourceUrl == failedUrl &&
        activeVideoId == videoId && !initialLoadCompleted && profileId == ProfileRepository.activeProfileId
    sourceFallbackJob = scope.launch {
        var resolverUnavailable = false
        try {
            // Joins the shared source search, so results the stream screen already found are reused.
            if (snapshot == null) PlayerStreamsRepository.loadSources(
                type = contentType ?: parentMetaType,
                videoId = videoId,
                season = season,
                episode = episode,
            )
            var polls = 0
            while (sourceFallbackAttempts < playerSettingsUiState.streamAutoPlayFallbackMaxSources) {
                if (!stillCurrent()) return@launch
                val state = PlayerStreamsRepository.sourceState.value
                val candidates = (snapshot ?: state.groups.flatMap { it.streams }).filterNot {
                    (it.isUsenetSource && usenetAttempts.size >= MAX_AUTOMATIC_NZBS) ||
                        (resolverUnavailable && DirectDebridPlaybackResolver.shouldResolveToPlayableStream(it))
                }
                val next = nextSourceFallbackCandidate(
                    streams = candidates,
                    season = season, episode = episode,
                    settings = playerSettingsUiState,
                    triedKeys = sourceFallbackTriedKeys,
                    failedAddonId = failedAddonId,
                    failedInfoHash = failedInfoHash,
                )
                if (next == null) {
                    val searchDone = state.emptyStateReason != null || (!state.isAnyLoading && state.groups.isNotEmpty())
                    if (snapshot != null || searchDone || polls >= SOURCE_FALLBACK_POLL_COUNT) break
                    delay(SOURCE_FALLBACK_POLL_INTERVAL_MS)
                    polls++
                    continue
                }
                next.playerSourceIdentityKey()?.let(sourceFallbackTriedKeys::add)
                if (next.isUsenetSource) next.playableDirectUrl?.let(usenetAttempts::add)
                sourceFallbackAttempts++

                val resolved = try {
                    withTimeoutOrNull(45_000L) {
                        if (next.needsServerPreparation) DirectDebridPlayableResult.Success(ServerPlayback.prepare(next))
                        else DirectDebridPlaybackResolver.resolveToPlayableStream(next, season, episode)
                    }
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    DirectDebridPlayableResult.Error
                }
                if (resolved == DirectDebridPlayableResult.MissingApiKey ||
                    (resolved == null && DirectDebridPlaybackResolver.shouldResolveToPlayableStream(next))
                ) resolverUnavailable = true
                val playable = (resolved as? DirectDebridPlayableResult.Success)?.stream ?: continue
                val url = playable.playableDirectUrl ?: continue
                if (!stillCurrent()) {
                    if (playable.serverTarget != null) ServerPlayback.stop(url)
                    return@launch
                }
                if ((url != next.playableDirectUrl && "url:$url" in sourceFallbackTriedKeys) ||
                    playable.episodeEvidence(season, episode) == EpisodeEvidence.MISMATCH
                ) {
                    if (playable.serverTarget != null) ServerPlayback.stop(url)
                    continue
                }
                log.i { "Trying another automatic source after a startup failure" }
                val plan = snapshot?.let { AutomaticSourcePlan(candidates.filterNot { it == next }) }
                if (snapshot == null) PlayerStreamsRepository.stopSourcesLoading()
                playReplacementSource(playable.copy(automaticPlan = plan), url, videoId)
                return@launch
            }
        } finally {
            if (snapshot == null && stillCurrent()) PlayerStreamsRepository.stopSourcesLoading()
        }
        if (!stillCurrent()) return@launch
        // The last source that failed may have been saved for reuse.
        removeFailedStreamFromCache()
        errorMessage = if (isIos) EXHAUSTED else message
        controlsVisible = !playerControlsLocked
    }
    return true
}

/**
 * The best stream auto source selection would pick from [streams], leaving out the sources
 * already tried and other copies of the torrent that failed.
 */
internal fun nextSourceFallbackCandidate(
    streams: List<StreamItem>,
    settings: PlayerSettingsUiState,
    triedKeys: Set<String>,
    failedAddonId: String?,
    failedInfoHash: String?,
    installedAddonNames: Set<String> = AddonRepository.uiState.value.addons.enabledAddons().map { it.displayTitle }.toSet(),
    debridEnabled: Boolean = DebridSettingsRepository.snapshot().canResolvePlayableLinks,
    activeResolverProviderId: String? = DebridSettingsRepository.snapshot().activeResolverProviderId,
    season: Int? = null, episode: Int? = null,
): StreamItem? {
    val untried = streams.filterNot { stream ->
        val key = stream.playerSourceIdentityKey()
        (key != null && key in triedKeys) || "url:${stream.playableDirectUrl}" in triedKeys ||
            (failedInfoHash != null && stream.addonId == failedAddonId &&
                stream.p2pInfoHash.equals(failedInfoHash, ignoreCase = true))
    }
    return StreamAutoPlaySelector.evaluateAutoPlayStream(
        streams = untried,
        season = season, episode = episode,
        mode = settings.streamAutoPlayMode,
        regexPattern = settings.streamAutoPlayRegex,
        source = settings.streamAutoPlaySource,
        installedAddonNames = installedAddonNames,
        selectedAddons = settings.streamAutoPlaySelectedAddons,
        selectedPlugins = settings.streamAutoPlaySelectedPlugins,
        debridEnabled = debridEnabled,
        activeResolverProviderId = activeResolverProviderId,
    ).readyStreams.firstOrNull()
}
