package io.github.nahida4479.ripplo.calls

import android.content.pm.ApplicationInfo
import androidx.test.platform.app.InstrumentationRegistry
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import livekit.org.webrtc.*
import org.junit.Assert.*
import org.junit.Test

/** Exercise the real JNI_OnLoad, peer factory, SCTP channel and DTLS offer.
 * No contact, account, relay, network probe, microphone or camera is used. */
class RtcNativeDeviceTest {
    @Test fun webrtcNativeFactoryCreatesOffer() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        val args = InstrumentationRegistry.getArguments()
        if (args.getString("requireRelease") == "true") {
            assertEquals(0, context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE)
            assertEquals("org.meshchat.messenger.stable", context.packageName)
        }
        // Check the installed target, not a string or the test APK's classes.
        val loader = context.classLoader
        assertNotNull(Class.forName("livekit.org.jni_zero.JniZero", false, loader))
        assertNotNull(Class.forName("livekit.org.jni_zero.CommonApis", false, loader))
        val created = CountDownLatch(1)
        val offer = AtomicReference<String?>()
        val failure = AtomicReference<String?>()
        var factory: PeerConnectionFactory? = null
        var peer: PeerConnection? = null
        var channel: DataChannel? = null
        try {
            instrumentation.runOnMainSync {
                DirectIce.initialize(context)
                // A repeated init must be harmless in the same process.
                DirectIce.initialize(context)
                factory = PeerConnectionFactory.builder().createPeerConnectionFactory()
                val policy = IcePolicy(lan = false, direct = true, adaptive = true)
                val configuration = DirectIce.configuration(policy)
                check(configuration.iceServers.isEmpty())
                peer = requireNotNull(factory!!.createPeerConnection(configuration, object : PeerConnection.Observer {
                    override fun onSignalingChange(state: PeerConnection.SignalingState) {}
                    override fun onIceConnectionChange(state: PeerConnection.IceConnectionState) {}
                    override fun onIceConnectionReceivingChange(receiving: Boolean) {}
                    override fun onIceGatheringChange(state: PeerConnection.IceGatheringState) {}
                    override fun onIceCandidate(candidate: IceCandidate) {}
                    override fun onIceCandidatesRemoved(candidates: Array<out IceCandidate>) {}
                    override fun onAddStream(stream: MediaStream) {}
                    override fun onRemoveStream(stream: MediaStream) {}
                    override fun onDataChannel(channel: DataChannel) { channel.dispose() }
                    override fun onRenegotiationNeeded() {}
                    override fun onAddTrack(receiver: RtpReceiver, streams: Array<out MediaStream>) {}
                }))
                channel = requireNotNull(peer!!.createDataChannel("messenger", DataChannel.Init().apply {
                    negotiated = true
                    id = 0
                    ordered = false
                    maxRetransmits = 0
                }))
                peer!!.createOffer(object : SdpObserver {
                    override fun onCreateSuccess(description: SessionDescription) {
                        offer.set(description.description)
                        created.countDown()
                    }
                    override fun onCreateFailure(message: String) {
                        failure.set("native createOffer failed")
                        created.countDown()
                    }
                    override fun onSetSuccess() {}
                    override fun onSetFailure(message: String) {}
                }, MediaConstraints())
            }
            assertTrue("native offer callback timed out", created.await(30, TimeUnit.SECONDS))
            assertNull(failure.get())
            val sdp = requireNotNull(offer.get())
            assertTrue(sdp.contains("m=application"))
            assertTrue(sdp.contains("a=fingerprint:"))
            assertTrue(sdp.contains("SCTP", ignoreCase = true))
        } finally {
            instrumentation.runOnMainSync {
                channel?.dispose()
                peer?.dispose()
                factory?.dispose()
            }
        }
    }
}
