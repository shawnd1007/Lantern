package org.lanternplayer.android;

import android.icu.util.ULocale;
import android.os.SystemClock;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import javax.net.ssl.HttpsURLConnection;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

final class ServiceCatalog {
    private static final String ENDPOINT = "https://apis.justwatch.com/graphql";
    private static final int TIMEOUT_MS = 6500;
    private static final int MAX_RESPONSE_BYTES = 1024 * 1024;
    private static final int MAX_OFFSET = 1_000_000;
    private static final Pattern POSTER = Pattern.compile("^/poster/(\\d+)/");
    private static final String QUERY = """
            query LanternCatalog($country: Country!, $filter: TitleFilter!, $sort: PopularTitlesSorting!, $offset: Int!) {
              popularTitles(country: $country, filter: $filter, sortBy: $sort, sortRandomSeed: 0, first: 36, offset: $offset) {
                pageInfo { hasNextPage }
                edges {
                  node {
                    content(country: $country, language: en) {
                      title originalReleaseYear originalReleaseDate posterUrl(profile: S718)
                      externalIds { imdbId }
                      scoring { imdbScore }
                    }
                  }
                }
              }
            }
            """;

    private ServiceCatalog() {}

    static JSONObject fetch(JSONObject input, Locale locale, long queuedAt) throws IOException, JSONException {
        String type = text(input, "type");
        String sort = text(input, "sort");
        String provider = text(input, "provider");
        String genre = text(input, "genre");
        String query = text(input, "query");
        boolean releasedOnly = input.optBoolean("releasedOnly");
        int offset = input.has("offset") ? integer(input.opt("offset"), -1) : 0;
        int decade = integer(input.opt("decade"), 0);
        if (!("movie".equals(type) || "series".equals(type))
                || !("popular".equals(sort) || "newest".equals(sort))
                || (provider != null && !provider.matches("[a-z0-9]{2,24}"))
                || (genre != null && !genre.matches("[a-z]{3}"))
                || (query != null && query.length() > 120)
                || (input.has("releasedOnly") && !(input.opt("releasedOnly") instanceof Boolean))
                || (input.has("decade") && (decade < 1900 || decade > 2100 || decade % 10 != 0))
                || offset < 0 || offset > MAX_OFFSET) {
            throw new JSONException("Invalid streaming catalog request.");
        }

        String country = ULocale.addLikelySubtags(ULocale.forLocale(locale)).getCountry();
        if (!country.matches("[A-Z]{2}")) country = "US";
        JSONObject filter = new JSONObject();
        filter.put("objectTypes", new JSONArray().put("movie".equals(type) ? "MOVIE" : "SHOW"));
        filter.put("monetizationTypes", new JSONArray().put("FLATRATE").put("FREE").put("ADS"));
        if (provider != null) filter.put("packages", packages(provider));
        if (genre != null) filter.put("genres", new JSONArray().put(genre));
        if (query != null && !query.isEmpty()) filter.put("searchQuery", query);
        int currentYear = java.time.Year.now().getValue();
        if (releasedOnly && decade > currentYear) return new JSONObject().put("items", new JSONArray()).put("country", country);
        if (decade != 0 || releasedOnly) {
            JSONObject range = new JSONObject();
            if (decade != 0) range.put("min", decade);
            int latest = decade == 0 ? currentYear : decade + 9;
            range.put("max", releasedOnly ? Math.min(latest, currentYear) : latest);
            filter.put("releaseYear", range);
        }
        JSONObject variables = new JSONObject().put("country", country).put("filter", filter)
                .put("sort", "newest".equals(sort) ? "RELEASE_YEAR" : "POPULAR").put("offset", offset);
        JSONObject body = new JSONObject().put("operationName", "LanternCatalog").put("query", QUERY)
                .put("variables", variables);
        JSONObject response = post(body, queuedAt + TIMEOUT_MS);
        return parsePage(response, type, country, offset);
    }

    /** Provider IDs also identify add-on catalogs. Include the corresponding direct JustWatch packages. */
    private static JSONArray packages(String provider) {
        return switch (provider) {
            case "amp" -> new JSONArray().put("amp").put("prv");
            case "hbm" -> new JSONArray().put("mxx").put("hbm");
            case "pmp" -> new JSONArray().put("pmp").put("ppp").put("ppe").put("pba");
            case "pcp" -> new JSONArray().put("pcp").put("pct");
            default -> new JSONArray().put(provider);
        };
    }

