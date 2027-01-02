package org.lanternplayer.android;

import static org.junit.Assert.*;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import okio.Buffer;
import org.json.JSONObject;
import org.junit.Test;

public class NewsTest {
    private static NewsIndex xml(String data, boolean grab) throws IOException {
        return new NewsIndex().parse(new ByteArrayInputStream(data.getBytes(StandardCharsets.UTF_8)), grab);
    }

    @Test public void queries() {
        var movie = NewsIndex.search("fixture", "stream/movie/tt0123456.json");
        assertEquals("0123456", movie.queryParameter("imdbid"));
        assertEquals("movie", movie.queryParameter("t"));
        var episode = NewsIndex.search("fixture", "stream/series/tt0123456:2:4.json");
        assertEquals("tvsearch", episode.queryParameter("t"));
        assertEquals("2", episode.queryParameter("season"));
        assertEquals("4", episode.queryParameter("ep"));
        assertNull(NewsIndex.search("fixture", "stream/series/tt0123456.json"));
        assertNull(NewsIndex.search("fixture", "stream/movie/tt0123456&apikey=bad.json"));
    }

    @Test public void rssAndErrors() throws Exception {
        var rss = xml("<rss><channel><item><title><![CDATA[Fixture & test]]></title>" +
                "<guid>https://example.org/details/release_1</guid><enclosure length='4294967296' " +
                "url='https://example.org/?id=xyz&amp;apikey=secret'/></item></channel></rss>", false);
        assertEquals(new NewsIndex.Release("xyz", "Fixture & test", 4294967296L), rss.results.get(0));
        assertEquals(NewsIndex.QUOTA, assertThrows(IOException.class, () -> xml("<error code='500'/>", false)).getMessage());
        assertEquals(NewsIndex.KEY, assertThrows(IOException.class, () -> xml("<error code='100'/>", true)).getMessage());
        assertThrows(IOException.class, () -> xml("<!DOCTYPE rss [<!ENTITY x 'bad'>]><rss/>", false));
        assertThrows(IOException.class, () -> xml("<html/>", true));
    }

    @Test public void rejectBadArticles() throws Exception {
        String prefix = "<nzb><file subject='movie.mkv'><segments><segment bytes='123' number='";
        String suffix = "</segment></segments></file></nzb>";
        for (String invalid : new String[]{"1'>bad&#13;CMD", "1'>&lt;abc&gt;", "2'>gap"})
            assertTrue(xml(prefix + invalid + suffix, true).files.isEmpty());
        assertEquals("msg@test", xml(prefix + "1'>msg@test" + suffix, true).files.get(0).ids.get(0));
    }

    @Test public void yencEscapesDotStuffingOffsetsAndChecksums() throws Exception {
        String body = "=ybegin part=2 line=128 size=7 name=video file.mkv\r\n=ypart begin=4 end=6\r\n" +
                "..=@A\r\n=yend size=3\r\n.\r\n";
        var part = NewsConnection.decode(new Buffer().writeUtf8(body));
        assertEquals(3, part.start());
        assertEquals("video file.mkv", part.name());
        assertArrayEquals(new byte[]{4, -42, 23}, part.data());
        assertThrows(IOException.class, () -> NewsConnection.decode(new Buffer().writeUtf8(
                body.replace("size=3", "size=3 pcrc32=00000000"))));
        assertThrows(IOException.class, () -> NewsConnection.decode(new Buffer().writeUtf8(body.replace("end=6", "end=7"))));
    }

    @Test public void seekUnevenArticles() throws Exception {
        var file = new NewsIndex.File("video.mkv");
        file.ids.addAll(List.of("1","2","3"));
        file.bytes = 11;
        Map<String,NewsConnection.Part> parts = Map.of(
                "1", new NewsConnection.Part(0, 9, "video.mkv", new byte[]{0,1}),
                "2", new NewsConnection.Part(2, 9, "video.mkv", new byte[]{2,3,4,5,6}),
                "3", new NewsConnection.Part(7, 9, "video.mkv", new byte[]{7,8}));
        var stream = new NewsStream(List.of(file), parts::get);
        byte[] data = new byte[9];
        for (int i : new int[]{8,4,0,2,7,5,1,3,6}) assertEquals(1, stream.read(i, data, i, 1));
        assertArrayEquals(new byte[]{0,1,2,3,4,5,6,7,8}, data);
        assertEquals(-1, stream.read(9, data, 0, 1));
    }

