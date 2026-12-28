package org.lanternplayer.android;

import org.junit.Test;
import static org.junit.Assert.assertEquals;

public class TvBufferTest {
    @Test public void scalesWithHeapWithinBounds() {
        int mib = 1024 * 1024;
        assertEquals(48 * mib, MediaPlayback.tvBufferBytes(128L * mib));
        assertEquals(64 * mib, MediaPlayback.tvBufferBytes(192L * mib));
        assertEquals(96 * mib, MediaPlayback.tvBufferBytes(512L * mib));
    }
}
