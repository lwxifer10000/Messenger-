package io.github.nahida4479.ripplo.calls

import android.content.BroadcastReceiver
import io.github.nahida4479.ripplo.MainActivity
import android.content.Context
import android.content.Intent
import io.github.nahida4479.ripplo.mesh.MeshEngine
import io.github.nahida4479.ripplo.bridge.RipploMeshPlugin
import io.github.nahida4479.ripplo.platform.Opener

class CallActionReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context?, intent: Intent?) {
        if (ctx == null || intent == null) return
        if (intent.action == MainActivity.PIP_ACTION) {
            MainActivity.pipAction(intent.data)
            return
        }
        if (intent.action == VoiceService.END) {
            VoiceService.hangUp(ctx, intent.getStringExtra(VoiceService.TOKEN))
            return
        }
        if (intent.action != DECLINE) return
        decline(ctx, intent.getStringExtra(CallActivity.EXTRA_TOKEN),
            intent.getStringExtra(CallActivity.EXTRA_PEER) ?: return,
            intent.getStringExtra(CallActivity.EXTRA_CALL) ?: return)
    }

    companion object {
        const val DECLINE = "io.github.nahida4479.ripplo.CALL_DECLINE"

        internal fun decline(ctx: Context, token: String?, peer: String, id: String) {
            val offer = Opener.decline(ctx, token, peer, id) ?: return
            if (offer.relay) RipploMeshPlugin.declineRelay(peer, id)
            else MeshEngine.get(ctx).dropCall(id)
        }
    }
}
