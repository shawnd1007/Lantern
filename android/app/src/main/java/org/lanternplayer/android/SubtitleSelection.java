package org.lanternplayer.android;

import java.util.Locale;
import java.util.regex.Pattern;

/** One source's subtitle preferences. Higher scores win, with zero for ineligible tracks. */
record SubtitleSelection(String mode, String language) {
    private static final Pattern FORCED = Pattern.compile("\\bforced\\b");
    private static final Pattern NEGATED = Pattern.compile("\\b(?:non|not|no)\\s+forced\\b|\\bforced\\s+(?:no|false)\\b");
    private static final Pattern CAPTIONS = Pattern.compile("\\b(?:sdh|cc|closed captions?|hearing impaired)\\b");
    private static final Pattern COMMENTARY = Pattern.compile("\\bcommentary\\b");
    private static final Pattern SEPARATORS = Pattern.compile("[^\\p{L}\\p{N}]+");
    private static final Pattern GENERIC_FORCED = Pattern.compile(
            "(?:forced|for|foreign|language|dialogue|dialog|parts|signs|songs|only|subtitles?|subs|[0-9]+)(?: |$)");

    SubtitleSelection {
        language = languageCode(normalize(language).split(" ", 2)[0]);
    }

    static boolean isForced(String label, boolean flagged) {
        return flagged || forcedLabel(normalize(label));
    }

    private static boolean forcedLabel(String name) {
        return FORCED.matcher(name).find() && !NEGATED.matcher(name).find();
    }

    int score(String lang, String label, boolean flagged, boolean captioned) {
        if (language.isEmpty() || !("forced".equals(mode) || "always".equals(mode))) return 0;
        String name = normalize(label);
        boolean forced = flagged || forcedLabel(name);
        if ((!forced && "forced".equals(mode)) || COMMENTARY.matcher(name).find()) return 0;

        String code = languageCode(normalize(lang).split(" ", 2)[0]);
        if (code.isEmpty()) {
            // Untagged MKV tracks often put the language in their title. Never treat
            // an explicitly foreign title as a generic forced track.
            for (String word : name.split(" ")) {
                if (!word.equals("in") && languageCode(word).equals(language)) return quality(forced, captioned, name);
            }
            return forced && GENERIC_FORCED.matcher(name).replaceAll("").isEmpty() ? 1 : 0;
        }
        return code.equals(language) ? quality(forced, captioned, name) : 0;
    }

    private static int quality(boolean forced, boolean captioned, String name) {
        if (forced) return 2;
        return captioned || CAPTIONS.matcher(name).find() ? 3 : 4;
    }

    private static String normalize(String text) {
        return text == null ? "" : SEPARATORS.matcher(text.toLowerCase(Locale.ROOT)).replaceAll(" ").trim();
    }

    // ISO 639-2 terminology and bibliographic codes for the languages in Settings.
    private static String languageCode(String code) {
        return switch (code) {
            case "und", "unknown", "undetermined" -> "";
            case "eng", "english" -> "en";
            case "spa", "spanish", "español" -> "es";
            case "fra", "fre", "french", "français" -> "fr";
            case "deu", "ger", "german", "deutsch" -> "de";
            case "ita", "italian", "italiano" -> "it";
            case "por", "portuguese", "português" -> "pt";
            case "rus", "russian", "русский" -> "ru";
            case "jpn", "japanese", "日本語" -> "ja";
            case "kor", "korean", "한국어" -> "ko";
            case "zho", "chi", "chinese", "中文" -> "zh";
            case "hin", "hindi" -> "hi";
            case "ara", "arabic", "العربية" -> "ar";
            case "nld", "dut", "dutch", "nederlands" -> "nl";
            case "dan", "danish", "dansk" -> "da";
            case "fin", "finnish", "suomi" -> "fi";
            case "nor", "nb", "nob", "nn", "nno", "norwegian", "norsk", "bokmål", "nynorsk" -> "no";
            case "swe", "swedish", "svenska" -> "sv";
            case "hun", "hungarian", "magyar" -> "hu";
            case "pol", "polish", "polski" -> "pl";
            case "ces", "cze", "czech", "čeština" -> "cs";
            case "ell", "gre", "greek", "ελληνικά" -> "el";
            case "heb", "iw", "hebrew", "עברית" -> "he";
            case "ind", "in", "indonesian" -> "id";
            case "ron", "rum", "romanian", "română" -> "ro";
            case "tha", "thai", "ไทย" -> "th";
            case "tur", "turkish", "türkçe" -> "tr";
            case "ukr", "ukrainian", "українська" -> "uk";
            case "vie", "vietnamese" -> "vi";
            default -> code;
        };
    }
}
