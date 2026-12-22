package io.github.nahida4479.ripplo.mesh

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Credential-encrypted preferences are available only after first unlock. */
class InboxBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        val prefs = context.getSharedPreferences("ripplo_mesh", Context.MODE_PRIVATE)
        if (PersistentInboxPolicy.resume(
                prefs.getBoolean("background", false),
                prefs.getBoolean("nearbyOff", false),
                prefs.getString("sealedTag", null)
            )) MeshService.launch(context.applicationContext)
    }
}
