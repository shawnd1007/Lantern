package org.lanternplayer.android;

import android.net.Uri;
import android.util.Base64;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.extractor.text.DefaultSubtitleParserFactory;
import androidx.media3.extractor.text.SubtitleParser;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.Charset;
import java.nio.charset.StandardCharsets;
import org.json.JSONObject;

/** Validate sidecars before giving them to Media3 so a bad subtitle cannot take down the video. */
@UnstableApi
final class SubtitleFiles {
    private SubtitleFiles() {}

    static MediaItem.SubtitleConfiguration load(JSONObject track, int timeoutMs) {
        try {
            String text = decode(AddonTransport.fetchSubtitle(track.optString("url"), timeoutMs));
            String mime = text.startsWith("WEBVTT") ? MimeTypes.TEXT_VTT :
                    text.contains("[Script Info]") || text.contains("[Events]") ? MimeTypes.TEXT_SSA :
                    MimeTypes.APPLICATION_SUBRIP;
            byte[] bytes = text.getBytes(StandardCharsets.UTF_8);
            Format format = new Format.Builder().setSampleMimeType(mime).build();
            boolean[] hasCues = { false };
            new DefaultSubtitleParserFactory().create(format).parse(bytes, SubtitleParser.OutputOptions.allCues(),
                    cues -> hasCues[0] = true);
            if (!hasCues[0]) return null;

            Uri data = Uri.parse("data:" + mime + ";base64," + Base64.encodeToString(bytes, Base64.NO_WRAP));
            return new MediaItem.SubtitleConfiguration.Builder(data).setMimeType(mime)
                    .setSelectionFlags(track.optBoolean("forced") ? C.SELECTION_FLAG_FORCED : 0)
                    .setLanguage(track.optString("lang")).setLabel(track.optString("label", null)).build();
        } catch (IOException | RuntimeException unavailable) {
            return null;
        }
    }

    private static String decode(byte[] bytes) {
        if (bytes.length >= 2) {
            int marker = ByteBuffer.wrap(bytes).getShort() & 0xffff;
            if (marker == 0xfffe || marker == 0xfeff) return new String(bytes, StandardCharsets.UTF_16);
        }
        String text;
        try {
            text = StandardCharsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString();
        } catch (CharacterCodingException legacyEncoding) {
            text = new String(bytes, Charset.forName("windows-1252"));
        }
        return text.startsWith("\ufeff") ? text.substring(1) : text;
    }
}
