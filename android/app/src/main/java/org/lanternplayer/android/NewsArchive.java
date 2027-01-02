package org.lanternplayer.android;

import static org.lanternplayer.android.NewsIndex.UNSUPPORTED;

import java.nio.charset.StandardCharsets;
import java.util.regex.Pattern;

/** Locate stored video bytes in a RAR4/5 volume. Never extract paths or unpack compressed members. */
final class NewsArchive {
    record Member(int offset, long size, boolean before, boolean after, String name) {}
    private final byte[] bytes;
    private final int limit;
    private int pos;
    private static final Pattern VIDEO = Pattern.compile("(?i)\\.(mkv|mp4|m4v|avi|ts|m2ts|webm|mov)\\b");
    static boolean video(String name) { return VIDEO.matcher(name).find(); }

    NewsArchive(byte[] data) {
        bytes = data;
        limit = Math.min(262144, data.length);
    }

    private void require(boolean valid) throws NewsIndex.Failure {
        if (!valid) throw new NewsIndex.Failure(UNSUPPORTED);
    }

    private long fixed(int count) throws NewsIndex.Failure {
        require(pos >= 0 && pos + count <= limit);
        long value = 0;
        for (int n = 0; n < count; n++) value |= (long) (bytes[pos++] & 255) << (8 * n);
        return value;
    }

    private long vint() throws NewsIndex.Failure {
        long value = 0;
        for (int shift = 0; shift <= 42; shift += 7) {
            int b = (int) fixed(1);
            value |= (long) (b & 127) << shift;
            if (b < 128) return value;
        }
        throw new NewsIndex.Failure(UNSUPPORTED);
    }

    private int bounded(long value) throws NewsIndex.Failure {
        require(value >= 0 && value <= limit);
        return (int) value;
    }

    Member read() throws NewsIndex.Failure {
        require(fixed(4) == 0x21726152 && fixed(2) == 0x071a);
        long version = fixed(1);
        require(version == 0 || version == 1 && fixed(1) == 0);
        for (int block = 0; block < 16; block++) {
            int offset, length;
            long size;
            boolean before, after;
            if (version == 1) {
                pos += 4;
                long header = vint();
                offset = bounded(pos + header);
                long type = vint(), flags = vint();
                int extra = (flags & 1) != 0 ? bounded(vint()) : 0;
                size = (flags & 2) != 0 ? vint() : 0;
                require(offset > pos);
                if (type == 1 || type == 3) { pos = bounded(offset + size); continue; }
                require(type == 2);
                long fileFlags = vint();
                vint(); // unpacked size
                vint(); // attributes
                if ((fileFlags & 2) != 0) pos += 4;
                if ((fileFlags & 4) != 0) pos += 4;
                require((vint() & 0x380) == 0);
                vint(); // host OS
                length = bounded(vint());
                before = (flags & 8) != 0;
                after = (flags & 16) != 0;
                int nameAt = pos;
                pos = offset - extra;
                require(pos >= nameAt + length);
                while (pos < offset) {
                    long count = vint();
                    int next = bounded(pos + count);
                    require(count > 0 && next <= offset && vint() != 1 && pos <= next);
                    pos = next;
                }
                pos = nameAt;
            } else {
                int start = pos;
                pos += 2;
                long type = fixed(1), flags = fixed(2);
                offset = bounded(start + fixed(2));
                require(offset >= pos);
                if (type == 0x73) { require((flags & 0x80) == 0); pos = offset; continue; }
                require(type == 0x74 && (flags & 4) == 0);
                size = fixed(4);
                pos += 14;
                require(fixed(1) == 0x30);
                length = (int) fixed(2);
                pos += 4;
                if ((flags & 0x100) != 0) {
                    long high = fixed(4);
                    require(high < 256);
                    size += high << 32;
                    pos += 4;
                }
                before = (flags & 1) != 0;
                after = (flags & 2) != 0;
            }
            require(pos + length <= offset && size <= (1L << 40));
            int end = pos;
            while (end < pos + length && bytes[end] != 0) end++;
            String name = new String(bytes, pos, end - pos, StandardCharsets.UTF_8);
            if (size == 0 || (!before && !after && size < limit - offset && !video(name))) {
                pos = bounded(offset + size);
                continue;
            }
            return new Member(offset, size, before, after, name);
        }
        throw new NewsIndex.Failure(UNSUPPORTED);
    }
}
