import io.github.nahida4479.ripplo.update.ReleaseSource;

/** Standalone JVM checks for the same URL policy used by Android. */
public final class CheckReleaseSource {
    private static void reject(String url) {
        try {
            ReleaseSource.validate(url);
            throw new AssertionError("Unexpected update source " + url);
        } catch (IllegalArgumentException expected) {
            // Expected for a non-canonical or incomplete URL.
        }
    }

    public static void main(String[] args) {
        String tag = "v0.64.4";
        String raw = "https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.64.4/Messenger-v0.64.4.apk";
        String asset = "https://github.com/lwxifer10000/Messenger-/releases/download/v0.64.4/Messenger-v0.64.4.apk";
        String body = "[APK](" + raw + ")";
        ReleaseSource.validate(raw);
        ReleaseSource.validate(asset);
        if (!raw.equals(ReleaseSource.resolve(tag, null, body))
                || !asset.equals(ReleaseSource.resolve(tag, asset, body))
                || ReleaseSource.resolve("v0.64.5", asset, body) != null
                || ReleaseSource.resolve(tag, null, "[part](" + raw + ".001)") != null
                || ReleaseSource.resolve(tag, asset.replace("lwxifer10000", "someone"), body) != null
                || ReleaseSource.resolve("v0.64.4-beta", null, body) != null) {
            throw new AssertionError("Invalid metadata resolution");
        }
        reject(null);
        reject(raw + ".001");
        reject(raw + "?redirect=yes");
        reject(raw.replace("https:", "http:"));
        reject(asset.replace("github.com", "github.com.example.com"));
        reject(asset.replace("download/v0.64.4", "download/v0.64.5"));
        reject(raw.replace("lwxifer10000", "other"));
        System.out.println("Android release source checks passed");
    }
}
