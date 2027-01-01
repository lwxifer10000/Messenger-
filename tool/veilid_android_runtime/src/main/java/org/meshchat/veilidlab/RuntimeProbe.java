package org.meshchat.veilidlab;
import android.app.Instrumentation;
import android.app.Activity;
import android.content.Context;
import android.os.Bundle;
import java.io.File;
public final class RuntimeProbe extends Instrumentation {
    static { System.loadLibrary("messenger_veilid_android_runtime_lab"); }
    private static native void setup(Context application);
    private static native String check(String path, int phase);
    private int phase;
    @Override public void onCreate(Bundle args) {
        super.onCreate(args);
        phase = Integer.parseInt(args.getString("phase", "0"));
        start();
    }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            Context c = getTargetContext().getApplicationContext();
            if (c == null) throw new IllegalStateException("application context unavailable");
            File dir = new File(c.getFilesDir(), "veilid-runtime");
            if (!dir.isDirectory() && !dir.mkdirs()) throw new IllegalStateException("private dir unavailable");
            setup(c);
            String status = check(dir.getAbsolutePath(), phase);
            if (phase == 4) {
                if (!status.startsWith("ok media ")) throw new IllegalStateException(status);
                result.putString("stream", "PASS_VEILID_PRIVATE_MEDIA " + status.substring(3) + "\n");
            } else {
                if (!"ok".equals(status)) throw new IllegalStateException(status);
                result.putString("stream", "PASS_VEILID_SECURE_PHASE=" + phase + "\n");
            }
            finish(Activity.RESULT_OK, result);
        } catch (Throwable t) {
            result.putString("stream", (phase == 4 ? "FAIL_VEILID_PRIVATE_MEDIA=" : "FAIL_VEILID_SECURE_PHASE=") + phase + ": " + t.getClass().getName() + ": " + t.getMessage() + "\n");
            finish(Activity.RESULT_CANCELED, result);
        }
    }
}
