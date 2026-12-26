package io.github.nahida4479.ripplo.bridge;

import org.junit.Test;
import java.util.List;
import net.freehaven.tor.control.ConfigEntry;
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

    @Test public void bridgeReadbackMustMatchCurrentListener() {
        var enabled = new ConfigEntry("UseBridges", "1");
        for (String kind : List.of("obfs4", "snowflake", "webtunnel")) {
            var plugin = new ConfigEntry("ClientTransportPlugin", kind + " socks5 127.0.0.1:31000");
            assertTrue(TorBridges.verifiedTransport(kind, 31000, List.of(plugin, enabled)));
            assertFalse(TorBridges.verifiedTransport(kind, 31001, List.of(enabled, plugin)));
            assertFalse(TorBridges.verifiedTransport(kind, 31000, List.of(plugin)));
            assertFalse(TorBridges.verifiedTransport(kind, 31000, List.of(enabled, plugin, plugin)));
            assertFalse(TorBridges.verifiedTransport(kind, 31000,
                List.of(new ConfigEntry("UseBridges", "0"), plugin)));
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
