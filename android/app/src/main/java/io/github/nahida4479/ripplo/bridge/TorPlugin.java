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
public final class TorPlugin implements FlutterPlugin, BrambleTor, BrambleBinding, BrambleSessionProvider {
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

    private Connection activeConnection() {
        Connection current = binding;
        if (current == null || current.service == null || current.verifiedSocks == 0)
            throw new IllegalStateException("Tor inactive");
        return current;
    }

    private int checkedBriarPort(Connection current) throws IOException {
        int port = current.service.poll(current.kind, current.listener);
        if (port <= 0 || binding != current || current.verifiedSocks != port)
            throw new IllegalStateException("Tor unavailable");
        return port;
    }

    @Override public int bindingId() { return activeConnection().id; }

    public NostrGateway nostrGateway() {
        Connection current = activeConnection();
        try { return new NostrGateway(checkedBriarPort(current), current.id); }
        catch (IOException e) { throw new IllegalStateException(e); }
    }

    @Override public int briarSocks() {
        try { return checkedBriarPort(activeConnection()); }
        catch (IOException e) { throw new IllegalStateException(e); }
    }

    // A resumed Briar contact republishes the same address. An old operation
    // must never remove that address from a replacement Tor service.
    @Override public BrambleSession sessionTor() {
        Connection owner = activeConnection();
        int socks = owner.verifiedSocks;
        return new BrambleSession() {
            @Override public boolean current() {
                return binding == owner && socks > 0 && owner.verifiedSocks == socks;
            }
            @Override public int briarSocks() {
                if (!current()) throw new IllegalStateException("Tor retired");
                try {
                    int port = checkedBriarPort(owner);
                    if (port != socks) throw new IllegalStateException("Tor changed");
                    return port;
                } catch (IOException e) { throw new IllegalStateException(e); }
            }
            @Override public String publishPending(int port, byte[] blob) {
                if (blob == null || blob.length != 64) throw new IllegalArgumentException();
                if (!current()) throw new IllegalStateException("Tor retired");
                return publishPeer(owner, port, blob);
            }
            @Override public String publishBriar(int port) {
                if (!current()) throw new IllegalStateException("Tor retired");
                return publishPeer(owner, port, null);
            }
            @Override public void removeBriar(String host) {
                if (binding != owner) return;
                try { owner.service.delOnion(host); }
                catch (IOException | IllegalStateException e) {
                    android.util.Log.w("Messenger", "Briar session cleanup unavailable");
                }
            }
        };
    }

    private String publishPeer(Connection current, int port, byte[] key) {
        try {
            String host = current.service.publish(port, checkedBriarPort(current), key);
            if (binding != current || host == null) throw new IllegalStateException("Tor stopped");
            return host;
        } catch (IOException e) { throw new IllegalStateException(e); }
    }

    @Override public String publishPending(int port, byte[] blob) {
        if (blob == null || blob.length != 64) throw new IllegalArgumentException();
        return publishPeer(activeConnection(), port, blob);
    }

    @Override public String publishBriar(int port) { return publishPeer(activeConnection(), port, null); }

    @Override public void removeBriar(String host) {
        try { activeConnection().service.delOnion(host); }
        catch (IOException | IllegalStateException e) {
            android.util.Log.w("Messenger", "Bramble onion control unavailable");
        }
    }

    private void publish(int port, MethodChannel.Result result) {
        final Connection current = binding;
        final TorRemote service = current == null ? null : current.service;
        if (port < 1 || port > 65535 || service == null) { result.success(null); return; }
        worker.execute(() -> {
            try {
                int socks = checkedBriarPort(current);
                if (onion != null && onionPort != port) {
                    service.delOnion(onion);
                    onion = null;
                }
                if (onion == null) {
                    onion = service.publish(port, socks, null);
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
        onion = null;
        try {
            stopAndDelete(bridges::stop, () -> TorService.getTorrc(app).toPath());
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
                    String config = bridges.prepare(app, kind, line);
                    listener = bridges.listener(kind);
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
                case "progress": progress(result); break;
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
        try {
            release();
        } finally {
            // shutdownNow would discard the queued bridge stop and torrc deletion.
            worker.shutdown();
        }
    }
}
