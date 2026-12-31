# Remove unused dependency code while retaining the names used in persistence,
# plugin registration, diagnostic logs and JNI callbacks.
-dontobfuscate
-keep class io.github.nahida4479.ripplo.** { *; }
-keep class livekit.org.webrtc.** { *; }
# WebRTC 150 resolves this shaded Chromium helper by name from JNI_OnLoad.
# The prefixed AAR does not ship consumer keep rules for the JNI support jar.
-keep class livekit.org.jni_zero.** { *; }
-keep class org.signal.libsignal.** { *; }
-keep class io.flutter.plugins.GeneratedPluginRegistrant { *; }
-keep class org.torproject.jni.** { *; }
-keep class net.freehaven.tor.control.** { *; }