    private static NewsConnection.Part rar(int flags, byte payload) {
        byte[] bytes = new Buffer().writeUtf8("Rar!").writeByte(26).writeByte(7).writeByte(0)
                .writeShortLe(0).writeByte(0x74).writeShortLe(flags).writeShortLe(37)
                .writeIntLe(1).write(new byte[14]).writeByte(0x30).writeShortLe(5).writeIntLe(0)
                .writeUtf8("v.mkv").writeByte(payload).readByteArray();
        return new NewsConnection.Part(0, bytes.length, "", bytes);
    }

    @Test public void splitRarIsSeekableAndRejectsEncryption() throws Exception {
        var a = new NewsIndex.File("set.part01.rar");
        var b = new NewsIndex.File("set.part02.rar");
        a.ids.add("a"); b.ids.add("b");
        a.bytes = b.bytes = 38;
        var stream = new NewsStream(List.of(b, a), Map.of("a", rar(2, (byte) 10), "b", rar(1, (byte) 20))::get);
        assertEquals(2, stream.length);
        byte[] buf = new byte[2];
        stream.read(1, buf, 1, 1);
        stream.read(0, buf, 0, 1);
        assertArrayEquals(new byte[]{10,20}, buf);
        assertThrows(IOException.class, () -> new NewsArchive(rar(4, (byte) 1).data()).read());
    }

    @Test public void setupAndRemoval() throws Exception {
        String scope = QuickSetup.randomToken(), revision = QuickSetup.randomToken();
        var store = new QuickSetup.Storage() {
            JSONObject state = new JSONObject();
            public JSONObject read(String s) { return state; }
            public void write(String s, JSONObject value) { state = value; }
        };
        var service = new NewsService() {
            @Override void check(JSONObject account, long deadline) { assertEquals(" keep ", account.optString("password")); }
            @Override JSONObject request(JSONObject account, String path, long end, Token token) throws Exception {
                if (path.equals("manifest.json")) return super.request(account, path, end, token);
                return new JSONObject().put("handle", token.issue("release-id"));
            }
        };
        QuickSetup setup = new QuickSetup(store, null, service);
        JSONObject account = new JSONObject().put("user","viewer").put("password"," keep ").put("apiKey","testfixture");
        JSONObject input = new JSONObject().put("consent", true).put("usenet", account);
        var result = setup.configure(input, scope, "", revision, System.nanoTime() + TimeUnit.SECONDS.toNanos(10));
        assertFalse(result.has("error"));
        assertFalse(result.toString().contains("testfixture"));
        assertTrue(setup.request(NewsService.MANIFEST, 1000, scope, revision).contains("Usenet"));
        String path = NewsService.MANIFEST.replace("manifest", "stream/movie/tt1234567");
        String token = new JSONObject(setup.request(path, 1000, scope, revision)).getString("handle");
        assertFalse(token.contains("release-id"));
        assertNull(setup.selection(token, QuickSetup.randomToken(), revision));
        assertEquals("release-id", setup.selection(token, scope, revision).id());
        JSONObject external = new JSONObject().put("url", token);
        setup.preparePlayback(external, scope, revision);
        assertEquals("", external.getString("url"));
        account.put("user", "viewer\r\nINJECT");
        assertTrue(setup.configure(input, scope, revision, QuickSetup.randomToken(), Long.MAX_VALUE).has("error"));
        assertTrue(setup.request(NewsService.MANIFEST, 1000, scope, revision).contains("Usenet"));
        setup.retire(scope, revision);
        assertNull(setup.selection(token, scope, revision));
        assertThrows(IOException.class, () -> setup.request(NewsService.MANIFEST, 1000, scope, revision));
    }
}
