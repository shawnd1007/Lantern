package org.lanternplayer.android;

import static org.junit.Assert.*;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.TimeUnit;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import okhttp3.HttpUrl;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;

public class QuickSetupTest {
    private final String scope = QuickSetup.randomToken(), revision = QuickSetup.randomToken();
    private String key = QuickSetup.randomToken();
    private final String torrent = QuickSetup.ORIGIN + "torrentio/manifest.json";
    private final String library = QuickSetup.ORIGIN + "aiostreams/manifest.json";
    private final SecretKey aes = KeyGenerator.getInstance("AES").generateKey();
    private byte[] record;
    private boolean storageDown, saveDown, offline, wrong, noStream, policy, paused;
    private int calls, posts, status = 200, premium = 10;
    private String last;

    public QuickSetupTest() throws Exception {}

    private final QuickSetup.Storage storage = new QuickSetup.Storage() {
        public JSONObject read(String profile) throws Exception {
            return record == null ? new JSONObject() : QuickSetupStore.open(aes, profile, record);
        }
        public void write(String profile, JSONObject value) throws Exception {
            if (storageDown || (saveDown && value.length() > 0)) throw new IOException();
            record = QuickSetupStore.seal(aes, profile, value);
        }
    };

    private QuickSetup.Response send(String url, String bearer, JSONObject body, long deadline) throws Exception {
        calls++;
        last = url;
        assertTrue(deadline > System.nanoTime());
        if (url.equals("https://api.real-debrid.com/rest/1.0/user")) {
            assertTrue(("Bearer " + key).equals("Bearer " + bearer));
            if (paused) assertTrue(run(QuickSetup.randomToken()).getString("error").contains("already"));
            return new QuickSetup.Response(status, status == 200 ?
                    new JSONObject().put("type", "premium").put("premium", premium) : null);
        }
        assertNull(bearer);
        if (url.equals("https://aiostreams.elfhosted.com/api/v1/user")) {
            posts++;
            if (policy) return new QuickSetup.Response(403, null);
            JSONObject config = body.getJSONObject("config");
            assertTrue(key.equals(config.getJSONArray("services").getJSONObject(0)
                    .getJSONObject("credentials").getString("apiKey")));
            JSONObject preset = config.getJSONArray("presets").getJSONObject(0);
            assertEquals("stremthruStore", preset.getString("type"));
            assertEquals(7000, preset.getJSONObject("options").getInt("timeout"));
            assertEquals("prism", config.getJSONObject("formatter").getString("id"));
            assertTrue(body.getString("password").matches("[a-f0-9]{64}"));
            return new QuickSetup.Response(201, new JSONObject().put("success", true).put("data", new JSONObject()
                    .put("uuid", "12345678-1234-4321-8123-123456789012").put("encryptedPassword", "opaque/" + posts)));
        }
        boolean isAio = url.startsWith("https://aiostreams.elfhosted.com/stremio/");
        if (offline && isAio) throw new IOException(url);
        if (!isAio) assertTrue(url.startsWith("https://torrentio.strem.fun/realdebrid=" + key + "/"));
        if (url.contains("/stream/")) return new QuickSetup.Response(200, new JSONObject().put("streams",
                new JSONArray().put(new JSONObject().put("url", "https://torrentio.strem.fun/resolve/realdebrid/" + key + "/play"))));
        return new QuickSetup.Response(200, new JSONObject()
                .put("id", wrong ? "unexpected" : isAio ? "org.aiostreams" : "org.torrentio")
                .put("name", "Fixture").put("resources", new JSONArray()
                        .put(new JSONObject().put("name", noStream ? "meta" : "stream"))));
    }

    private final QuickSetup setup = new QuickSetup(storage, this::send);
    @Test public void torBoxUsesOnlyItsOwnProvider() throws Exception {
        var tb = new QuickSetup(storage, (url, bearer, body, deadline) -> {
            assertFalse(url.contains("real-debrid"));
            if (url.equals("https://api.torbox.app/v1/api/user/me")) {
                assertEquals(key, bearer);
                return new QuickSetup.Response(200, new JSONObject().put("success", true)
                        .put("data", new JSONObject().put("id", 42)));
            }
            if (body != null) assertEquals("torbox", body.getJSONObject("config")
                    .getJSONArray("services").getJSONObject(0).getString("id"));
            if (url.contains("torrentio")) {
                assertTrue(url.contains("/torbox=" + key));
                return new QuickSetup.Response(200, new JSONObject().put("id","torrentio").put("name","Torrentio")
                        .put("resources",new JSONArray().put("stream")));
            }
            return send(url, bearer, body, deadline);
        });
        results(tb.configure(new JSONObject().put("key",key).put("consent",true).put("provider","torbox"),
                scope,"",revision,System.nanoTime()+TimeUnit.SECONDS.toNanos(50)), "ready", "ready");
    }

    private JSONObject run(String id) throws Exception {
        return setup.configure(new JSONObject().put("key", " " + key + " ").put("consent", true),
                scope, id.equals(revision) ? "" : revision, id, System.nanoTime() + TimeUnit.SECONDS.toNanos(50));
    }
    private void results(JSONObject result, String first, String second) throws Exception {
        assertFalse(result.toString().contains(key));
        assertFalse(result.toString().contains("opaque"));
        JSONArray rows = result.getJSONArray("results");
        assertEquals(first, rows.getJSONObject(0).getString("state"));
        assertEquals(second, rows.getJSONObject(1).getString("state"));
        assertEquals(first.equals("ready") ? torrent : "", rows.getJSONObject(0).optString("url"));
        assertEquals(second.equals("ready") ? library : "", rows.getJSONObject(1).optString("url"));
    }

