package io.github.nahida4479.ripplo.bridge;

import org.junit.Test;
import static org.junit.Assert.*;

public class TorProgressTest {
    @Test public void removePartialConfigurationEvenIfBridgeStopFails() throws Exception {
        var config = java.nio.file.Files.createTempFile("torrc", ".test");
        try {
            java.nio.file.Files.write(config, "Bridge webtunnel".getBytes(java.nio.charset.StandardCharsets.UTF_8));
            assertThrows(IllegalStateException.class, () -> TorPlugin.stopAndDelete(
                () -> { throw new IllegalStateException(); }, () -> config));
            assertFalse(java.nio.file.Files.exists(config));
            TorPlugin.stopAndDelete(() -> {}, () -> config);
        } finally {
            java.nio.file.Files.deleteIfExists(config);
        }
    }

    @Test public void requireOneCurrentLoopbackListener() {
        assertEquals(31700, TorPlugin.verifiedPort("1", "\"127.0.0.1:31700\""));
        assertEquals(0, TorPlugin.verifiedPort("0", "\"127.0.0.1:31700\""));
        for (String line : new String[]{null, "", "\"127.0.0.1:0\"", "\"127.0.0.1:65536\"",
                "\"0.0.0.0:9050\"", "\"127.0.0.1:9050\" \"127.0.0.1:9051\""}) {
            assertEquals(0, TorPlugin.verifiedPort("1", line));
        }
    }

    @Test public void onlyReadBootstrapPercentage() {
        assertEquals(Integer.valueOf(45), TorPlugin.progressPercent(
            "NOTICE BOOTSTRAP PROGRESS=45 TAG=requesting_descriptors SUMMARY=\"test\""));
        assertEquals(Integer.valueOf(10), TorPlugin.progressPercent(
            "WARN BOOTSTRAP PROGRESS=10 TAG=conn_done WARNING=\"PROGRESS=99\""));
        assertNull(TorPlugin.progressPercent("NOTICE BOOTSTRAP PROGRESS=101"));
        assertNull(TorPlugin.progressPercent("NOTICE BOOTSTRAP PROGRESS=5a"));
        assertNull(TorPlugin.progressPercent("WARN OTHER PROGRESS=95"));
        assertNull(TorPlugin.progressPercent(null));
    }

}
