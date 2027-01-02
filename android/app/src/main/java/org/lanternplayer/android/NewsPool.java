package org.lanternplayer.android;

import java.io.Closeable;
import java.io.IOException;
import java.util.ArrayDeque;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.*;
import org.json.JSONObject;

/** Per-playback sockets. Bound prefetch and decoded bytes on low-memory TVs. */
final class NewsPool implements NewsStream.Articles, Closeable {
    private final JSONObject credentials;
    private final ExecutorService workers = Executors.newFixedThreadPool(4);
    private final Set<NewsConnection> sockets = new HashSet<>();
    private final ArrayDeque<NewsConnection> idle = new ArrayDeque<>();
    private final Map<String, FutureTask<NewsConnection.Part>> pending = new HashMap<>();
    private final LinkedHashMap<String, NewsConnection.Part> cache = new LinkedHashMap<>(16, 0.75f, true);
    private int bytes;
    private boolean closed;

    NewsPool(JSONObject credentials) { this.credentials = credentials; }

    private NewsConnection.Part load(String id) throws IOException {
        for (int attempt = 0; ; attempt++) {
            NewsConnection connection;
            boolean fresh;
            synchronized (this) {
                if (closed) throw new IOException();
                fresh = idle.isEmpty();
                connection = fresh ? new NewsConnection() : idle.pop();
                sockets.add(connection);
            }
            try {
                if (fresh) connection.login(credentials);
                var part = connection.article(id);
                synchronized (this) { if (!closed) idle.push(connection); }
                return part;
            } catch (IOException failure) {
                connection.close();
                synchronized (this) { sockets.remove(connection); }
                if (attempt != 0 || NewsConnection.LOGIN.equals(failure.getMessage())) throw failure;
            }
        }
    }

    private synchronized Future<NewsConnection.Part> schedule(String id, boolean urgent) throws IOException {
        if (closed) throw new IOException();
        var part = cache.get(id);
        if (part != null) return urgent ? CompletableFuture.completedFuture(part) : null;
        if (pending.containsKey(id)) return pending.get(id);
        if (!urgent && pending.size() >= 8) return null;
        FutureTask<NewsConnection.Part> task = new FutureTask<>(() -> {
            try {
                var result = load(id);
                synchronized (this) {
                    if (!closed) {
                        cache.put(id, result);
                        bytes += result.data().length;
                        while (bytes > 12 * 1024 * 1024 || cache.size() > 24) {
                            bytes -= cache.remove(cache.keySet().iterator().next()).data().length;
                        }
                    }
                }
                return result;
            } finally { synchronized (this) { pending.remove(id); } }
        });
        pending.put(id, task);
        workers.execute(task);
        return task;
    }

    public void prefetch(String id) throws IOException { schedule(id, false); }

    public NewsConnection.Part get(String id) throws IOException {
        try { return schedule(id, true).get(); }
        catch (InterruptedException stopped) { Thread.currentThread().interrupt(); throw new IOException(); }
        catch (ExecutionException failure) {
            if (failure.getCause() instanceof IOException cause) throw cause;
            throw new IOException();
        } catch (CancellationException stopped) { throw new IOException(); }
    }

    @Override public synchronized void close() {
        closed = true;
        for (var task : pending.values()) task.cancel(true);
        workers.shutdownNow();
        for (var socket : sockets) socket.close();
        cache.clear();
        idle.clear();
        sockets.clear();
    }
}
