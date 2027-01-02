package org.lanternplayer.android;

import java.io.Closeable;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;
import java.util.zip.CRC32;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;
import okio.BufferedSource;
import okio.Okio;
import org.json.JSONObject;

final class NewsConnection implements Closeable {
    private static final String HOST = "news.newshosting.com";
    static final String LOGIN = "Newshosting rejected the username or password.";
    static final String SERVER = "Cannot reach Newshosting. Check your connection or connection limit.";
    private final Socket socket = new Socket();
    private SSLSocket tls;
    private BufferedSource input;

    void login(JSONObject credentials) throws IOException {
        socket.connect(new InetSocketAddress(HOST, 563), 8000);
        socket.setSoTimeout(12000);
        tls = (SSLSocket) ((SSLSocketFactory) SSLSocketFactory.getDefault()).createSocket(socket, HOST, 563, true);
        SSLParameters parameters = tls.getSSLParameters();
        parameters.setEndpointIdentificationAlgorithm("HTTPS");
        tls.setSSLParameters(parameters);
        tls.startHandshake();
        input = Okio.buffer(Okio.source(tls));
        int code = response(null);
        if (code != 200 && code != 201) throw new NewsIndex.Failure(SERVER);
        code = response("AUTHINFO USER " + credentials.optString("user"));
        if (code == 381) code = response("AUTHINFO PASS " + credentials.optString("password"));
        if (code != 281) throw new NewsIndex.Failure(code == 481 || code == 502 ? LOGIN : SERVER);
    }

    private int response(String command) throws IOException {
        if (command != null) tls.getOutputStream().write((command + "\r\n").getBytes(StandardCharsets.UTF_8));
        String line = input.readUtf8LineStrict(4096);
        if (line.length() < 3) throw new IOException();
        try { return Integer.parseInt(line.substring(0, 3)); }
        catch (NumberFormatException invalid) { throw new IOException(); }
    }

    Part article(String id) throws IOException {
        if (response("BODY <" + id + ">") != 222) throw new NewsIndex.Failure(NewsIndex.MISSING);
        return decode(input);
    }

    @Override public void close() {
        try { socket.close(); } catch (IOException ignored) {}
    }

    record Part(long start, long total, String name, byte[] data) {}
    private static Map<String, String> fields(String line) {
        Map<String, String> values = new HashMap<>();
        for (String pair : line.split(" ")) {
            int split = pair.indexOf('=');
            if (pair.startsWith("name=")) break;
            if (split > 0) values.put(pair.substring(0, split), pair.substring(split + 1));
        }
        return values;
    }

    // Consume the full NNTP multiline response before reusing this socket.
    static Part decode(BufferedSource source) throws IOException {
        NewsIndex.Failure damaged = new NewsIndex.Failure(NewsIndex.MISSING);
        try {
            String header = source.readUtf8LineStrict(4096);
            for (int i = 0; !header.startsWith("=ybegin "); i++) {
                if (i >= 32 || header.equals(".")) throw damaged;
                header = source.readUtf8LineStrict(4096);
            }
            int nameAt = header.indexOf(" name=");
            String name = nameAt < 0 ? "" : header.substring(nameAt + 6);
            long total = Long.parseLong(fields(header).get("size")), start = 0, end = total;
            if (total <= 0 || total > 1L << 40) throw damaged;
            if (source.rangeEquals(0, okio.ByteString.encodeUtf8("=ypart "))) {
                Map<String, String> part = fields(source.readUtf8LineStrict(4096));
                start = Long.parseLong(part.get("begin")) - 1;
                end = Long.parseLong(part.get("end"));
            }
            if (start < 0 || end > total || end <= start || end - start > 8 << 20) throw damaged;
            byte[] data = new byte[(int) (end - start)];
            int position = 0;
            byte[] line = new byte[8192];
            var footer = okio.ByteString.encodeUtf8("=yend ");
            int budget = 8 << 20;
            while (!source.rangeEquals(0, footer)) {
                int length = (int) source.indexOf((byte) '\n', 0, line.length);
                if (length < 1 || (budget -= length + 1) < 0) throw damaged;
                source.require(length + 1);
                int count = 0;
                while (count < length + 1) count += source.read(line, count, length + 1 - count);
                if (line[length - 1] != '\r') throw damaged;
                length--;
                if (length == 1 && line[0] == '.') throw damaged;
                int i = length >= 2 && line[0] == '.' && line[1] == '.' ? 1 : 0;
                for (; i < length; i++) {
                    int value = line[i];
                    if (value == '=') {
                        if (++i == length) throw damaged;
                        value = line[i] - 64;
                    }
                    if (position >= data.length) throw damaged;
                    data[position++] = (byte) (value - 42);
                }
            }
            Map<String, String> fields = fields(source.readUtf8LineStrict(4096));
            if (position != data.length || position != Long.parseLong(fields.get("size"))) throw damaged;
            String hex = fields.get("pcrc32");
            if (hex == null && position == total) hex = fields.get("crc32");
            if (hex != null) {
                CRC32 crc = new CRC32();
                crc.update(data);
                if (!hex.matches("[0-9a-fA-F]{1,8}") || crc.getValue() != Long.parseLong(hex, 16)) throw damaged;
            }
            for (int i = 0; !source.readUtf8LineStrict(4096).equals("."); i++) if (i >= 16) throw damaged;
            return new Part(start, total, name, data);
        } catch (NumberFormatException invalid) { throw damaged; }
    }
}
