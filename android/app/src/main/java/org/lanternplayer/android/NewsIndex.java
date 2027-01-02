package org.lanternplayer.android;

import java.io.BufferedInputStream;
import java.io.FilterInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.TimeUnit;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import javax.xml.parsers.SAXParserFactory;
import okhttp3.Call;
import okhttp3.HttpUrl;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import org.xml.sax.Attributes;
import org.xml.sax.InputSource;
import org.xml.sax.SAXException;
import org.xml.sax.helpers.DefaultHandler;

/** DrunkenSlug requests and bounded, streaming Newznab/NZB parsing. */
final class NewsIndex extends DefaultHandler {
    static final String KEY = "DrunkenSlug rejected the API key.";
    static final String QUOTA = "DrunkenSlug limit reached. Try again later.";
    static final String UNAVAILABLE = "DrunkenSlug is unavailable. Try again later.";
    static final String INVALID = "Could not read this NZB. Try another source.";
    static final String MISSING = "Missing or damaged Usenet articles. Try another source.";
    static final String UNSUPPORTED = "No supported video in this release. Try another source.";
    static final class Failure extends IOException {
        Failure(String message) { super(message); }
    }

    record Release(String id, String title, long bytes) {}
    static final class File {
        final String subject;
        final List<String> ids = new ArrayList<>();
        long bytes;
        File(String subject) { this.subject = subject; }
    }
    final List<Release> results = new ArrayList<>();
    final List<File> files = new ArrayList<>();
    private String root, title, guid, error;
    private final StringBuilder text = new StringBuilder();
    private File file;
    private int segments;
    private long size;
    private static final Pattern VIDEO = Pattern.compile("stream/(movie|series)/tt([0-9]{5,12})(?::([0-9]{1,4}):([0-9]{1,5}))?\\.json");
    private static final OkHttpClient HTTP = new OkHttpClient.Builder()
            .followSslRedirects(false).followRedirects(false).retryOnConnectionFailure(false).build();

    static HttpUrl.Builder api(String key, String type) {
        return HttpUrl.get("https://drunkenslug.com/api").newBuilder()
                .addQueryParameter("t", type).addQueryParameter("apikey", key);
    }

    static HttpUrl search(String key, String path) {
        Matcher match = VIDEO.matcher(path);
        if (!match.matches()) return null;
        boolean episode = match.group(3) != null;
        if (episode != "series".equals(match.group(1))) return null;
        HttpUrl.Builder query = api(key, episode ? "tvsearch" : "movie")
                .addQueryParameter("imdbid", match.group(2)).addQueryParameter("limit", "30")
                .addQueryParameter("extended", "1");
        if (episode) query.addQueryParameter("season", match.group(3)).addQueryParameter("ep", match.group(4));
        return query.build();
    }

    private volatile Call current;
    private volatile boolean closed;
    void cancel() {
        closed = true;
        Call call = current;
        if (call != null) call.cancel();
    }

    NewsIndex fetch(HttpUrl target, long deadline) throws IOException {
        boolean grab = "get".equals(target.queryParameter("t"));
        for (int hop = 0; ; hop++) {
            Call call = HTTP.newCall(new Request.Builder().url(target).build());
            current = call;
            long left = deadline - System.nanoTime();
            if (closed || left <= 0) throw new Failure(UNAVAILABLE);
            call.timeout().timeout(left, TimeUnit.NANOSECONDS);
            try (Response response = call.execute()) {
                if (response.code() == 302 && grab && hop == 0) {
                    HttpUrl next = QuickSetupHttp.redirect(target, response.header("Location"));
                    if (next.fragment() != null || next.equals(target)) throw new Failure(INVALID);
                    target = next;
                    continue;
                }
                if (response.code() == 429) throw new Failure(QUOTA);
                if (response.code() == 401 || response.code() == 403) throw new Failure(KEY);
                if (response.code() != 200) throw new Failure(grab ? INVALID : UNAVAILABLE);
                return parse(response.body().byteStream(), grab);
            } catch (Failure safe) { throw safe; }
            catch (IOException failure) { throw new Failure(grab ? INVALID : UNAVAILABLE); }
            finally { current = null; }
        }
    }

