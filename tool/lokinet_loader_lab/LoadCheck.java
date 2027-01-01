package org.meshchat.lokinetprobe;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Bundle;

/** Disposable native-loader check. Never start the Lokinet context. */
public final class LoadCheck extends Instrumentation {
    private static native int nativeMarker();

    @Override public void onCreate(Bundle args) {
        super.onCreate(args);
        start();
    }

    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            Context context = getTargetContext();
            if (context.getPackageManager().checkPermission(
                    android.Manifest.permission.INTERNET,
                    context.getPackageName()) != PackageManager.PERMISSION_DENIED) {
                throw new IllegalStateException("Lab package must not have INTERNET");
            }
            System.loadLibrary("messenger_lokinet_probe");
            if (nativeMarker() != 241) {
                throw new IllegalStateException("Unexpected JNI marker");
            }
            result.putString("load_verified", "yes");
            result.putString("internet_permission", "denied");
            result.putString("network_context_started", "no");
            finish(Activity.RESULT_OK, result);
        } catch (Throwable failure) {
            result.putString("load_error", failure.toString());
            finish(Activity.RESULT_CANCELED, result);
        }
    }
}
