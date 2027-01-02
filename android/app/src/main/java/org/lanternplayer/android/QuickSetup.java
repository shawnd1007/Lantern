package org.lanternplayer.android;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import okhttp3.HttpUrl;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

final class QuickSetup {
    static final String HOST = "lantern-quick-setup.invalid";
    static final String ORIGIN = "https://" + HOST + "/";
    private static final String USER = "https://api.real-debrid.com/rest/1.0/user";
    private static final String AIO = "https://aiostreams.elfhosted.com";
    private static final Pattern ALIAS = Pattern.compile(Pattern.quote(ORIGIN) +
            "(torrentio|aiostreams|usenet)/(manifest\\.json|(?:catalog|meta|stream|subtitles)/" +
            "[a-zA-Z0-9_-]+/[^/?#\\\\]+(?:/[^/?#\\\\]+)?\\.json)");
    private static final Pattern UNSAFE = Pattern.compile("(?i)%(?:2f|5c|25|0[0-9a-f]|1[0-9a-f]|7f)|(?:^|/)(?:\\.|%2e){1,2}(?:/|$)");
    private static final AtomicBoolean BUSY = new AtomicBoolean();
    private static final SecureRandom RANDOM = new SecureRandom();
    private final Storage storage;
    private final Network network;

    interface Storage {
        JSONObject read(String scope) throws Exception;
        void write(String scope, JSONObject state) throws Exception;
    }
    record Response(int status, JSONObject data) {}
    interface Network {
        Response send(String url, String bearer, JSONObject post, long deadline) throws Exception;
    }

    QuickSetup(Storage storage, Network network) {
        this(storage, network, new NewsService());
    }

    private final NewsService news;

    QuickSetup(Storage storage, Network network, NewsService news) {
        this.news = news;
        this.storage = storage;
        this.network = network;
    }

    static String randomToken() {
        byte[] bytes = new byte[32];
        RANDOM.nextBytes(bytes);
        StringBuilder token = new StringBuilder();
        for (byte b : bytes) token.append(Integer.toHexString(256 + (b & 255)).substring(1));
        return token.toString();
    }

    private static JSONObject provision(String key, String provider) throws JSONException {
        JSONObject service = new JSONObject().put("id", provider).put("enabled", true)
                .put("credentials", new JSONObject().put("apiKey", key));
        JSONObject preset = new JSONObject().put("type", "stremthruStore").put("instanceId", "lantern-library")
                .put("enabled", true).put("options", new JSONObject().put("name", "Debrid Library")
                        .put("resources", new JSONArray().put("stream").put("catalog").put("meta")).put("timeout", 7000));
        JSONObject config = new JSONObject().put("services", new JSONArray().put(service))
                .put("presets", new JSONArray().put(preset)).put("formatter", new JSONObject().put("id", "prism"))
                .put("sortCriteria", new JSONObject().put("global", new JSONArray()
                        .put(new JSONObject().put("key", "cached").put("direction", "desc"))));
        return new JSONObject().put("config", config).put("password", randomToken());
    }

    private static boolean valid(JSONObject manifest, String id) {
        if (manifest == null || !(manifest.opt("id") instanceof String name)
                || !(manifest.opt("name") instanceof String label)) return false;
        if (!name.toLowerCase(Locale.ROOT).replaceAll("[^a-z0-9]", "").contains(id)
                && !label.toLowerCase(Locale.ROOT).replaceAll("[^a-z0-9]", "").contains(id)) return false;
        JSONArray resources = manifest.optJSONArray("resources");
        for (int i = 0; resources != null && i < resources.length(); i++) {
            JSONObject entry = resources.optJSONObject(i);
            if ("stream".equals(resources.opt(i)) || entry != null && "stream".equals(entry.opt("name"))) return true;
        }
        return false;
    }

    private static String base(JSONObject config, String id) throws Exception {
        String key = config.getString("key");
        if (!key.matches("[A-Za-z0-9_-]{16,256}")) throw new IOException();
        if (id.equals("torrentio")) return "https://torrentio.strem.fun/" + ("torbox".equals(config.optString("provider")) ? "torbox" : "realdebrid") + "=" + key + "/";
        String uuid = config.getString("uuid"), password = config.getString("password");
        if (!uuid.matches("[a-fA-F0-9-]{36}") || password.isEmpty() || password.length() > 4096
                || password.equals(".") || password.equals("..")) throw new IOException();
        String encoded = java.net.URLEncoder.encode(password, "UTF-8").replace("+", "%20")
                .replace("%21", "!").replace("%27", "'").replace("%28", "(").replace("%29", ")").replace("%7E", "~");
        return AIO + "/stremio/" + uuid + "/" + encoded + "/";
    }

    private static JSONObject error(String text) {
        try { return new JSONObject().put("error", text); }
        catch (JSONException impossible) { throw new AssertionError(); }
    }

