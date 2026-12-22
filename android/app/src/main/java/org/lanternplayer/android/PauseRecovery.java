package org.lanternplayer.android;

/** One instance per player. All times are monotonic milliseconds. */
final class PauseRecovery {
    private long pausedAt = -1;
    private long retryUntil = -1;
    private boolean disconnected;

    void pause(long now) {
        pausedAt = now;
        retryUntil = -1;
    }

    boolean resume(long now, boolean seekable) {
        if (pausedAt < 0) return false;
        boolean reopen = disconnected || (seekable && now - pausedAt >= 30_000);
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
