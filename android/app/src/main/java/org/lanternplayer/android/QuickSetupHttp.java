package org.lanternplayer.android;

import java.io.IOException;
import java.util.concurrent.TimeUnit;
import okhttp3.HttpUrl;
import okhttp3.MediaType;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.RequestBody;
import okhttp3.Response;
import org.json.JSONObject;

/** Dedicated client. Never forward authorization, provisioning bodies or configured paths off origin. */
final class QuickSetupHttp implements QuickSetup.Network {
    private final OkHttpClient client = new OkHttpClient.Builder()
            .followRedirects(false).followSslRedirects(false).retryOnConnectionFailure(false).build();

    static HttpUrl redirect(HttpUrl from, String location) throws IOException {
        HttpUrl to = location == null ? null : from.resolve(location);
        if (to == null || !to.isHttps() || !to.host().equals(from.host()) || to.port() != from.port()
                || !to.username().isEmpty() || !to.password().isEmpty()) throw new IOException();
        return to;
    }

    public QuickSetup.Response send(String url, String bearer, JSONObject post, long deadline) throws Exception {
        HttpUrl target = HttpUrl.get(url);
        for (int hop = 0; hop <= 3; hop++) {
            Request.Builder request = new Request.Builder().url(target).header("Accept", "application/json");
            if (bearer != null) request.header("Authorization", "Bearer " + bearer);
            if (post != null) request.post(RequestBody.create(post.toString(), MediaType.get("application/json")));
            var call = client.newCall(request.build());
            long left = deadline - System.nanoTime();
            if (left <= 0 || Thread.currentThread().isInterrupted()) throw new IOException();
            call.timeout().timeout(left, TimeUnit.NANOSECONDS);
            try (Response response = call.execute()) {
                if (response.isRedirect() && bearer == null && post == null) {
                    target = redirect(target, response.header("Location"));
                    continue;
                }
                if (!response.isSuccessful()) return new QuickSetup.Response(response.code(), null);
                long limit = bearer != null || post != null || url.endsWith("/manifest.json")
                        ? 2 * 1024 * 1024 : 8 * 1024 * 1024;
                var stream = response.body().source();
                if (stream.request(limit + 1)) throw new IOException();
                return new QuickSetup.Response(response.code(), new JSONObject(stream.readUtf8()));
            }
        }
        throw new IOException();
    }
}
