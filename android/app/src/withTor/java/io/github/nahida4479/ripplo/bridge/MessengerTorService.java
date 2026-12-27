package io.github.nahida4479.ripplo.bridge;

import android.content.Intent;
import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;
import java.io.IOException;
import org.torproject.jni.TorService;

/** Keep native Tor shutdown and worker threads outside the Flutter process. */
public final class MessengerTorService extends TorService {
    private volatile boolean closing;
    private final Binder endpoint = new Binder() {
        @Override protected boolean onTransact(int code, Parcel data, Parcel reply, int flags)
                throws RemoteException {
            if (code < TorRemote.POLL || code > TorRemote.PROGRESS || reply == null)
                return super.onTransact(code, data, reply, flags);
            if (Binder.getCallingUid() != android.os.Process.myUid())
                throw new SecurityException();
            data.enforceInterface(TorRemote.DESCRIPTOR);
            int port = data.readInt();
            String arg = data.readString();
            byte[] key = data.createByteArray();
            try {
                if (closing) throw new IOException();
                String value = TorRemote.handle(getTorControlConnection(), code, port, arg, key);
                if (closing) throw new IOException();
                reply.writeNoException();
                reply.writeString(value);
            } catch (IOException | RuntimeException e) {
                // Do not return control exceptions containing onion or bridge information.
                reply.writeException(new IllegalStateException("Tor control unavailable"));
            } finally {
                if (key != null) java.util.Arrays.fill(key, (byte) 0);
            }
            return true;
        }
    };

    @Override public IBinder onBind(Intent intent) { return endpoint; }

    @Override public void onDestroy() {
        closing = true;
        super.onDestroy();
    }
}