    private static long deadline(long overall) throws IOException {
        long now = System.nanoTime();
        if (now >= overall || Thread.currentThread().isInterrupted()) throw new IOException();
        return Math.min(overall, now + TimeUnit.SECONDS.toNanos(12));
    }

    JSONObject configure(JSONObject input, String scope, String previous, String revision, long overall) {
        if (!BUSY.compareAndSet(false, true)) return error("Setup is already running.");
        try {
            if (input == null || !Boolean.TRUE.equals(input.opt("consent"))) return error("Confirm access first.");
            String provider = input.optString("provider", "realdebrid");
            boolean tb = provider.equals("torbox");
            if (!tb && !provider.equals("realdebrid")) return error("Unknown provider.");
            String name = tb ? "TorBox" : "Real-Debrid";
            String key = input.opt("key") instanceof String raw ? raw.trim() : "";
            boolean usenet = input.has("usenet");
            if (!usenet && !key.matches("[A-Za-z0-9_-]{16,256}")) return error("Enter your personal " + name + " API key.");
            if (!scope.matches("[a-f0-9]{64}") || !revision.matches("[a-f0-9]{64}") || revision.equals(previous))
                return error("Open Quick Setup again.");
            JSONObject state;
            try {
                state = storage.read(scope);
                storage.write(scope, state); // Check a full encrypted round trip before sharing anything.
            } catch (Exception unavailable) { return error("Secure storage is unavailable. No key was sent."); }
            if (usenet) {
                try {
                    JSONObject credentials = NewsService.account(input.getJSONObject("usenet"));
                    news.check(credentials, overall);
                    deadline(overall);
                    synchronized (storage) {
                        JSONObject next = new JSONObject().put(revision, new JSONObject().put("usenet", credentials));
                        if (state.has(previous) && storage.read(scope).has(previous)) next.put(previous, state.get(previous));
                        storage.write(scope, next);
                    }
                    return new JSONObject().put("results", new JSONArray().put(new JSONObject()
                            .put("id", "usenet").put("state", "ready").put("url", NewsService.MANIFEST)));
                } catch (NewsIndex.Failure failure) { return error(failure.getMessage()); }
                catch (Exception unavailable) { return error("Could not save Usenet securely. Try again."); }
            }
            try {
                Response account = network.send(tb ? "https://api.torbox.app/v1/api/user/me" : USER, key, null, deadline(overall));
                if (account.status == 401 || account.status == 403)
                    return error(name + " rejected this key. Check it and try again.");
                if (tb) {
                    if (account.status != 200 || account.data == null || !account.data.optBoolean("success")
                            || account.data.optJSONObject("data") == null || account.data.getJSONObject("data").optString("id").isEmpty())
                        throw new IOException();
                } else {
                if (account.data == null || !(account.data.opt("type") instanceof String type)) throw new IOException();
                if (!"premium".equals(type) || account.data.optDouble("premium", 1) <= 0)
                    return error("This account needs an active Real-Debrid premium subscription.");
                }
            } catch (Exception unavailable) { return error(name + " is unavailable. Try again later."); }

            // Keep the active revision usable until the originating view accepts the staged one.
            JSONObject active = state.optJSONObject(previous);
            JSONObject candidate = new JSONObject().put("key", key).put("provider", provider);
            for (Iterator<String> it = state.keys(); it.hasNext();) {
                JSONObject old = state.optJSONObject(it.next());
                if (old != null && provider.equals(old.optString("provider", "realdebrid")) && key.equals(old.opt("key")) && old.has("password")) {
                    candidate.put("uuid", old.getString("uuid")).put("password", old.getString("password"));
                    break;
                }
            }
            JSONArray results = new JSONArray();
            for (String id : new String[]{"torrentio", "aiostreams"}) {
                JSONObject row = new JSONObject().put("id", id);
                try {
                    if (id.equals("aiostreams") && !candidate.has("password")) {
                        JSONObject created = network.send(AIO + "/api/v1/user", null, provision(key, provider), deadline(overall)).data;
                        if (created == null || !Boolean.TRUE.equals(created.opt("success"))) throw new IOException();
                        JSONObject data = created.getJSONObject("data");
                        if (!(data.opt("uuid") instanceof String uuid)
                                || !(data.opt("encryptedPassword") instanceof String password)) throw new IOException();
                        JSONObject check = new JSONObject().put("key", key).put("uuid", uuid).put("password", password);
                        base(check, id);
                        candidate.put("uuid", uuid).put("password", password);
                    }
                    String manifest = base(candidate, id) + "manifest.json";
                    if (!valid(network.send(manifest, null, null, deadline(overall)).data, id)) throw new IOException();
                    candidate.put(id, true);
                    row.put("state", "ready").put("url", ORIGIN + id + "/manifest.json");
                } catch (Exception unavailable) {
                    row.put("state", "unavailable").put("message", id.equals("aiostreams") && !candidate.has("password")
                            ? "Automatic setup unavailable. Try Advanced setup." : "Could not verify. Try again later.");
                }
                results.put(row);
            }
            deadline(overall);
            JSONObject next = new JSONObject().put(revision, candidate);
            try {
                synchronized (storage) {
                    if (active != null && storage.read(scope).has(previous)) next.put(previous, active);
                    storage.write(scope, next);
                }
            }
            catch (Exception failure) { return error("Could not save securely. No add-ons were installed."); }
            return new JSONObject().put("results", results);
        } catch (Exception failure) { return error("Setup was interrupted. Please try again."); }
        finally { BUSY.set(false); }
    }