    // Allow standard NZB DOCTYPEs, but never resolve a DTD or accept entity declarations.
    private static final class Limited extends FilterInputStream {
        private static final byte[] ENTITY = "<!ENTITY".getBytes(StandardCharsets.US_ASCII);
        private int left, matched;
        Limited(InputStream in, int limit) { super(in); left = limit; }
        private void check(int b) throws IOException {
            if (--left < 0 || b == 0) throw new IOException();
            matched = b == ENTITY[matched] ? matched + 1 : b == '<' ? 1 : 0;
            if (matched == ENTITY.length) throw new IOException();
        }
        @Override public int read() throws IOException {
            int b = in.read();
            if (b >= 0) check(b);
            return b;
        }
        @Override public int read(byte[] buffer, int offset, int count) throws IOException {
            int n = in.read(buffer, offset, count);
            for (int i = 0; i < n; i++) check(buffer[offset + i]);
            return n;
        }
    }

    NewsIndex parse(InputStream body, boolean grab) throws Failure {
        try {
            InputSource source = new InputSource(new BufferedInputStream(new Limited(body, (grab ? 48 : 2) << 20)));
            source.setEncoding("UTF-8");
            SAXParserFactory.newInstance().newSAXParser().parse(source, this);
            if (!(grab ? "nzb" : "rss").equals(root)) throw new SAXException();
            return this;
        } catch (Exception malformed) {
            throw new Failure(error != null ? error : grab ? INVALID : UNAVAILABLE);
        }
    }

    @Override public InputSource resolveEntity(String publicId, String systemId) {
        return new InputSource(new java.io.StringReader(""));
    }

    private static long number(String raw) {
        try { return Long.parseLong(raw); } catch (NumberFormatException missing) { return 0; }
    }

    @Override public void startElement(String uri, String local, String name, Attributes a) throws SAXException {
        if (root == null) root = name;
        text.setLength(0);
        switch (name) {
            case "error" -> {
                String code = String.valueOf(a.getValue("code"));
                error = code.matches("429|500|501") || String.valueOf(a.getValue("description")).matches("(?i).*limit.*")
                        ? QUOTA : code.matches("100|101|102|403") ? KEY : UNAVAILABLE;
                throw new SAXException();
            }
            case "item" -> { title = guid = ""; size = 0; }
            case "enclosure" -> {
                if (a.getValue("length") != null) size = number(a.getValue("length"));
                String url = a.getValue("url");
                HttpUrl parsed = url == null ? null : HttpUrl.parse(url);
                if (parsed != null && parsed.queryParameter("id") != null) guid = parsed.queryParameter("id");
            }
            case "newznab:attr", "attr" -> {
                if ("size".equals(a.getValue("name"))) size = number(a.getValue("value"));
                if ("guid".equals(a.getValue("name"))) guid = a.getValue("value");
            }
            case "file" -> {
                String subject = a.getValue("subject");
                if (subject == null || subject.length() > 4096 || files.size() >= 10000) throw new SAXException();
                file = new File(subject);
            }
            case "segment" -> {
                long bytes = number(a.getValue("bytes"));
                if (++segments > 300000 || bytes < 1 || bytes > 16777216) throw new SAXException();
                if (file != null && number(a.getValue("number")) == file.ids.size() + 1) file.bytes += bytes;
                else file = null;
            }
        }
    }

    @Override public void characters(char[] chars, int start, int length) {
        text.append(chars, start, Math.min(length, 4096 - text.length()));
    }

    private static final Pattern MESSAGE = Pattern.compile("[!-;=?-~]{1,450}");
    @Override public void endElement(String uri, String local, String name) {
        switch (name) {
            case "title" -> { title = text.toString().trim(); if (title.length() > 220) title = title.substring(0, 220); }
            case "guid" -> {
                String value = text.toString().trim();
                try {
                    String path = URI.create(value).getPath();
                    guid = path.substring(path.lastIndexOf('/') + 1);
                } catch (RuntimeException ignored) { guid = ""; }
            }
            case "item" -> {
                if (results.size() < 30 && title != null && !title.isEmpty() && guid != null && guid.matches("[A-Za-z0-9_-]{1,128}"))
                    results.add(new Release(guid, title, Math.max(0, size)));
            }
            case "segment" -> {
                String id = text.toString().trim();
                if (file != null && text.length() < 4096 && MESSAGE.matcher(id).matches()) file.ids.add(id);
                else file = null;
            }
            case "file" -> { if (file != null && !file.ids.isEmpty()) files.add(file); file = null; }
        }
    }
}
