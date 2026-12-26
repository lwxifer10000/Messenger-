package io.github.nahida4479.ripplo.bridge;

import android.content.Context;
import java.util.List;
import net.freehaven.tor.control.ConfigEntry;
import IPtProxy.Controller;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import org.json.JSONArray;
import org.json.JSONObject;

/** Access only on TorPlugin's serial worker. One client transport at a time. */
final class TorBridges {
    private Controller controller;
    private String running;

    boolean matches(String kind, net.freehaven.tor.control.TorControlConnection control)
            throws java.io.IOException {
        if (kind.isEmpty()) return running == null;
        if (!kind.equals(running)) return false;
        return verifiedTransport(kind, controller.port(kind),
            control.getConf(java.util.Arrays.asList("UseBridges", "ClientTransportPlugin")));
    }

    static boolean verifiedTransport(String kind, long port, List<ConfigEntry> entries) {
        if (port < 1 || port > 65535 || entries.size() != 2) return false;
        String expected = kind + " socks5 127.0.0.1:" + port;
        return entries.stream().anyMatch(e -> "UseBridges".equals(e.key()) && "1".equals(e.value()))
            && entries.stream().anyMatch(e -> "ClientTransportPlugin".equals(e.key())
                && expected.equals(e.value()));
    }

    void stop() {
        if (running != null) controller.stop(running);
        running = null;
    }

    String prepare(Context context, String kind, String custom) throws Exception {
        stop();
        if (kind.isEmpty()) return "";
        JSONArray lines;
        if ("webtunnel".equals(kind)) {
            if (custom.length() > 1024 || !custom.matches(
                "webtunnel [0-9a-fA-F.:\\[\\]]+:[0-9]{1,5} [A-Fa-f0-9]{40} url=https://[A-Za-z0-9.-]+(:[0-9]{1,5})?/[A-Za-z0-9._~/-]+( ver=[0-9.]+)?"))
                throw new IllegalArgumentException("Invalid WebTunnel bridge");
            lines = new JSONArray().put(custom);
        } else {
            if (!"snowflake".equals(kind) && !"obfs4".equals(kind))
                throw new IllegalArgumentException("Unexpected transport");
            try (InputStream in = context.getAssets().open("tor-bridges.json")) {
                java.io.ByteArrayOutputStream data = new java.io.ByteArrayOutputStream();
                byte[] chunk = new byte[4096];
                for (int n; (n = in.read(chunk)) != -1;) data.write(chunk, 0, n);
                lines = new JSONObject(new String(data.toByteArray(), StandardCharsets.UTF_8)).getJSONArray(kind);
            }
        }
        if (lines.length() == 0) throw new IllegalStateException("No bridges");
        if (controller == null) controller = new Controller(
            new java.io.File(context.getNoBackupFilesDir(), "tor-pt").getPath(), false, false, "ERROR", null);
        if ("snowflake".equals(kind)) {
            for (String part : lines.getString(0).split(" ")) {
                if (part.startsWith("ice=")) controller.setSnowflakeIceServers(part.substring(4));
                if (part.startsWith("url=")) controller.setSnowflakeBrokerUrl(part.substring(4));
                if (part.startsWith("fronts=")) controller.setSnowflakeFrontDomains(part.substring(7));
            }
        }
        controller.start(kind, "");
        running = kind;
        long port = controller.port(kind);
        if (port < 1 || port > 65535) throw new IllegalStateException("Transport unavailable");
        StringBuilder result = new StringBuilder("UseBridges 1\nClientTransportPlugin ")
            .append(kind).append(" socks5 127.0.0.1:").append(port).append('\n');
        for (int i = 0; i < lines.length(); i++)
            result.append("Bridge ").append(lines.getString(i)).append('\n');
        return result.toString();
    }
}
