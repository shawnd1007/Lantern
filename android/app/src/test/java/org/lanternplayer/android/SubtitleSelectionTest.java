package org.lanternplayer.android;

/**
 * From android/ with JDK 17+:
 * javac -encoding UTF-8 -d build/sub-tests app/src/main/java/org/lanternplayer/android/SubtitleSelection.java app/src/test/java/org/lanternplayer/android/SubtitleSelectionTest.java
 * java -cp build/sub-tests org.lanternplayer.android.SubtitleSelectionTest
 */
public final class SubtitleSelectionTest {
    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    public static void main(String[] args) {
        SubtitleSelection forced = new SubtitleSelection("forced", "en");
        int marked = forced.score("eng", null, true, false);
        check(marked > 0, "container forced flag");
        check(forced.score("EN-us", "Forced for foreign language", false, false) == marked, "forced label");
        check(forced.score("und", "English [FORCED]", false, false) == marked, "language in label");
        int unknown = forced.score("und", "Forced for foreign language", false, false);
        check(unknown > 0 && marked > unknown, "prefer known language over unspecified forced fallback");
        check(forced.score(null, null, true, false) == unknown, "untagged forced flag");
        check(forced.score("und", "Spanish Forced", false, false) == 0, "avoid foreign label");
        check(forced.score("es", "English Forced", true, false) == 0, "trust explicit language over label");
        check(forced.score("eng", "Commentary", true, false) == 0, "skip commentary");
        for (String name : new String[]{"English", "Non-forced", "Unforced", "Not Forced", "Forced: false", "SDH"}) {
            check(!SubtitleSelection.isForced(name, false), name);
            check(forced.score("en", name, false, false) == 0, "unmarked full track " + name);
        }
        check(SubtitleSelection.isForced("eng_FORCED.srt", false), "sidecar label");
        check(SubtitleSelection.isForced(null, true), "status includes container flag");
        check(new SubtitleSelection("off", "en").score("en", "Forced", true, false) == 0, "off");
        check(new SubtitleSelection("always", "").score("en", "English", false, false) == 0, "no preference");
        SubtitleSelection always = new SubtitleSelection("always", "en");
        int full = always.score("en_GB", null, false, false);
        int sdh = always.score("en", "English SDH", false, false);
        int partial = always.score("en", "Forced", false, false);
        check(full > sdh && sdh > partial && partial > 0, "late full track improves on SDH and forced");
        check(always.score("en", "CC", false, false) == sdh, "closed captions");
        check(always.score("en", null, false, true) == sdh, "native caption role");
        check(always.score("en", "Director commentary", false, false) == 0, "commentary");
        check(always.score("de", null, false, false) == 0, "no fallback to foreign language");
        check(always.score("und", null, false, false) == 0, "unidentified full track");
        for (String group : new String[]{
                "en eng English", "es spa", "fr fra fre", "de deu ger", "it ita", "pt por pt_BR",
                "ru rus", "ja jpn", "ko kor", "zh zho chi zh-Hant", "hi hin", "ar ara", "nl nld dut",
                "da dan", "fi fin", "no nor nb nob nn nno", "sv swe", "hu hun", "pl pol", "cs ces cze",
                "el ell gre", "he heb iw", "id ind in", "ro ron rum", "th tha", "tr tur", "uk ukr", "vi vie"
        }) {
            String[] aliases = group.split(" ");
            SubtitleSelection match = new SubtitleSelection("forced", aliases[0]);
            for (String alias : aliases) {
                check(match.score(alias, "Forced", false, false) == marked, group + " alias " + alias);
            }
        }
        System.out.println("Subtitle selection checks passed for all modes and 28 languages.");
    }
}
