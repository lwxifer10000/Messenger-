# Remove unused dependency code while retaining the names used in persistence,
# plugin registration, diagnostic logs and JNI callbacks.
-dontobfuscate
-keep class io.github.nahida4479.ripplo.** { *; }
-keep class livekit.org.webrtc.** { *; }
# WebRTC 150 resolves this shaded Chromium helper by name from JNI_OnLoad.
# The prefixed AAR does not ship consumer keep rules for the JNI support jar.
# JniZero's public setJniClassLoader method refers to JniZeroJni, a generated
# Chromium binding absent from this standalone AAR. Nothing in the AAR or
# Messenger calls that unused setter; do not make it live with a blanket keep.
# Keep the fields and both private JNI entry points, not the unused setter.
-keep class !livekit.org.jni_zero.JniZero,livekit.org.jni_zero.** { *; }
-keep class livekit.org.jni_zero.JniZero {
    <fields>;
    <init>(...);
    private static java.lang.Object[] init();
    private static void crashIfMultiplexingMisaligned(long,long);
}
-keep class org.signal.libsignal.** { *; }
-keep class io.flutter.plugins.GeneratedPluginRegistrant { *; }
-keep class org.torproject.jni.** { *; }
-keep class net.freehaven.tor.control.** { *; }
