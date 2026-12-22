package io.github.nahida4479.ripplo.bridge

import java.net.URL
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import javax.net.ssl.HttpsURLConnection
import org.bouncycastle.crypto.params.X25519PrivateKeyParameters
import org.bouncycastle.crypto.params.X25519PublicKeyParameters
import org.bouncycastle.util.encoders.Hex
import org.json.JSONObject

/** Storage RPC v3, following Session Android OnionBuilder and OnionSessionApiExecutor.
 * Only nodes from an independently trusted directory may be contacted. No direct RPC retry.
 */
internal class SessionSwarm(
    directory: List<Node>,
    private val pin: SessionGuard? = null,
    private val post: (Node, ByteArray) -> ByteArray = { n, b -> postGuard(n,b,pin) },
) {
    class Node(val ip: String, val port: Int, val ed: String, val x: String) {
        init {
            val parts = ip.split('.')
            require(parts.size == 4 && parts.all { it.toIntOrNull() in 0..255 && it.toInt().toString() == it })
            require(port in 1..65535 && ip != "0.0.0.0")
            require(listOf(ed, x).all { it.matches(Regex("[0-9a-f]{64}")) && it.any { c -> c != '0' } })
        }
    }

    private val nodes = directory.toList()
    private val random = SecureRandom()
    init {
        require(nodes.size >= 4)
        for (field in listOf(Node::ed, Node::x, Node::ip)) require(nodes.distinctBy(field).size == nodes.size)
    }

    private val guard = pin?.let { spec -> nodes.single { it.ed == spec.ed } }
    fun pinned(spec: SessionGuard) = SessionSwarm(nodes, spec)

    fun lookup(id: String): List<Node> {
        require(id.matches(Regex("05[0-9a-f]{64}")))
        val response = rpc(nodes.filterNot { it === guard }.shuffled(random).first(), "get_snodes_for_pubkey", JSONObject().put("pubkey", id))
        val entries = response.getJSONArray("snodes")
        require(entries.length() in 3..128)
        return (0 until entries.length()).mapNotNull { i ->
            val item = entries.getJSONObject(i)
            nodes.find { it.ed == item.getString("pubkey_ed25519") && it.x == item.getString("pubkey_x25519") &&
                it.ip == item.getString("ip") && it.port == item.getInt("port") }
        }.distinct().also { check(it.size >= 3) }.filterNot { it === guard }
    }

    private fun pack(data: ByteArray, metadata: JSONObject): ByteArray {
        val json = metadata.toString().encodeToByteArray()
        return ByteBuffer.allocate(4 + data.size + json.size).order(ByteOrder.LITTLE_ENDIAN)
            .putInt(data.size).put(data).put(json).array()
    }

    private class Layer(val data: ByteArray, val ephemeral: String, val key: ByteArray)

    private fun wrap(node: Node, clear: ByteArray): Layer {
        val ephemeral = X25519PrivateKeyParameters(random)
        val secret = ByteArray(32)
        val key = try {
            ephemeral.generateSecret(X25519PublicKeyParameters(Hex.decode(node.x), 0), secret, 0)
            Mac.getInstance("HmacSHA256").apply {
                init(SecretKeySpec("LOKI".encodeToByteArray(), "HmacSHA256"))
            }.doFinal(secret)
        } finally { secret.fill(0) }
        val aes = Cipher.getInstance("AES/GCM/NoPadding")
        aes.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"))
        check(aes.iv.size == 12)
        return Layer(aes.iv + aes.doFinal(clear), Hex.toHexString(ephemeral.generatePublicKey().encoded), key)
    }

    fun rpc(target: Node, method: String, params: JSONObject): JSONObject {
        require(target in nodes && method in setOf("get_snodes_for_pubkey", "store", "retrieve"))
        require(target !== guard)
        val path = (listOfNotNull(guard) + nodes.filter { it !== target && it !== guard }.shuffled(random)).take(3)
        val request = JSONObject().put("method", method).put("params", params).toString().encodeToByteArray()
        require(request.size <= 64000)
        val core = wrap(target, pack(request, JSONObject().put("headers", "")))
        try {
            var next = target
            var layer = core
            for (hop in path.asReversed()) {
                layer = wrap(hop, pack(layer.data, JSONObject().put("destination", next.ed)
                    .put("ephemeral_key", layer.ephemeral)))
                layer.key.fill(0)
                next = hop
            }
            val body = post(path.first(), pack(layer.data, JSONObject().put("ephemeral_key", layer.ephemeral)))
            require(body.size in 40..MAX_RESPONSE)
            val bytes = Base64.getDecoder().decode(body)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(core.key, "AES"), GCMParameterSpec(128, bytes, 0, 12))
            val response = JSONObject(cipher.doFinal(bytes, 12, bytes.size - 12).decodeToString())
            check(response.getInt("status") == 200)
            return JSONObject(response.getString("body"))
        } finally { core.key.fill(0) }
    }

    companion object {
        private const val MAX_RESPONSE = 2 * 1024 * 1024
        private fun postGuard(node: Node, body: ByteArray, pin: SessionGuard?): ByteArray {
            val url = URL("https", node.ip, node.port, "/onion_req/v2")
            val c = url.openConnection() as HttpsURLConnection
            try {
                pin?.configure(c,node)
                c.connectTimeout = 6000
                c.readTimeout = 10000
                c.instanceFollowRedirects = false
                c.useCaches = false
                c.doOutput = true
                c.setFixedLengthStreamingMode(body.size)
                c.setRequestProperty("Content-Type", "application/octet-stream")
                c.outputStream.use { it.write(body) }
                check(c.responseCode == 200 && c.contentLengthLong <= MAX_RESPONSE)
                return c.inputStream.use { input ->
                    val out = java.io.ByteArrayOutputStream()
                    val buffer = ByteArray(8192)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        require(out.size() + count <= MAX_RESPONSE)
                        out.write(buffer, 0, count)
                    }
                    out.toByteArray()
                }
            } finally { c.disconnect() }
        }
    }
}
