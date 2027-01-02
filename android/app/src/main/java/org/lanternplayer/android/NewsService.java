package org.lanternplayer.android;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.Locale;
import java.util.concurrent.TimeUnit;
import org.json.JSONArray;
import org.json.JSONObject;

/** Only profile-local aliases and opaque playback handles leave native code. */
class NewsService {
    static final String PLAY = "https://lantern-playback.invalid/usenet/";
    static final String MANIFEST = QuickSetup.ORIGIN + "usenet/manifest.json";
    static final String INVALID = "Check your Newshosting login and DrunkenSlug API key.";

    static JSONObject account(JSONObject input) throws Exception {
        JSONObject result = new JSONObject();
        for (String field : new String[]{"user", "password", "apiKey"}) {
            if (!(input.opt(field) instanceof String raw)) throw new NewsIndex.Failure(INVALID);
            String value = field.equals("password") ? raw : raw.trim();
            if (value.isEmpty() || value.getBytes(StandardCharsets.UTF_8).length > 480
                    || value.chars().anyMatch(Character::isISOControl)
                    || field.equals("apiKey") && !value.matches("[A-Za-z0-9_-]{8,128}"))
                throw new NewsIndex.Failure(INVALID);
            result.put(field, value);
        }
        return result;
    }

    void check(JSONObject account, long deadline) throws IOException {
        try (NewsConnection connection = new NewsConnection()) { connection.login(account); }
        catch (NewsIndex.Failure failure) { throw failure; }
        catch (IOException failure) { throw new NewsIndex.Failure(NewsConnection.SERVER); }
        new NewsIndex().fetch(NewsIndex.api(account.optString("apiKey"), "search")
                .addQueryParameter("limit", "1").addQueryParameter("q", "LanternConnectionCheck").build(),
                Math.min(deadline, System.nanoTime() + TimeUnit.SECONDS.toNanos(10)));
    }

    interface Token { String issue(String id) throws Exception; }

    JSONObject request(JSONObject account, String path, long end, Token token) throws Exception {
        if (path.equals("manifest.json")) return new JSONObject().put("id", "org.lanternplayer.usenet")
                .put("name", "Usenet").put("version", "1.0.0").put("description", "Newshosting + DrunkenSlug")
                .put("types", new JSONArray().put("movie").put("series")).put("idPrefixes", new JSONArray().put("tt"))
                .put("resources", new JSONArray().put("stream")).put("catalogs", new JSONArray());
        var query = NewsIndex.search(account.getString("apiKey"), path);
        JSONArray streams = new JSONArray();
        if (query != null) {
            for (var release : new NewsIndex().fetch(query, end).results) {
                if (release.title().contains(account.getString("apiKey"))) continue;
                String label = release.bytes() > 0 ? String.format(Locale.US, " · %.1f GB", release.bytes() / 1073741824d) : "";
                streams.put(new JSONObject().put("name", "Usenet" + label).put("title", release.title())
                        .put("url", token.issue(release.id()))
                        .put("behaviorHints", new JSONObject().put("videoSize", release.bytes())));
            }
        }
        return new JSONObject().put("streams", streams);
    }
}
