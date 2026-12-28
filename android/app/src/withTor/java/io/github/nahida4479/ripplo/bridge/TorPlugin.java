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
    private volatile Connection binding;
    private boolean preparing;
    private int generation;

    // Read the current control connection, never TorService's static port
    // cache, which can still refer to the previous bridge after a rebind.
    static int verifiedPort(String established, String listeners) {
        if (!"1".equals(established) || listeners == null) return 0;
        var match = java.util.regex.Pattern.compile(
            "\"127[.]0[.]0[.]1:([1-9][0-9]{0,4})\"").matcher(listeners);
        if (!match.matches()) return 0;
        int port = Integer.parseInt(match.group(1));
        return port <= 65535 ? port : 0;
    }

    static int activePort(net.freehaven.tor.control.TorControlConnection control)
            throws IOException {
        var info = control.getInfo(java.util.Arrays.asList(
            "status/circuit-established", "net/listeners/socks"));
        return verifiedPort(info.get("status/circuit-established"), info.get("net/listeners/socks"));
    }

    private final class Connection implements ServiceConnection {
        final int id = generation;
        final long since = SystemClock.elapsedRealtime();
        final String kind;
        final int listener;
        Connection(String kind, int listener) {
            this.kind = kind;
            this.listener = listener;
        }
        volatile TorRemote service;
        volatile int verifiedSocks;
        @Override public void onServiceConnected(ComponentName name, IBinder binder) {
            if (binding == this) service = new TorRemote(binder);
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
        try {
            if (old != null) app.unbindService(old);
        } finally {
            worker.execute(this::cleanup);
        }
    }

    // Run after any in-flight prepare on the same serial worker. A partial
    // torrc may contain a private WebTunnel URL even if startup failed.
    private void cleanup() {
        try {
            stopAndDelete(() -> {}, () -> TorService.getTorrc(app).toPath());
        } catch (IOException | RuntimeException | LinkageError error) {
            android.util.Log.w("Messenger", "Tor configuration cleanup failed");
        }
    }

    static void stopAndDelete(Runnable stop, java.util.function.Supplier<java.nio.file.Path> config)
            throws IOException {
        try {
            stop.run();
        } finally {
            Files.deleteIfExists(config.get());
        }
    }

    // Never pass the full Tor status (which may contain bridge details) to Flutter.
    static Integer progressPercent(String status) {
        if (status == null) return null;
        var match = java.util.regex.Pattern.compile(
            "^(?:NOTICE|WARN|ERR) BOOTSTRAP PROGRESS=([0-9]{1,3})(?: |$)").matcher(status);
        if (!match.find()) return null;
        int n = Integer.parseInt(match.group(1));
        return n <= 100 ? n : null;
    }

    private void progress(MethodChannel.Result result) {
        final Connection current = binding;
        final TorRemote service = current == null ? null : current.service;
        if (service == null) { result.success(null); return; }
        worker.execute(() -> {
            try {
                Integer value = service.progress();
                main.post(() -> result.success(binding == current ? value : null));
            } catch (IOException | RuntimeException error) {
                main.post(() -> result.success(null));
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
                final int listener;
                try {
                    // TorService reads this private torrc before starting libtor.
                    // Override both fixed-port defaults. Never expose a LAN listener.
                    String config = "UseBridges 0\n";
                    listener = 0;
                    Files.write(TorService.getTorrc(app).toPath(), (
                        config + "SocksPort auto IsolateSOCKSAuth IsolateDestAddr IsolateDestPort\nHTTPTunnelPort 0\n" +
                        "SafeLogging 1\nClientOnly 1\n").getBytes(java.nio.charset.StandardCharsets.UTF_8));
                } catch (Exception | LinkageError error) {
                    cleanup();
                    main.post(() -> {
                        if (request == generation) preparing = false;
                        result.error("tor_config", null, null);
                    });
                    return;
                }
                main.post(() -> {
                    if (request != generation) { result.success(null); return; }
                    preparing = false;
                    Connection next = new Connection(kind, listener);
                    try {
                        if (app.bindService(new Intent(app, MessengerTorService.class), next, Context.BIND_AUTO_CREATE)) {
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
        TorRemote tor = current.service;
        if (tor == null) {
            current.verifiedSocks = 0;
            if (SystemClock.elapsedRealtime() - current.since > 45000) release();
            result.success(null);
            return;
        }
        worker.execute(() -> {
            try {
                int port = kind.equals(current.kind)
                    ? tor.poll(kind, current.listener) : TorRemote.MISMATCH;
                if (port == TorRemote.STARTING) {
                    current.verifiedSocks = 0;
                    main.post(() -> {
                        if (request == generation && SystemClock.elapsedRealtime() - current.since > 45000)
                            release();
                        result.success(null);
                    });
                    return;
                }
                // Waiting for bootstrap cannot repair a stale plugin port.
                if (port == TorRemote.MISMATCH) {
                    current.verifiedSocks = 0;
                    main.post(() -> {
                        if (request != generation) { result.success(null); return; }
                        release();
                        result.error("tor_config", null, null);
                    });
                    return;
                }
                current.verifiedSocks = port;
                boolean ready = port != 0;
                // After bootstrap the running client has read torrc. Minimize
                // the time a user-provided WebTunnel URL remains on disk.
                if (ready && "webtunnel".equals(kind))
                    Files.deleteIfExists(TorService.getTorrc(app).toPath());
                main.post(() -> result.success(request == generation && ready ? port : null));
            } catch (IOException | RuntimeException | LinkageError error) {
                current.verifiedSocks = 0;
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
                case "binding": {
                    Connection current = binding;
                    result.success(current != null && current.verifiedSocks > 0 &&
                        Integer.valueOf(current.verifiedSocks).equals(call.arguments) ? current.id : null);
                    break;
                }
                case "audioPublish":
                case "audioRemove": {
                    Connection current = binding;
                    TorRemote service = current == null ? null : current.service;
                    boolean create = call.method.equals("audioPublish");
                    if (service == null || (create && current.verifiedSocks <= 0)) {
                        result.success(null);
                        break;
                    }
                    worker.execute(() -> {
                        try {
                            if (create) {
                                String id = service.audio((Integer)call.arguments);
                                main.post(() -> {
                                    if (binding == current) result.success(id);
                                    else {
                                        worker.execute(() -> {
                                            try { service.remove(id); } catch (IOException ignored) {}
                                        });
                                        result.success(null);
                                    }
                                });
                            } else {
                                service.remove((String)call.arguments);
                                main.post(() -> result.success(null));
                            }
                        } catch (IOException | RuntimeException error) {
                            main.post(() -> result.success(null));
                        }
                    });
                    break;
                }
                case "progress": progress(result); break;
                case "poll": poll(result, "", ""); break;
                case "stop": release(); result.success(null); break;
                default: result.notImplemented();
            }
        });
    }
    @Override public void onDetachedFromEngine(FlutterPluginBinding engine) {
        channel.setMethodCallHandler(null);
        try {
            release();
        } finally {
            // shutdownNow would discard the queued bridge stop and torrc deletion.
            worker.shutdown();
        }
    }
}
