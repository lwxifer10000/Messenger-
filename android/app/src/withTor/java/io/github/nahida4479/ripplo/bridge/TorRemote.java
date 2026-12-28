package io.github.nahida4479.ripplo.bridge;

import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;
import java.io.IOException;
import java.util.Map;
import java.util.Collections;
import net.freehaven.tor.control.TorControlConnection;

/** Narrow, same-UID control interface. No arbitrary commands or raw status logs. */
final class TorRemote {
    static final String DESCRIPTOR = "org.meshchat.messenger.TorControl";
    static final int POLL = IBinder.FIRST_CALL_TRANSACTION, PROGRESS = POLL + 1, AUDIO = POLL + 2, REMOVE = POLL + 3;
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
    String audio(int port) throws IOException {
        return call(AUDIO, port, "", null);
    }
    void remove(String service) throws IOException {
        call(REMOVE, 0, service, null);
    }

    static String handle(TorControlConnection c, int op, int port, String arg, byte[] key)
            throws IOException {
        if (op == POLL) {
            if (c == null) return Integer.toString(STARTING);
            if (arg.isEmpty()) {
                if (port != 0 || !"0".equals(c.getConf("UseBridges").get(0).value()))
                    return Integer.toString(MISMATCH);
            } else {
                return Integer.toString(MISMATCH);
            }
            return Integer.toString(TorPlugin.activePort(c));
        }
        if (c == null) throw new IOException();
        if (op == AUDIO && port >= 1024 && port <= 65535 && TorPlugin.activePort(c) > 0) {
            // Discard the private key. The service dies with this control connection.
            Map<String,String> values = c.addOnion("NEW:ED25519-V3",
                Collections.singletonMap(443, "127.0.0.1:" + port), true, false);
            for (String id : values.values()) if (id.matches("[a-z2-7]{56}")) return id;
            throw new IOException();
        }
        if (op == REMOVE && arg != null && arg.matches("[a-z2-7]{56}")) {
            c.delOnion(arg);
            return null;
        }
        if (op == PROGRESS) {
            Integer percent = TorPlugin.progressPercent(c.getInfo("status/bootstrap-phase"));
            return percent == null ? null : percent.toString();
        }
        throw new IOException();
    }
}
