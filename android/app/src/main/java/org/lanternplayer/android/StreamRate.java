package org.lanternplayer.android;

// One meter per playback session, shared by concurrent HTTP readers.
// Include quiet periods so a stalled socket cannot leave a stale high rate.
final class StreamRate {
    private final long[] bytes = new long[31];
    private long tick = -1;
    private final long start;

    StreamRate(long now) { start = now; }

    private void advance(long now) {
        long next = now / 100;
        if (next - tick >= bytes.length) java.util.Arrays.fill(bytes, 0);
        else for (long i = tick + 1; i <= next; i++) bytes[(int)(i % bytes.length)] = 0;
        tick = Math.max(tick, next);
    }

    synchronized void add(long now, int count) {
        if (count <= 0) return;
        advance(now);
        bytes[(int)(tick % bytes.length)] += count;
    }

    synchronized double mbps(long now) {
        advance(now);
        long total = 0;
        for (long n : bytes) total += n;
        // Weight the oldest 100ms bucket by its overlap with the window.
        total -= bytes[(int)((tick + 1) % bytes.length)] * (now % 100) / 100;
        return total * 8.0 / (1000 * Math.min(3000L, Math.max(100L, now - start)));
    }
}
