package org.meshchat.calls;

import android.content.Context;

public final class PrivateRuntime {
    private static boolean initialized;
    private static native void setup(Context application);
    public static synchronized void initialize(Context application) {
        if (initialized) return;
        System.loadLibrary("messenger_veilid");
        setup(application.getApplicationContext());
        initialized = true;
    }
}
