package io.github.nahida4479.ripplo.bridge

import java.net.URL
import java.net.InetAddress
import javax.net.ssl.HttpsURLConnection
import org.json.JSONObject
import org.json.JSONArray
import org.bouncycastle.util.encoders.Hex
import network.loki.messenger.libsession_util.Curve25519

/** Public directory only. Never send an account ID or payload to a seed. */
internal object SessionDirectory {
    private var cached: SessionSwarm? = null
    private var expires = 0L
    private var retry = 0L

    @Synchronized fun current(): SessionSwarm {
        val now = android.os.SystemClock.elapsedRealtime()
        if (now < expires) return checkNotNull(cached)
        check(now >= retry)
        retry = now + 60000
        val replies = (1..3).mapNotNull {
            try { seed(it) } catch (_: java.io.IOException) { null }
            catch (_: org.json.JSONException) { null }
        }
        val nodes = consensus(replies) { Hex.toHexString(Curve25519.pubKeyFromED25519(Hex.decode(it))) }
        return SessionSwarm(nodes).also { cached = it; expires = now + 900000 }
    }

    fun consensus(replies: List<JSONArray>, derive: (String) -> String): List<SessionSwarm.Node> {
        val votes = mutableMapOf<List<String>, Int>()
        for (reply in replies) {
            require(reply.length() <= 10000)
            val unique = mutableSetOf<List<String>>()
            for (i in 0 until reply.length()) {
                val n = reply.getJSONObject(i)
                unique.add(listOf(n.optString("public_ip"), n.optString("storage_port"),
                    n.optString("pubkey_ed25519"), n.optString("pubkey_x25519")))
            }
            unique.forEach { votes[it] = (votes[it] ?: 0) + 1 }
        }
        return votes.filterValues { it >= 2 }.keys.mapNotNull { (ip, port, ed, x) ->
            val n = try { SessionSwarm.Node(ip, port.toInt(), ed, x) }
                catch (_: IllegalArgumentException) { return@mapNotNull null }
            val a = InetAddress.getByAddress(ip.split('.').map { it.toInt().toByte() }.toByteArray())
            if (a.isAnyLocalAddress || a.isSiteLocalAddress || a.isLoopbackAddress ||
                a.isLinkLocalAddress || a.isMulticastAddress || ip.startsWith("0.") ||
                ip.substringBefore('.').toInt() >= 224 ||
                (ip.startsWith("100.") && ip.split('.')[1].toInt() in 64..127)) return@mapNotNull null
            n.takeIf { derive(ed) == x }
        }.also { check(it.size >= 6) }
    }

    private fun seed(number: Int): JSONArray {
        val url = URL("https://seed$number.getsession.org:4443/json_rpc")
        val c = url.openConnection() as HttpsURLConnection
        try {
            c.connectTimeout = 2400
            c.readTimeout = 3400
            c.instanceFollowRedirects = false
            c.useCaches = false
            c.doOutput = true
            c.setRequestProperty("Content-Type","application/json")
            val body = """{"jsonrpc":"2.0","id":"0","method":"get_n_service_nodes","params":{"active_only":true,"fields":["public_ip","storage_port","pubkey_x25519","pubkey_ed25519"]}}""".toByteArray()
            c.setFixedLengthStreamingMode(body.size)
            c.outputStream.use { it.write(body) }
            if (c.responseCode != 200) throw java.io.IOException("seed unavailable")
            val bytes = c.inputStream.use { input ->
                val out = java.io.ByteArrayOutputStream()
                val buf = ByteArray(8192)
                while (true) {
                    val count = input.read(buf)
                    if (count < 0) break
                    if (out.size() + count > 3000000) throw java.io.IOException("directory size")
                    out.write(buf, 0, count)
                }
                out.toByteArray()
            }
            return JSONObject(bytes.decodeToString()).getJSONObject("result").getJSONArray("service_node_states")
        } finally { c.disconnect() }
    }
}
