package io.github.nahida4479.ripplo.update;

import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Only permit version-specific Messenger files on the project's two download paths. */
public final class ReleaseSource {
    private static final String REPO = "lwxifer10000/Messenger-";
    private static final String RELEASE = "https://github.com/" + REPO + "/releases/download/";
    private static final String RAW = "https://raw.githubusercontent.com/" + REPO + "/downloads/";
    private static final String VERSION = "v[0-9]+[.][0-9]+[.][0-9]+";
    private static final Pattern FILE = Pattern.compile("/Messenger-(" + VERSION + "|dev-[0-9]+)(-arm64-v8a|-armeabi-v7a)?[.]apk\\z");

    private ReleaseSource() {}

    private static String raw(String tag, String suffix) {
        return RAW + tag.substring(1) + "/Messenger-" + tag + suffix + ".apk";
    }

    private static String asset(String tag) {
        return RELEASE + tag + "/Messenger-" + tag + ".apk";
    }

    public static String resolve(String tag, String candidate, String notes) {
        return resolve(tag, candidate, notes, "");
    }

    public static String resolve(String tag, String candidate, String notes, String suffix) {
        if (!tag.matches(VERSION + "|dev-[0-9]+")) return null;
        if (!suffix.isEmpty() && (candidate != null || !suffix.matches("-(arm64-v8a|armeabi-v7a)"))) return null;
        if (candidate != null) return candidate.equals(asset(tag)) ? candidate : null;
        if (!tag.startsWith("v")) return null;
        String link = raw(tag, suffix);
        return notes.contains("](" + link + ")") ? link : null;
    }

    public static void validate(String url) {
        if (url != null) {
            Matcher match = FILE.matcher(url);
            if (match.find()) {
                String tag = match.group(1);
                String suffix = match.group(2) == null ? "" : match.group(2);
                if (suffix.isEmpty() && url.equals(asset(tag))) return;
                if (tag.startsWith("v") && url.equals(raw(tag, suffix))) return;
            }
        }
        throw new IllegalArgumentException("invalid_update");
    }
}