    // Called after the local alias switch, or after the final managed add-on is removed.
    void retire(String scope, String revision) {
        if (!scope.matches("[a-f0-9]{64}") || !revision.matches("[a-f0-9]{64}")) return;
        synchronized (this) {
            links.values().removeIf(link -> link.scope.equals(scope) && link.revision.equals(revision));
        }
        synchronized (storage) {
            try {
                JSONObject state = storage.read(scope);
                if (state.remove(revision) != null) storage.write(scope, state);
            } catch (Exception unavailable) {
                // The registration was already removed. The next setup also prunes stale records.
            }
        }
    }

    String request(String url, int timeout, String scope, String revision) throws IOException {
        if (!url.toLowerCase(Locale.ROOT).contains(HOST)) return AddonTransport.fetch(url, timeout);
        try {
            Matcher alias = ALIAS.matcher(url);
            if (url.length() > 32768 || !alias.matches() || UNSAFE.matcher(url).find()
                    || !scope.matches("[a-f0-9]{64}") || !revision.matches("[a-f0-9]{64}")) throw new IOException();
            new java.net.URI(url);
            String id = alias.group(1), path = alias.group(2);
            if ((path.startsWith("stream/") || path.startsWith("meta/")) && path.split("/").length != 3)
                throw new IOException();
            JSONObject config = storage.read(scope).getJSONObject(revision);
            if ("usenet".equals(id)) {
                long end = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(Math.max(500, Math.min(timeout, 15000)));
                return news.request(config.getJSONObject(id), path, end,
                        release -> remember(release, scope, revision, true)).toString();
            }
            if (!config.optBoolean(id)) throw new IOException();
            String target = base(config, id) + path;
            long end = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(Math.max(500, Math.min(timeout, 15000)));
            JSONObject data = network.send(target, null, null, end).data;
            if (data == null || path.equals("manifest.json") && !valid(data, id)) throw new IOException();
            // Some providers embed credentials in playback links. Keep those links native, too.
            JSONArray streams = data.optJSONArray("streams");
            for (int i = 0; streams != null && i < streams.length(); i++) {
                JSONObject stream = streams.optJSONObject(i);
                if (stream == null) continue;
                String link = stream.optString("url");
                if (sensitive(link, config)) {
                    // Playback resolvers need not share the manifest's path, only its origin.
                    if (!link.startsWith("https://")) throw new IOException();
                    QuickSetupHttp.redirect(HttpUrl.get(target), link);
                    stream.put("url", remember(link, scope, revision, false));
                }
            }
            String json = data.toString();
            if (sensitive(json.replace("\\/", "/"), config)) throw new IOException();
            return json;
        } catch (Exception failure) { throw new IOException("Managed add-on unavailable."); }
    }

    private static boolean sensitive(String value, JSONObject config) throws Exception {
        if (value.contains(config.getString("key"))) return true;
        String password = config.optString("password");
        return !password.isEmpty() && (value.contains(password)
                || value.contains(HttpUrl.get(base(config, "aiostreams")).encodedPathSegments().get(2)));
    }

    private record Playback(String url, String scope, String revision) {}
    private final LinkedHashMap<String, Playback> links = new LinkedHashMap<>();
    private synchronized String remember(String url, String scope, String revision, boolean usenet) throws Exception {
        byte[] hash = java.security.MessageDigest.getInstance("SHA-256")
                .digest((scope + url).getBytes(StandardCharsets.UTF_8));
        String token = (usenet ? NewsService.PLAY : "https://lantern-playback.invalid/") +
                java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(hash);
        links.put(token, new Playback(url, scope, revision));
        if (links.size() > 2048) links.remove(links.keySet().iterator().next());
        return token;
    }

    record NewsSelection(Storage storage, String scope, String revision, String id) {}

    synchronized NewsSelection selection(String url, String scope, String revision) {
        Playback link = links.get(url);
        if (!url.startsWith(NewsService.PLAY) || link == null || !link.scope.equals(scope)
                || !link.revision.equals(revision)) return null;
        return new NewsSelection(storage, scope, revision, link.url);
    }

    synchronized void preparePlayback(JSONObject input, String scope, String revision) throws JSONException {
        if (input == null) return;
        String url = input.optString("url");
        if (!url.startsWith("https://lantern-playback.invalid/")) return;
        Playback link = links.get(url);
        input.put("url", !url.startsWith(NewsService.PLAY) && link != null && link.scope.equals(scope) && link.revision.equals(revision) ? link.url : "");
    }
}
