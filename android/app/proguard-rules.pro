# Remove unused dependency code while retaining the names used in persistence,
# plugin registration, diagnostic logs and JNI callbacks.
-dontobfuscate
-keep class io.github.nahida4479.ripplo.** { *; }
-keep class livekit.org.webrtc.** { *; }
-keep class org.signal.libsignal.** { *; }
-keep class io.flutter.plugins.GeneratedPluginRegistrant { *; }
-keep class org.torproject.jni.** { *; }
-keep class net.freehaven.tor.control.** { *; }
