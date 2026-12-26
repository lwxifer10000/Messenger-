package io.github.nahida4479.ripplo.bridge;

import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;
import java.io.IOException;
import java.util.Arrays;
import java.util.Collections;
import net.freehaven.tor.control.TorControlConnection;

/** Narrow, same-UID control interface. No arbitrary commands or raw status logs. */
final class TorRemote {
    static final String DESCRIPTOR = "org.meshchat.messenger.TorControl";
    static final int POLL = IBinder.FIRST_CALL_TRANSACTION, PROGRESS = POLL + 1,
        ADD = POLL + 2, DELETE = POLL + 3;
    static final int STARTING = -1, MISMATCH = -2;
    private final IBinder binder;
    TorRemote(IBinder binder) { this.binder = binder; }

    private String call(int op, int port, String arg, byte[] key) throws IOException {
        Parcel data = Parcel.obtain(), reply = Parcel.obtain();
        try {
            data.writeInterfaceToken(DESCRIPTOR);
            data.writeInt(port);
            data.writeString(arg);
            data.writeByteArray(key);
            if (!binder.transact(op, data, reply, 0)) throw new IOException();
            reply.readException();
            return reply.readString();
        } catch (RemoteException | RuntimeException e) {
            throw new IOException("Tor service unavailable", e);
        } finally {
            reply.recycle();
            data.recycle();
        }
    }

    int poll(String kind, int listener) throws IOException {
        return Integer.parseInt(call(POLL, listener, kind, null));
    }
    Integer progress() throws IOException {
        String value = call(PROGRESS, 0, null, null);
        return value == null ? null : Integer.valueOf(value);
    }
    String publish(int port, int socks, byte[] key) throws IOException {
        return call(ADD, port, Integer.toString(socks), key);
    }
    void delOnion(String host) throws IOException { call(DELETE, 0, host, null); }

    static String handle(TorControlConnection c, int op, int port, String arg, byte[] key)
            throws IOException {
        if (op == POLL) {
            if (c == null) return Integer.toString(STARTING);
            if (arg.isEmpty()) {
                if (port != 0 || !"0".equals(c.getConf("UseBridges").get(0).value()))
                    return Integer.toString(MISMATCH);
            } else if (!TorBridges.verifiedTransport(arg, port,
                    c.getConf(Arrays.asList("UseBridges", "ClientTransportPlugin")))) {
                return Integer.toString(MISMATCH);
            }
            return Integer.toString(TorPlugin.activePort(c));
        }
        if (c == null) throw new IOException();
        if (op == PROGRESS) {
            Integer percent = TorPlugin.progressPercent(c.getInfo("status/bootstrap-phase"));
            return percent == null ? null : percent.toString();
        }
        if (op == DELETE && arg != null && arg.matches("[a-z2-7]{56}")) {
            c.delOnion(arg);
            return null;
        }
        if (op != ADD || port < 1 || port > 65535 || (key != null && key.length != 64))
            throw new IOException();
        int socks = TorPlugin.activePort(c);
        if (socks == 0 || !Integer.toString(socks).equals(arg)) throw new IOException();
        String dest = "127.0.0.1:" + port;
        c.setDebugging((java.io.PrintWriter) null);
        return (key == null ? c.addOnion(Collections.singletonMap(443, dest), true, false)
            : c.addOnion("ED25519-V3:" + java.util.Base64.getEncoder().encodeToString(key),
                Collections.singletonMap(80, dest), true, false)).get("onionAddress");
    }
}
