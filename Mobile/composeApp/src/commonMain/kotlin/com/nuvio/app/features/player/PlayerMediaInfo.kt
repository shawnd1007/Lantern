package com.nuvio.app.features.player

data class PlayerMediaInfo(
    val videoCodec: String? = null,
    val videoWidth: Int? = null,
    val videoHeight: Int? = null,
    val videoFrameRate: Float? = null,
    val videoBitrate: Int? = null,
    val audioCodec: String? = null,
    val audioChannels: Int? = null,
    val audioSampleRate: Int? = null,
    val audioProfiles: List<String> = emptyList(),
    val hdr: List<String> = emptyList(),
    val bitDepth: Int? = null,
    val decoder: String? = null,
    val decoderDrops: Int? = null,
    val displayDrops: Int? = null,
    val bufferedSeconds: Double? = null,
    val displayRate: Double? = null,
    val colorPrimaries: String? = null,
    val outputChannels: String? = null,
    val renderSize: String? = null,
)

internal fun mpvMediaInfo(property: (String) -> String?): PlayerMediaInfo =
    PlayerMediaInfo(
        videoCodec = property("current-tracks/video/codec")?.let(::mpvCodecLabel),
        videoWidth = property("video-params/w")?.toIntOrNull()?.takeIf { it > 0 },
        videoHeight = property("video-params/h")?.toIntOrNull()?.takeIf { it > 0 },
        videoFrameRate = property("container-fps")?.toFloatOrNull()?.takeIf { it > 0f },
        videoBitrate = property("video-bitrate")?.toDoubleOrNull()?.toInt()?.takeIf { it > 0 },
        audioCodec = property("current-tracks/audio/codec")?.let(::mpvCodecLabel),
        audioChannels = property("audio-params/channel-count")?.toIntOrNull()?.takeIf { it > 0 },
        audioSampleRate = property("audio-params/samplerate")?.toIntOrNull()?.takeIf { it > 0 },
        audioProfiles = listOfNotNull(property("current-tracks/audio/codec-profile")),
        hdr = buildList {
            if (!property("current-tracks/video/dolby-vision-profile").isNullOrBlank()) add("DV")
            when (property("video-params/gamma")) {
                "pq" -> add("HDR10")
                "hlg" -> add("HLG")
            }
        },
        decoder = property("hwdec-current")?.let { if (it == "no") "Software" else it },
        decoderDrops = property("decoder-frame-drop-count")?.toIntOrNull(),
        displayDrops = property("frame-drop-count")?.toIntOrNull(),
        bufferedSeconds = property("demuxer-cache-duration")?.toDoubleOrNull()?.takeIf { it.isFinite() && it >= 0 },
        displayRate = property("display-fps")?.toDoubleOrNull()?.takeIf { it.isFinite() && it > 0 },
        colorPrimaries = property("video-params/primaries"),
        outputChannels = property("audio-out-params/hr-channels") ?: property("audio-out-params/channels"),
        renderSize = property("osd-width")?.toIntOrNull()?.takeIf { it > 0 }?.let { width ->
            property("osd-height")?.toIntOrNull()?.takeIf { it > 0 }?.let { height -> "$width × $height" }
        },
        bitDepth = property("video-params/pixelformat")?.let(::mpvBitDepth),
    )

private fun mpvBitDepth(pixelFormat: String): Int? = when {
    pixelFormat.contains("12") -> 12
    pixelFormat.contains("10") -> 10
    else -> null
}

private fun mpvCodecLabel(codec: String): String? =
    when (val c = codec.trim().lowercase()) {
        "" -> null
        "h264" -> "AVC"
        "ac3" -> "AC-3"
        "eac3" -> "E-AC-3"
        "truehd" -> "TrueHD"
        "opus" -> "Opus"
        "vorbis" -> "Vorbis"
        "dts" -> "DTS"
        else -> when {
            c.startsWith("pcm") -> "PCM"
            else -> codec.trim().uppercase()
        }
    }
