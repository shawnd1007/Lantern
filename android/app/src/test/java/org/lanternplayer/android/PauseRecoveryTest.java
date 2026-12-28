package org.lanternplayer.android;

import org.junit.Test;
import static org.junit.Assert.*;

public class PauseRecoveryTest {
    private final PauseRecovery recovery = new PauseRecovery();

    @Test public void repeatedBufferingAfterFiveMinutes() {
        recovery.pause(100);
        assertTrue(recovery.resume(300100, true));
        assertEquals(PauseRecovery.Stall.REOPEN, recovery.stalled(420100, true));
        assertEquals(PauseRecovery.Stall.ADVANCE, recovery.stalled(540100, true));
        assertEquals(PauseRecovery.Stall.WAIT, recovery.stalled(550100, true));
    }

    @Test public void protectManualSourcesAndExpireMonitoring() {
        recovery.pause(0);
        assertTrue(recovery.resume(300000, true));
        assertEquals(PauseRecovery.Stall.REOPEN, recovery.stalled(400000, false));
        assertEquals(PauseRecovery.Stall.WAIT, recovery.stalled(500000, false));
        recovery.pause(600000);
        assertTrue(recovery.resume(900000, true));
        assertEquals(PauseRecovery.Stall.WAIT, recovery.stalled(1500001, true));
        recovery.pause(1600000);
        assertFalse(recovery.resume(1601000, true));
        assertEquals(PauseRecovery.Stall.WAIT, recovery.stalled(1609000, true));
    }

    @Test public void shortPauseAllowsOneLateFailure() {
        assertFalse(recovery.takeRetry(0));
        recovery.pause(100);
        assertFalse(recovery.resume(2100, true));
        assertTrue(recovery.takeRetry(52000));
        assertFalse(recovery.takeRetry(52001));
    }

    @Test public void longPauseReopensOnlySeekableVideo() {
        recovery.pause(500);
        assertTrue(recovery.resume(30500, true));
        assertFalse(recovery.resume(31000, true));
        recovery.pause(32000);
        assertFalse(recovery.resume(90000, false));
        assertFalse(recovery.takeRetry(180001));
    }

    @Test public void disconnectedStreamWaitsForPlay() {
        assertFalse(recovery.deferWhilePaused());
        recovery.pause(0);
        assertTrue(recovery.deferWhilePaused());
        assertFalse(recovery.takeRetry(1000));
        assertTrue(recovery.resume(2000, false));
        recovery.pause(3000);
        assertFalse(recovery.resume(4000, true));
    }
}
