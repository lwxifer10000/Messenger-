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
public final class TorPlugin implements FlutterPlugin, BrambleTor {
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private MethodChannel channel;
    private Context app;
    private volatile Connection binding;
    private boolean preparing;
    private int generation;
    private final TorBridges bridges = new TorBridges();
    private String onion;
    private int onionPort;

    // Called only on the peer routes IO dispatcher. Never start a second Tor instance.
    private TorService activeBriarTor() {
        Connection current = binding;
        TorService service = current == null ? null : current.service;
        if (service == null || service.getTorControlConnection() == null)
            throw new IllegalStateException("Tor inactive");
        return service;
    }

    @Override public int briarSocks() {
        try {
            TorService service = activeBriarTor();
            var control = service.getTorControlConnection();
            int port = service.getSocksPort();
            if (!"1".equals(control.getInfo("status/circuit-established")) ||
                !("\"127.0.0.1:" + port + "\"").equals(control.getInfo("net/listeners/socks")))
                throw new IllegalStateException("Tor unavailable");
            return port;
        } catch (IOException e) { throw new IllegalStateException(e); }
    }

    @Override public String publishPending(int port, byte[] blob) {
        try {
            briarSocks();
            if (blob.length != 64) throw new IllegalArgumentException();
            var control = activeBriarTor().getTorControlConnection();
            control.setDebugging((java.io.PrintWriter) null);
            return control.addOnion("ED25519-V3:" + java.util.Base64.getEncoder().encodeToString(blob),
                java.util.Collections.singletonMap(80, "127.0.0.1:" + port), true, false).get("onionAddress");
        } catch (IOException e) { throw new IllegalStateException(e); }
    }

    @Override public String publishBriar(int port) {
        try {
            briarSocks();
            return activeBriarTor().getTorControlConnection().addOnion(
                java.util.Collections.singletonMap(443, "127.0.0.1:" + port), true, false).get("onionAddress");
        } catch (IOException e) { throw new IllegalStateException(e); }
    }

    @Override public void removeBriar(String host) {
        try { activeBriarTor().getTorControlConnection().delOnion(host); }
        catch (IOException | IllegalStateException e) {
            android.util.Log.w("Messenger", "Bramble onion control unavailable");
        }
    }

    private void publish(int port, MethodChannel.Result result) {
        final Connection current = binding;
        final TorService service = current == null ? null : current.service;
        if (port < 1 || port > 65535 || service == null) { result.success(null); return; }
        worker.execute(() -> {
            try {
                var control = service.getTorControlConnection();
                if (onion != null && onionPort != port) {
                    control.delOnion(onion);
                    onion = null;
                }
                if (onion == null) {
                    onion = control.addOnion(java.util.Collections.singletonMap(
                        443, "127.0.0.1:" + port), true, false).get("onionAddress");
                    onionPort = port;
                }
                String address = onion;
                main.post(() -> result.success(binding == current ? address : null));
            } catch (IOException | RuntimeException error) {
                main.post(() -> result.error("tor_onion", null, null));
            }
        });
    }

    private final class Connection implements ServiceConnection {
        final long since = SystemClock.elapsedRealtime();
        volatile TorService service;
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
        worker.execute(() -> {
            onion = null;
            bridges.stop();
            try {
                Files.deleteIfExists(TorService.getTorrc(app).toPath());
            } catch (IOException | RuntimeException | LinkageError error) {
                android.util.Log.w("Messenger", "Tor configuration cleanup failed");
            }
        });
    }

    private void poll(MethodChannel.Result result, String kind, String line) {
        final int request = generation;
        Connection current = binding;
        if (current == null) {
            if (preparing) { result.success(null); return; }
            preparing = true;
            worker.execute(() -> {
                try {
                    // TorService reads this private torrc before starting libtor.
                    // Override both fixed-port defaults. Never expose a LAN listener.
                    String config = bridges.prepare(app, kind, line);
                    Files.write(TorService.getTorrc(app).toPath(), (
                        config + "SocksPort auto IsolateSOCKSAuth\nHTTPTunnelPort 0\n" +
                        "SafeLogging 1\nClientOnly 1\n").getBytes(java.nio.charset.StandardCharsets.UTF_8));
                } catch (Exception | LinkageError error) {
                    bridges.stop();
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
                        release();
                        result.error("tor_denied", null, null);
                        return;
                    }
                    release();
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
                boolean ready = bridges.matches(kind, tor.getTorControlConnection()) &&
                    port > 0 && port <= 65535 &&
                    "1".equals(tor.getTorControlConnection().getInfo("status/circuit-established")) &&
                    ("\"127.0.0.1:" + port + "\"").equals(
                        tor.getTorControlConnection().getInfo("net/listeners/socks"));
                // After bootstrap the running client has read torrc. Minimize
                // the time a user-provided WebTunnel URL remains on disk.
                if (ready && "webtunnel".equals(kind))
                    Files.deleteIfExists(TorService.getTorrc(app).toPath());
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
                case "poll": poll(result, "", ""); break;
                case "bridge": poll(result, call.argument("kind"), call.argument("line")); break;
                case "onion": publish((int) call.arguments, result); break;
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
