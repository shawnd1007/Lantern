package org.lanternplayer.android;

import static org.lanternplayer.android.NewsIndex.*;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import java.util.TreeMap;
import java.util.regex.Pattern;

/** Random access to one direct video or the stored member of a split RAR set. */
final class NewsStream {
    interface Articles {
        NewsConnection.Part get(String id) throws IOException;
        default void prefetch(String id) throws IOException {}
    }
    private static final Pattern SKIP = Pattern.compile("(?i)\\.(par2|nfo|sfv|srt|jpg|png)\\b|\\bsample\\b");
    private static final Pattern RAR = Pattern.compile("(?i)(?:\\.part(\\d{1,4})\\.rar|\\.rar|\\.r(\\d{2,3}))\\b");
    private final Articles articles;
    private final List<Volume> volumes = new ArrayList<>();
    private final String member;
    final long length;

    private static final class Volume {
        final List<String> ids;
        final long size;
        long total;
        int stride, header;
        Volume(File file, long size) { this.ids = file.ids; this.size = size; }
    }

    NewsStream(List<File> files, Articles articles) throws IOException {
        this.articles = articles;
        TreeMap<Integer, File> parts = new TreeMap<>();
        File biggest = null;
        long packed = 0;
        boolean duplicate = false;
        for (File file : files) {
            if (SKIP.matcher(file.subject).find()) continue;
            if (biggest == null || file.bytes > biggest.bytes) biggest = file;
            var match = RAR.matcher(file.subject);
            if (match.find()) {
                int index = match.group(1) != null ? Integer.parseInt(match.group(1))
                        : match.group(2) != null ? Integer.parseInt(match.group(2)) + 1 : 0;
                if (parts.put(index, file) != null) duplicate = true;
                packed += file.bytes;
            }
        }
        if (biggest == null) throw new Failure(UNSUPPORTED);
        List<File> chosen = new ArrayList<>();
        if (packed >= biggest.bytes) {
            if (duplicate || parts.size() > 4096 || parts.lastKey() - parts.firstKey() + 1 != parts.size())
                throw new Failure(MISSING);
            chosen.addAll(parts.values());
        } else chosen.add(biggest);
        int last = chosen.size() - 1;
        articles.prefetch(chosen.get(0).ids.get(0));
        if (last > 0) articles.prefetch(chosen.get(1).ids.get(0));
        if (last > 1) articles.prefetch(chosen.get(last).ids.get(0));
        var first = articles.get(chosen.get(0).ids.get(0));
        byte[] b = first.data();
        if (b.length < 4 || b[0] != 'R' || b[1] != 'a' || b[2] != 'r' || b[3] != '!') {
            boolean mkv = b.length >= 4 && b[0] == 0x1a && b[1] == 0x45 && b[2] == (byte) 0xdf && b[3] == (byte) 0xa3;
            boolean mp4 = b.length >= 8 && b[4] == 'f' && b[5] == 't' && b[6] == 'y' && b[7] == 'p';
            if (last > 0 || !(mkv || mp4 || NewsArchive.video(first.name()) || NewsArchive.video(biggest.subject)))
                throw new Failure(UNSUPPORTED);
            length = first.total();
            member = null;
            volumes.add(new Volume(biggest, length));
            return;
        }
        var h = new NewsArchive(b).read();
        member = h.name();
        if (h.before() || h.after() != (last > 0) || !NewsArchive.video(member)) throw new Failure(UNSUPPORTED);
        long size = h.size(), sum = 0;
        for (int i = 0; i <= last; i++) {
            File file = chosen.get(i);
            if (i > 0 && (i == 1 || i == last)) {
                var header = new NewsArchive(articles.get(file.ids.get(0)).data()).read();
                if (!member.equals(header.name()) || !header.before() || header.after() != (i < last)) throw new Failure(MISSING);
                size = header.size();
            }
            volumes.add(new Volume(file, size));
            sum += size;
        }
        length = sum;
    }

    private void resolve(Volume volume, int index) throws IOException {
        if (volume.stride != 0) return;
        var first = articles.get(volume.ids.get(0));
        if (first.start() != 0 || first.data().length == 0) throw new Failure(MISSING);
        if (member != null) {
            var header = new NewsArchive(first.data()).read();
            if (!member.equals(header.name()) || header.size() != volume.size || header.before() != (index > 0)
                    || header.after() != (index + 1 < volumes.size())) throw new Failure(MISSING);
            volume.header = header.offset();
        }
        if (volume.size + volume.header > first.total()) throw new Failure(MISSING);
        volume.total = first.total();
        volume.stride = first.data().length;
    }

    synchronized int read(long offset, byte[] buffer, int dest, int count) throws IOException {
        if (count == 0) return 0;
        if (offset == length) return -1;
        if (offset < 0 || offset > length) throw new Failure(MISSING);
        for (int index = 0; index < volumes.size(); index++) {
            Volume v = volumes.get(index);
            if (offset >= v.size) { offset -= v.size; continue; }
            resolve(v, index);
            if (v.size - offset < 4_000_000 && index + 1 < volumes.size())
                articles.prefetch(volumes.get(index + 1).ids.get(0));
            long point = offset + v.header;
            int low = 0, high = v.ids.size(), i = (int) Math.min(high - 1, point / v.stride);
            while (low < high) {
                var part = articles.get(v.ids.get(i));
                if (part.total() != v.total) throw new Failure(MISSING);
                long local = point - part.start();
                if (local < 0) high = i;
                else if (local >= part.data().length) low = i + 1;
                else {
                    for (int n = i + 1; n < Math.min(i + 7, v.ids.size()); n++) articles.prefetch(v.ids.get(n));
                    int len = (int) Math.min(Math.min(count, part.data().length - local), v.size - offset);
                    System.arraycopy(part.data(), (int) local, buffer, dest, len);
                    return len;
                }
                i = (low + high) / 2;
            }
            break;
        }
        throw new Failure(MISSING);
    }
}
