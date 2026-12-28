package org.lanternplayer.android;

/** One instance per player. All times are monotonic milliseconds. */
final class PauseRecovery {
    private long pausedAt = -1;
    private long retryUntil = -1;
    private boolean disconnected;
    private long monitorUntil = -1;
    private boolean reopened;

    enum Stall { WAIT, REOPEN, ADVANCE }

    Stall stalled(long now, boolean hasFallback) {
        if (now > monitorUntil || pausedAt >= 0) return Stall.WAIT;
        if (!reopened) {
            reopened = true;
            return Stall.REOPEN;
        }
        monitorUntil = -1;
        return hasFallback ? Stall.ADVANCE : Stall.WAIT;
    }

    void pause(long now) {
        pausedAt = now;
        monitorUntil = -1;
        retryUntil = -1;
    }

    boolean resume(long now, boolean seekable) {
        if (pausedAt < 0) return false;
        boolean reopen = disconnected || (seekable && now - pausedAt >= 30_000);
        // Rebuffering need not raise an I/O exception. Bound recovery to this resume.
        if (seekable && now - pausedAt >= 30_000) {
            monitorUntil = now + 10 * 60_000;
            reopened = false;
        }
        pausedAt = -1;
        disconnected = false;
        // Buffered media may play for a while before a stale socket is read.
        retryUntil = now + 90_000;
        return reopen;
    }

    boolean deferWhilePaused() {
        if (pausedAt < 0) return false;
        disconnected = true;
        return true;
    }

    boolean takeRetry(long now) {
        if (now > retryUntil) return false;
        retryUntil = -1;
        return true;
    }
}
