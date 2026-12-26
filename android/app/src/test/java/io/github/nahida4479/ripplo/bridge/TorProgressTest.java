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
        for (String kind : List.of("obfs4", "snowflake", "webtunnel", "meek_lite")) {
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

    private static final class Control extends net.freehaven.tor.control.TorControlConnection {
        int socks = 9150;
        int publications;
        int removals;
        Control() { super(new java.io.StringReader(""), new java.io.StringWriter()); }
        @Override public List<ConfigEntry> getConf(java.util.Collection<String> keys) {
            return List.of(new ConfigEntry("UseBridges", "1"),
                new ConfigEntry("ClientTransportPlugin", "obfs4 socks5 127.0.0.1:31000"));
        }
        @Override public java.util.Map<String, String> getInfo(java.util.Collection<String> keys) {
            return java.util.Map.of("status/circuit-established", "1", "net/listeners/socks",
                "\"127.0.0.1:" + socks + "\"");
        }
        @Override public java.util.Map<String, String> addOnion(java.util.Map<Integer,String> ports,
                boolean discard, boolean detach) {
            assertEquals(java.util.Map.of(443, "127.0.0.1:8123"), ports);
            assertTrue(discard);
            assertFalse(detach);
            publications++;
            return java.util.Map.of("onionAddress", HOST);
        }
        @Override public void delOnion(String host) { removals++; }
    }
    private static final String HOST = "abcdefghijklmnopqrstuvwxyz234567abcdefghijklmnopqrstuvwx";

    @Test public void remoteControlRefusesStalePortsAndMalformedOnions() throws Exception {
        Control c = new Control();
        assertEquals("-1", TorRemote.handle(null, TorRemote.POLL, 31000, "obfs4", null));
        assertEquals("-2", TorRemote.handle(c, TorRemote.POLL, 31001, "obfs4", null));
        assertEquals("9150", TorRemote.handle(c, TorRemote.POLL, 31000, "obfs4", null));
        assertEquals(HOST, TorRemote.handle(c, TorRemote.ADD, 8123, "9150", null));
        assertThrows(java.io.IOException.class,
            () -> TorRemote.handle(c, TorRemote.ADD, 8123, "9150", new byte[63]));
        c.socks++;
        assertThrows(java.io.IOException.class,
            () -> TorRemote.handle(c, TorRemote.ADD, 8123, "9150", null));
        assertThrows(java.io.IOException.class,
            () -> TorRemote.handle(null, TorRemote.ADD, 8123, "9150", null));
        assertEquals(1, c.publications);
        assertThrows(java.io.IOException.class,
            () -> TorRemote.handle(c, TorRemote.DELETE, 0, HOST + "\n", null));
        TorRemote.handle(c, TorRemote.DELETE, 0, HOST, null);
        assertEquals(1, c.removals);
    }
}
