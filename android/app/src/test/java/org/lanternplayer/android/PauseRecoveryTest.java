package org.lanternplayer.android;

import org.junit.Test;
import static org.junit.Assert.*;

public class PauseRecoveryTest {
    private final PauseRecovery recovery = new PauseRecovery();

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
