package io.github.nahida4479.ripplo.bridge;
import io.flutter.embedding.engine.FlutterEngine;
public final class TorInstaller {
    public static void register(FlutterEngine engine) { engine.getPlugins().add(new TorPlugin()); }
}
