package org.lanternplayer.android;

import android.net.Uri;
import androidx.media3.common.C;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.BaseDataSource;
import androidx.media3.datasource.DataSpec;
import java.io.Closeable;
import java.io.IOException;
import java.util.concurrent.TimeUnit;

/** Media3 reopens at byte offsets on seek. Keep one NZB and article pool for the player session. */
@UnstableApi
final class NewsDataSource extends BaseDataSource {
    static final class Session implements Closeable {
        private final QuickSetup.NewsSelection selection;
        private final NewsIndex index = new NewsIndex();
        private volatile boolean closed;
        private volatile NewsPool pool;
        private NewsStream stream;
        Session(QuickSetup.NewsSelection selection) { this.selection = selection; }

        synchronized NewsStream open() throws IOException {
            if (closed) throw new IOException();
            if (stream != null) return stream;
            try {
                var config = selection.storage().read(selection.scope()).getJSONObject(selection.revision()).getJSONObject("usenet");
                var query = NewsIndex.api(config.getString("apiKey"), "get").addQueryParameter("id", selection.id()).build();
                var files = index.fetch(query, System.nanoTime() + TimeUnit.SECONDS.toNanos(40)).files;
                pool = new NewsPool(config);
                if (closed) throw new IOException();
                stream = new NewsStream(files, pool);
                return stream;
            } catch (Exception failure) {
                close();
                if (failure instanceof NewsIndex.Failure safe) throw safe;
                throw new IOException(NewsIndex.INVALID);
            }
        }
        @Override public void close() {
            closed = true;
            index.cancel();
            NewsPool active = pool;
            if (active != null) active.close();
        }
    }

    private final Session session;
    private NewsStream stream;
    private long position, remaining;
    private Uri uri;

    NewsDataSource(Session session) { super(true); this.session = session; }

    @Override public long open(DataSpec spec) throws IOException {
        transferInitializing(spec);
        stream = session.open();
        position = spec.position;
        remaining = stream.length - position;
        if (remaining < 0) throw new IOException();
        if (spec.length != C.LENGTH_UNSET) remaining = Math.min(spec.length, remaining);
        uri = spec.uri;
        transferStarted(spec);
        return remaining;
    }
    @Override public int read(byte[] buffer, int offset, int length) throws IOException {
        if (length == 0) return 0;
        if (remaining == 0) return C.RESULT_END_OF_INPUT;
        int n = stream.read(position, buffer, offset, (int) Math.min(length, remaining));
        if (n <= 0) throw new IOException(NewsIndex.MISSING);
        position += n;
        remaining -= n;
        bytesTransferred(n);
        return n;
    }
    @Override public Uri getUri() { return uri; }
    @Override public void close() {
        if (uri != null) transferEnded();
        uri = null;
        stream = null;
    }
}