    private static JSONObject post(JSONObject body, long deadline) throws IOException, JSONException {
        HttpsURLConnection connection = (HttpsURLConnection) new URL(ENDPOINT).openConnection();
        try {
            byte[] request = body.toString().getBytes(StandardCharsets.UTF_8);
            int timeout = remaining(deadline);
            connection.setConnectTimeout(timeout);
            connection.setReadTimeout(timeout);
            connection.setRequestMethod("POST");
            connection.setInstanceFollowRedirects(false);
            connection.setRequestProperty("Content-Type", "application/json");
            connection.setRequestProperty("Accept", "application/json");
            connection.setFixedLengthStreamingMode(request.length);
            connection.setDoOutput(true);
            try (OutputStream stream = connection.getOutputStream()) {
                stream.write(request);
            }
            connection.setReadTimeout(remaining(deadline));
            int status = connection.getResponseCode();
            if (status < 200 || status >= 300 || connection.getContentLength() > MAX_RESPONSE_BYTES) {
                throw new IOException("Streaming catalog request failed.");
            }
            try (InputStream stream = connection.getInputStream()) {
                ByteArrayOutputStream response = new ByteArrayOutputStream();
                byte[] buffer = new byte[8192];
                while (true) {
                    remaining(deadline);
                    int read = stream.read(buffer);
                    if (read == -1) break;
                    if (response.size() + read > MAX_RESPONSE_BYTES) throw new IOException("Streaming catalog page is too large.");
                    response.write(buffer, 0, read);
                }
                remaining(deadline);
                return new JSONObject(new String(response.toByteArray(), StandardCharsets.UTF_8));
            }
        } finally {
            connection.disconnect();
        }
    }

    static JSONObject parsePage(JSONObject response, String type, String country, int offset) throws JSONException {
        JSONArray errors = response.optJSONArray("errors");
        if (errors != null && errors.length() > 0) throw new JSONException("Streaming catalog returned an error.");
        JSONObject page = response.getJSONObject("data").getJSONObject("popularTitles");
        JSONArray edges = page.getJSONArray("edges");
        boolean hasNext = page.getJSONObject("pageInfo").getBoolean("hasNextPage");
        JSONArray items = new JSONArray();
        for (int i = 0; i < edges.length(); i++) {
            JSONObject content = child(child(edges.optJSONObject(i), "node"), "content");
            if (content == null) continue;
            String id = string(child(content, "externalIds"), "imdbId");
            String title = string(content, "title");
            if (id == null || !id.matches("tt[0-9]+") || title == null || title.trim().isEmpty()) continue;

            JSONObject item = new JSONObject().put("id", id).put("type", type).put("name", title);
            String poster = string(content, "posterUrl");
            if (poster != null) {
                Matcher match = POSTER.matcher(poster);
                if (match.find()) item.put("poster", "https://images.justwatch.com/poster/" + match.group(1) + "/s332/img");
            }
            int year = integer(content.opt("originalReleaseYear"), 0);
            if (year != 0) item.put("releaseInfo", Integer.toString(year));
            item.put("released", string(content, "originalReleaseDate"));
            JSONObject scoring = content.optJSONObject("scoring");
            Object score = scoring == null ? null : scoring.opt("imdbScore");
            if (score instanceof Number number && Double.isFinite(number.doubleValue())) {
                item.put("imdbRating", String.format(Locale.ROOT, "%.1f", number.doubleValue()));
            }
            items.put(item);
        }
        JSONObject result = new JSONObject().put("items", items).put("country", country);
        if (hasNext && edges.length() > 0 && offset + edges.length() <= MAX_OFFSET) {
            result.put("nextOffset", offset + edges.length());
        }
        return result;
    }

    private static JSONObject child(JSONObject parent, String key) {
        return parent == null ? null : parent.optJSONObject(key);
    }

    private static String string(JSONObject object, String key) {
        Object value = object == null ? null : object.opt(key);
        return value instanceof String text ? text : null;
    }

    private static String text(JSONObject object, String key) throws JSONException {
        String value = string(object, key);
        if (value == null && object.has(key)) throw new JSONException("Invalid streaming catalog request.");
        return value;
    }

    private static int integer(Object value, int fallback) {
        if (value instanceof Number number && number.doubleValue() == number.intValue()) return number.intValue();
        return fallback;
    }

    private static int remaining(long deadline) throws IOException {
        long remaining = deadline - SystemClock.elapsedRealtime();
        if (remaining <= 0 || Thread.currentThread().isInterrupted()) throw new IOException("Streaming catalog request timed out.");
        return (int) remaining;
    }
}
