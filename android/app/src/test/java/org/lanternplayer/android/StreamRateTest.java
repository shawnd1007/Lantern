package org.lanternplayer.android;

import org.junit.Test;
import static org.junit.Assert.assertEquals;

public class StreamRateTest {
    @Test public void combinesReadersAndAgesOutIdleTransfers() {
        StreamRate rate = new StreamRate(0);
        for (int i = 0; i < 60; i++) {
            rate.add(i * 100L, 750000);
            rate.add(i * 100L, 250000);
        }
        assertEquals(80, rate.mbps(6000), .01);
        assertEquals(40, rate.mbps(7500), .01);
        assertEquals(0, rate.mbps(9100), .01);
    }

    @Test public void ignoresEofAndStartsFresh() {
        StreamRate rate = new StreamRate(50000);
        rate.add(50100, 1000000);
        rate.add(50200, -1);
        assertEquals(8, rate.mbps(51000), .000001);
        assertEquals(0, new StreamRate(51000).mbps(52000), 0);
    }
}
