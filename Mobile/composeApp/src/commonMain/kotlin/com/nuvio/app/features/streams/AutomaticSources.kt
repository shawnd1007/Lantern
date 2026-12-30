package com.nuvio.app.features.streams

import io.ktor.http.decodeURLPart

// Only the selected stream carries a plan. The alternatives are original,
// unprepared rows, so there is no recursive graph or persisted provider state.
class AutomaticSourcePlan internal constructor(internal val remaining: List<StreamItem>)

internal fun List<StreamItem>.automaticHead(): StreamItem? =
    firstOrNull()?.copy(automaticPlan = AutomaticSourcePlan(drop(1)))

internal const val MAX_AUTOMATIC_NZBS = 2

internal val StreamItem.isUsenetSource: Boolean
    get() = addonName.equals("Usenet", ignoreCase = true) || addonId.startsWith("addon:ember.usenet:", ignoreCase = true)

internal fun List<StreamItem>.distinctAutomaticSources(): List<StreamItem> {
    val seen = mutableSetOf<String>()
    var grabs = 0
    return filter { stream ->
        val key = stream.playableDirectUrl?.let { "url:$it" }
            ?: stream.p2pInfoHash?.let { "torrent:$it:${stream.p2pFileIdx ?: -1}" }
        (key == null || seen.add(key)) && (!stream.isUsenetSource || ++grabs <= MAX_AUTOMATIC_NZBS)
    }
}

internal enum class EpisodeEvidence { CONFIRMED, UNKNOWN, MISMATCH }

private val episodeTokens = listOf(
    Regex("""(?i)(?<![a-z0-9])s(\d{1,2})[\s._-]*e(\d{1,3})(?![a-z0-9])"""),
    Regex("""(?i)(?<![a-z0-9])(\d{1,2})x(\d{1,3})(?![a-z0-9])"""),
    Regex("""(?i)\bseason[\s._-]*(\d{1,2})[\s._-]*(?:episode|ep)[\s._-]*(\d{1,3})(?!\d)"""),
    Regex("""(?i)(?<![a-z0-9])tt\d+:(\d{1,2}):(\d{1,3})(?![a-z0-9])"""),
)
private val packTokens = listOf(
    Regex("""(?i)\b(?:series|season)\s*(?:\d+\s*)?(?:pack|collection)\b"""),
    Regex("""(?i)\b(?:episodes?|eps?)\s*\d+\s*[-–&,+]\s*\d+"""),
    Regex("""(?i)(?<![a-z0-9])s\d{1,2}\s*[-–]\s*s?\d{1,2}(?![a-z0-9])"""),
    Regex("""(?i)(?<![a-z0-9])s\d{1,2}e\d{1,3}\s*[-–,/+&]\s*e?\d{1,3}(?![a-z0-9])"""),
    Regex("""(?i)(?<![a-z0-9])\d{1,2}x\d{1,3}\s*[-–]\s*(?:\d{1,2}x)?\d{1,3}(?![a-z0-9])"""),
)
private val mediaSuffix = Regex("""(?i)\.(mkv|mp4|m4v|avi|mov|ts|webm|m3u8|mpd)$""")

// A pack, conflicting labels or an opaque ticket have no definite episode.
// Never infer an episode from a signed query string or a directory name.
internal fun StreamItem.episodeEvidence(season: Int?, episode: Int?): EpisodeEvidence {
    if (season == null || episode == null) return EpisodeEvidence.UNKNOWN
    fun classify(label: String): EpisodeEvidence? {
        if (packTokens.any { it.containsMatchIn(label) }) return EpisodeEvidence.UNKNOWN
        val tags = episodeTokens.flatMap { pattern ->
            pattern.findAll(label).map { it.groupValues[1].toInt() to it.groupValues[2].toInt() }
        }.distinct()
        return when {
            tags.isEmpty() -> null
            tags.size > 1 -> EpisodeEvidence.UNKNOWN
            tags.first() == (season to episode) -> EpisodeEvidence.CONFIRMED
            else -> EpisodeEvidence.MISMATCH
        }
    }
    behaviorHints.filename?.substringAfterLast('/')?.substringAfterLast('\\')?.let { classify(it) }?.let { return it }
    classify(listOfNotNull(name, title, description).joinToString("\n"))?.let { return it }
    val last = url?.substringBefore('?')?.substringBefore('#')?.substringAfterLast('/') ?: return EpisodeEvidence.UNKNOWN
    val filename = runCatching { last.decodeURLPart() }.getOrDefault(last)
    return if (mediaSuffix.containsMatchIn(filename)) classify(filename) ?: EpisodeEvidence.UNKNOWN else EpisodeEvidence.UNKNOWN
}

internal fun List<StreamItem>.eligibleAutomaticSources(season: Int?, episode: Int?): List<StreamItem> {
    val confirmed = mutableListOf<StreamItem>()
    val unknown = mutableListOf<StreamItem>()
    for (stream in this) {
        if (StreamAutoPlaySelector.qualityRank(stream) < 0) continue
        when (stream.episodeEvidence(season, episode)) {
            EpisodeEvidence.CONFIRMED -> confirmed.add(stream)
            EpisodeEvidence.UNKNOWN -> unknown.add(stream)
            EpisodeEvidence.MISMATCH -> Unit
        }
    }
    return confirmed + unknown
}
