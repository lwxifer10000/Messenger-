package io.github.nahida4479.ripplo.calls;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.os.Bundle;
import android.util.Log;
import java.util.Locale;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import livekit.org.webrtc.DataChannel;
import livekit.org.webrtc.IceCandidate;
import livekit.org.webrtc.MediaConstraints;
import livekit.org.webrtc.MediaStream;
import livekit.org.webrtc.PeerConnection;
import livekit.org.webrtc.PeerConnectionFactory;
import livekit.org.webrtc.SdpObserver;
import livekit.org.webrtc.SessionDescription;

/**
 * Framework-only test runner for the EXACT shrunk Release APK. AndroidX's
 * runner uses Kotlin runtime methods that R8 validly removes from Release.
 * This Java runner needs neither AndroidX/JUnit nor unshrunk Kotlin runtime,
 * and does not add keep rules or test code to the production APK.
 */
public final class RtcReleaseInstrumentation extends Instrumentation {
    private static final String TEST = "webrtcNativeFactoryCreatesOffer";
    private PeerConnectionFactory factory;
    private PeerConnection peer;
    private DataChannel channel;

    @Override public void onCreate(Bundle arguments) {
        super.onCreate(arguments);
        start();
    }

    private static void require(boolean value, String message) {
        if (!value) throw new AssertionError(message);
    }

    private Bundle status() {
        Bundle result = new Bundle();
        result.putString("class", RtcReleaseInstrumentation.class.getName());
        result.putString("test", TEST);
        result.putInt("numtests", 1);
        result.putInt("current", 1);
        return result;
    }

    @Override public void onStart() {
        sendStatus(1, status());
        Bundle result = new Bundle();
        try {
            webrtcNativeFactoryCreatesOffer();
            sendStatus(0, status());
            result.putString("stream", "\nOK (1 test)\n");
            finish(Activity.RESULT_OK, result);
        } catch (Throwable failure) {
            Bundle failed = status();
            failed.putString("stack", Log.getStackTraceString(failure));
            sendStatus(-2, failed);
            result.putString("stream", "\nFAILURES!!!\n");
            finish(Activity.RESULT_CANCELED, result);
        }
    }

    private void webrtcNativeFactoryCreatesOffer() throws Exception {
        Context context = getTargetContext();
        require("org.meshchat.messenger.stable".equals(context.getPackageName()), "wrong APK");
        require((context.getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) == 0,
                "target is debuggable, not Release");
        Class.forName("livekit.org.jni_zero.JniZero", false, context.getClassLoader());
        Class.forName("livekit.org.jni_zero.CommonApis", false, context.getClassLoader());
        CountDownLatch created = new CountDownLatch(1);
        AtomicReference<String> offer = new AtomicReference<>();
        AtomicReference<Throwable> error = new AtomicReference<>();
        try {
            runOnMainSync(() -> {
                try {
                    DirectIce.INSTANCE.initialize(context);
                    DirectIce.INSTANCE.initialize(context);
                    factory = PeerConnectionFactory.builder().createPeerConnectionFactory();
                    require(factory != null, "native factory missing");
                    IcePolicy policy = new IcePolicy(false, null, null, null, false, true, true);
                    PeerConnection.RTCConfiguration config = DirectIce.INSTANCE.configuration(policy);
                    require(config.iceServers.isEmpty(), "unexpected relay");
                    peer = factory.createPeerConnection(config, new PeerConnection.Observer() {
                        @Override public void onSignalingChange(PeerConnection.SignalingState state) {}
                        @Override public void onIceConnectionChange(PeerConnection.IceConnectionState state) {}
                        @Override public void onIceConnectionReceivingChange(boolean receiving) {}
                        @Override public void onIceGatheringChange(PeerConnection.IceGatheringState state) {}
                        @Override public void onIceCandidate(IceCandidate candidate) {}
                        @Override public void onIceCandidatesRemoved(IceCandidate[] candidates) {}
                        @Override public void onAddStream(MediaStream stream) {}
                        @Override public void onRemoveStream(MediaStream stream) {}
                        @Override public void onDataChannel(DataChannel remote) { remote.dispose(); }
                        @Override public void onRenegotiationNeeded() {}
                    });
                    require(peer != null, "native peer missing");
                    DataChannel.Init init = new DataChannel.Init();
                    init.negotiated = true;
                    init.id = 0;
                    init.ordered = false;
                    init.maxRetransmits = 0;
                    channel = peer.createDataChannel("messenger", init);
                    require(channel != null, "native SCTP channel missing");
                    peer.createOffer(new SdpObserver() {
                        @Override public void onCreateSuccess(SessionDescription description) {
                            offer.set(description.description);
                            created.countDown();
                        }
                        @Override public void onCreateFailure(String message) {
                            error.set(new AssertionError("native createOffer failed"));
                            created.countDown();
                        }
                        @Override public void onSetSuccess() {}
                        @Override public void onSetFailure(String message) {}
                    }, new MediaConstraints());
                } catch (Throwable failure) {
                    error.set(failure);
                    created.countDown();
                }
            });
            require(created.await(30, TimeUnit.SECONDS), "native offer callback timed out");
            if (error.get() != null) throw new AssertionError("native RTC failed", error.get());
            String sdp = offer.get();
            require(sdp != null && sdp.contains("m=application")
                    && sdp.contains("a=fingerprint:")
                    && sdp.toUpperCase(Locale.ROOT).contains("SCTP"), "invalid native DTLS/SCTP offer");
        } finally {
            runOnMainSync(() -> {
                if (channel != null) channel.dispose();
                if (peer != null) peer.dispose();
                if (factory != null) factory.dispose();
            });
        }
    }
}