    @Test public void inputAndConsent() throws Exception {
        assertTrue(setup.configure(new JSONObject().put("key", key), scope, "", revision, Long.MAX_VALUE).has("error"));
        for (String invalid : new String[]{"bad", "https://example.test/manifest.json", "x".repeat(257)}) {
            key = invalid;
            assertTrue(run(revision).has("error"));
        }
        assertEquals(0, calls);
    }

    @Test public void neverProvisionRejectedExpiredOrOfflineAccounts() throws Exception {
        status = 401;
        assertTrue(run(revision).getString("error").contains("rejected"));
        status = 503;
        assertTrue(run(revision).getString("error").contains("unavailable"));
        status = 200;
        premium = 0;
        assertTrue(run(revision).getString("error").contains("premium"));
        assertEquals(3, calls);
    }

    @Test public void storageBeforeNetworkAndAtomicFailure() throws Exception {
        storageDown = true;
        assertTrue(run(revision).getString("error").contains("storage"));
        assertEquals(0, calls);
        storageDown = false;
        saveDown = true;
        assertTrue(run(revision).has("error"));
        assertThrows(IOException.class, () -> setup.request(torrent, 500, scope, revision));
    }

    @Test public void encryptedAndBoundToProfileAfterRestart() throws Exception {
        results(run(revision), "ready", "ready");
        assertFalse(new String(record, StandardCharsets.UTF_8).contains(key));
        QuickSetup next = new QuickSetup(storage, this::send);
        next.request(library, 12000, scope, revision);
        assertTrue(last.contains("/opaque%2F1/manifest.json"));
        assertThrows(IOException.class, () -> next.request(torrent, 500, QuickSetup.randomToken(), revision));
        record[record.length - 1] ^= 1;
        assertThrows(IOException.class, () -> next.request(torrent, 500, scope, revision));
    }

    @Test public void reuseAfterManifestOutageAndReplaceKey() throws Exception {
        offline = true;
        results(run(revision), "ready", "unavailable");
        assertThrows(IOException.class, () -> setup.request(library, 500, scope, revision));
        offline = false;
        results(run(QuickSetup.randomToken()), "ready", "ready");
        assertEquals(1, posts);
        key = QuickSetup.randomToken();
        String replacement = QuickSetup.randomToken();
        results(run(replacement), "ready", "ready");
        assertEquals(2, posts);
        QuickSetup restarted = new QuickSetup(storage, this::send);
        restarted.request(torrent, 12000, scope, replacement);
        restarted.request(library, 12000, scope, replacement);
        assertTrue(last.contains("/opaque%2F2/"));
        restarted.retire(scope, revision);
        assertThrows(IOException.class, () -> restarted.request(torrent, 500, scope, revision));
        restarted.request(torrent, 500, scope, replacement);
    }

    @Test public void partialPolicyFailureAndDuplicateSubmission() throws Exception {
        paused = policy = true;
        results(run(revision), "ready", "unavailable");
        assertEquals(1, posts);
    }

    @Test public void rejectImpostorOrMissingResourceThenRecover() throws Exception {
        wrong = true;
        results(run(revision), "unavailable", "unavailable");
        wrong = false;
        noStream = true;
        results(run(QuickSetup.randomToken()), "unavailable", "unavailable");
        noStream = false;
        results(run(QuickSetup.randomToken()), "ready", "ready");
        assertEquals(1, posts);
    }

    @Test public void rejectMalformedPathsAndRedirectsBeforeNetwork() throws Exception {
        results(run(revision), "ready", "ready");
        int before = calls;
        for (String bad : new String[]{"unknown/manifest.json", "torrentio/configure", "torrentio/manifest.json?",
                "torrentio/manifest.json#x", "torrentio/meta/movie/../a.json", "torrentio/catalog/movie/%2e./a.json",
                "torrentio/stream/movie/a%2Fb.json", "torrentio/stream/movie/a%255cb.json", "torrentio/stream/movie/x%00.json",
                "torrentio/meta/movie/id/extra.json"}) {
            assertThrows(IOException.class, () -> setup.request(QuickSetup.ORIGIN + bad, 500, scope, revision));
        }
        for (String host : new String[]{"user@" + QuickSetup.HOST, QuickSetup.HOST + ":443", QuickSetup.HOST + ".example.org"}) {
            assertThrows(IOException.class, () -> setup.request("https://" + host + "/torrentio/manifest.json", 500, scope, revision));
        }
        assertEquals(before, calls);
        HttpUrl from = HttpUrl.get("https://example.org/");
        for (String bad : new String[]{"//other.example/", "http://example.org/", "//example.org:444/", "//a@example.org/"})
            assertThrows(IOException.class, () -> QuickSetupHttp.redirect(from, bad));
        assertEquals(from.resolve("/safe"), QuickSetupHttp.redirect(from, "/safe"));
    }

    @Test public void playbackLinksAreOpaqueAndScoped() throws Exception {
        results(run(revision), "ready", "ready");
        String data = setup.request(torrent.replace("manifest.json", "stream/series/tt123:1:2.json"), 12000, scope, revision);
        assertFalse(data.contains(key));
        JSONObject play = new JSONObject(data).getJSONArray("streams").getJSONObject(0);
        JSONObject other = new JSONObject(play.toString());
        setup.preparePlayback(other, scope, "stale");
        assertEquals("", other.getString("url"));
        setup.preparePlayback(play, scope, revision);
        assertTrue(play.getString("url").contains(key));
    }

    @Test public void expiredDeadline() throws Exception {
        assertTrue(setup.configure(new JSONObject().put("key", key).put("consent", true), scope,
                "", revision, System.nanoTime() - 1).has("error"));
        assertEquals(0, calls);
    }
}
