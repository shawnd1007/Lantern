package org.lanternplayer.android;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.Locale;

final class AddonTransport {
    private static final int MAX_BYTES = 8 * 1024 * 1024;
    private static final int MAX_REDIRECTS = 5;

    private AddonTransport() {}

    static URL networkUrl(String value, boolean addon) throws IOException {
        try {
            if (value.length() > 32768 || value.chars().anyMatch(c -> c <= 32 || c == 127)) {
                throw new IllegalArgumentException();
            }
            URI uri = new URI(value).parseServerAuthority();
            String scheme = uri.getScheme();
            String host = uri.getHost();
            if (host == null || uri.getRawUserInfo() != null || uri.getPort() > 65535
                    || host.toLowerCase(Locale.ROOT).contains(QuickSetup.HOST)
                    || host.toLowerCase(Locale.ROOT).contains("lantern-playback.invalid")) {
                throw new IllegalArgumentException();
            }
            boolean loopback = switch (host.toLowerCase(Locale.ROOT)) {
                case "localhost", "127.0.0.1", "[::1]" -> true;
                default -> false;
            };
            if (!"https".equalsIgnoreCase(scheme) &&
                    !("http".equalsIgnoreCase(scheme) && (!addon || loopback))) {
                throw new IllegalArgumentException();
            }
            return uri.toURL();
        } catch (Exception invalid) {
            throw new IOException("Use an HTTPS URL or a local add-on URL.");
        }
    }

    static String fetch(String value, int timeoutMs) throws IOException {
        return new String(fetchBytes(value, timeoutMs, true, MAX_BYTES, "application/json"), StandardCharsets.UTF_8);
    }

    static byte[] fetchSubtitle(String value, int timeoutMs) throws IOException {
        return fetchBytes(value, timeoutMs, false, 512 * 1024, "*/*");
    }

    private static byte[] fetchBytes(String value, int timeoutMs, boolean addon, int maxBytes, String accept)
            throws IOException {
        URL url = networkUrl(value, addon);
        int timeout = Math.max(500, Math.min(timeoutMs, 15000));
        long deadline = android.os.SystemClock.elapsedRealtime() + timeout;
        for (int redirect = 0; redirect <= MAX_REDIRECTS; redirect++) {
            HttpURLConnection connection = (HttpURLConnection) url.openConnection();
            try {
                connection.setConnectTimeout(remaining(deadline));
                connection.setReadTimeout(remaining(deadline));
                connection.setInstanceFollowRedirects(false);
                connection.setRequestProperty("Accept", accept);
                int status = connection.getResponseCode();
                switch (status) {
                    case 301, 302, 303, 307, 308 -> {
                        String location = connection.getHeaderField("Location");
                        if (location == null) throw new IOException();
                        URL next = networkUrl(new URL(url, location).toString(), addon);
                        if ("https".equals(url.getProtocol()) && !"https".equals(next.getProtocol())) {
                            throw new IOException();
                        }
                        url = next;
                        continue;
                    }
                    default -> {
                        if (status < 200 || status >= 300) throw new IOException();
                        try (InputStream stream = connection.getInputStream()) {
                            ByteArrayOutputStream body = new ByteArrayOutputStream();
                            byte[] buffer = new byte[8192];
                            while (true) {
                                remaining(deadline);
                                int count = stream.read(buffer);
                                if (count == -1) break;
                                if (body.size() + count > maxBytes) throw new IOException();
                                body.write(buffer, 0, count);
                            }
                            return body.toByteArray();
                        }
                    }
                }
            } finally {
                connection.disconnect();
            }
        }
        throw new IOException();
    }

    private static int remaining(long deadline) throws IOException {
        long remaining = deadline - android.os.SystemClock.elapsedRealtime();
        if (remaining <= 0 || Thread.currentThread().isInterrupted()) throw new IOException();
        return (int) remaining;
    }
}
