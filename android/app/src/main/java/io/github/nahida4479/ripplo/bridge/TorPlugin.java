package io.github.nahida4479.ripplo.bridge;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.SystemClock;
import java.io.IOException;
import java.nio.file.Files;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.torproject.jni.TorService;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodChannel;

/** Bound to the Flutter engine, including during activity recreation. */
public final class TorPlugin implements FlutterPlugin {
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private MethodChannel channel;
    private Context app;
    private Connection binding;
    private boolean preparing;
    private int generation;

    private final class Connection implements ServiceConnection {
        final long since = SystemClock.elapsedRealtime();
        TorService service;
        @Override public void onServiceConnected(ComponentName name, IBinder binder) {
            if (binding == this) service = ((TorService.LocalBinder) binder).getService();
        }
        @Override public void onServiceDisconnected(ComponentName name) {
            if (binding == this) release();
        }
        @Override public void onBindingDied(ComponentName name) { onServiceDisconnected(name); }
        @Override public void onNullBinding(ComponentName name) { onServiceDisconnected(name); }
    }

    private void release() {
        generation++;
        preparing = false;
        Connection old = binding;
        binding = null;
        if (old != null) app.unbindService(old);
    }

    private void poll(MethodChannel.Result result) {
        final int request = generation;
        Connection current = binding;
        if (current == null) {
            if (preparing) { result.success(null); return; }
            preparing = true;
            worker.execute(() -> {
                try {
                    // TorService reads this private torrc before starting libtor.
                    // Override both fixed-port defaults. Never expose a LAN listener.
                    Files.write(TorService.getTorrc(app).toPath(), (
                        "SocksPort auto IsolateSOCKSAuth\nHTTPTunnelPort 0\n" +
                        "SafeLogging 1\nClientOnly 1\n").getBytes(java.nio.charset.StandardCharsets.UTF_8));
                } catch (IOException | RuntimeException | LinkageError error) {
                    main.post(() -> {
                        if (request == generation) preparing = false;
                        result.error("tor_config", null, null);
                    });
                    return;
                }
                main.post(() -> {
                    if (request != generation) { result.success(null); return; }
                    preparing = false;
                    Connection next = new Connection();
                    try {
                        if (app.bindService(new Intent(app, TorService.class), next, Context.BIND_AUTO_CREATE)) {
                            binding = next;
                            result.success(null);
                            return;
                        }
                    } catch (SecurityException | IllegalStateException error) {
                        result.error("tor_denied", null, null);
                        return;
                    }
                    result.error("tor_bind", null, null);
                });
            });
            return;
        }
        TorService tor = current.service;
        if (tor == null || tor.getTorControlConnection() == null) {
            if (SystemClock.elapsedRealtime() - current.since > 45000) release();
            result.success(null);
            return;
        }
        worker.execute(() -> {
            try {
                int port = tor.getSocksPort();
                boolean ready = port > 0 && port <= 65535 &&
                    "1".equals(tor.getTorControlConnection().getInfo("status/circuit-established")) &&
                    ("\"127.0.0.1:" + port + "\"").equals(
                        tor.getTorControlConnection().getInfo("net/listeners/socks"));
                main.post(() -> result.success(request == generation && ready ? port : null));
            } catch (IOException | RuntimeException | LinkageError error) {
                main.post(() -> {
                    if (request == generation) release();
                    result.error("tor_control", null, null);
                });
            }
        });
    }

    @Override public void onAttachedToEngine(FlutterPluginBinding engine) {
        app = engine.getApplicationContext();
        channel = new MethodChannel(engine.getBinaryMessenger(), "messenger/tor");
        channel.setMethodCallHandler((call, result) -> {
            switch (call.method) {
                case "poll": poll(result); break;
                case "stop": release(); result.success(null); break;
                default: result.notImplemented();
            }
        });
    }
    @Override public void onDetachedFromEngine(FlutterPluginBinding engine) {
        channel.setMethodCallHandler(null);
        release();
        worker.shutdownNow();
    }
}
