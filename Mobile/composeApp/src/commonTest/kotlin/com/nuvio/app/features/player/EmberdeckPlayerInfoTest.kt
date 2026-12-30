package com.nuvio.app.features.player

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class EmberdeckPlayerInfoTest {
    @Test
    fun reportsAvailablePlaybackMeasurements() {
        val properties = mapOf(
            "hwdec-current" to "videotoolbox",
            "demuxer-cache-duration" to "5.5",
            "decoder-frame-drop-count" to "4",
            "frame-drop-count" to "2",
            "display-fps" to "59.94",
            "osd-width" to "1920",
            "osd-height" to "1080",
        )
        val info = mpvMediaInfo { properties[it] }
        assertEquals(4, info.decoderDrops)
        assertEquals(2, info.displayDrops)
        assertEquals("videotoolbox", info.decoder)
        assertEquals(5.5, info.bufferedSeconds)
        assertEquals("1920 × 1080", info.renderSize)
        assertEquals(59.94, info.displayRate)
    }

    @Test
    fun missingMeasurementsStayUnknown() {
        val info = mpvMediaInfo { null }
        assertNull(info.decoderDrops)
        assertNull(info.bufferedSeconds)
        assertNull(info.displayRate)
        assertNull(info.renderSize)
    }
}
