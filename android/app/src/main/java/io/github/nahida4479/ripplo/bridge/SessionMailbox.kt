package io.github.nahida4479.ripplo.bridge

import java.util.Base64
import network.loki.messenger.libsession_util.ED25519
import network.loki.messenger.libsession_util.Curve25519
import network.loki.messenger.libsession_util.protocol.SessionProtocol
import network.loki.messenger.libsession_util.util.KeyPair
import org.bouncycastle.util.encoders.Hex
import org.json.JSONObject

/** Worker-thread operations for a dedicated Messenger Session identity.
 * The caller must pin the peer, supply trusted network time and commit cursors after persistence.
 */
internal class SessionMailbox(
    private val swarm: SessionSwarm,
    private val keys: KeyPair,
    private val peer: String,
    private val backendKey: ByteArray,
) {
    private val ed = keys.pubKey.data
    private val own = "05" + Hex.toHexString(Curve25519.pubKeyFromED25519(ed))
    init {
        require(peer.matches(Regex("05[0-9a-f]{64}")) && peer != own && backendKey.size == 32)
    }

    fun store(frame: ByteArray, now: Long): String {
        require(frame.size in 1..14000 && frame.first() == 1.toByte() && now > 0)
        val envelope = SessionProtocol.encodeFor1o1(frame, keys.secretKey.data, now, Hex.decode(peer), null)
        val params = JSONObject().put("pubkey", peer).put("timestamp", now.toString())
            .put("ttl", "604800000").put("data", Base64.getEncoder().encodeToString(envelope))
        val target = swarm.lookup(peer).shuffled(java.security.SecureRandom()).first()
        return swarm.rpc(target, "store", params).getString("hash").also { require(it.length in 1..128) }
    }

    fun read(now: Long, cursor: (String) -> String?, consume: (String, String, ByteArray) -> Boolean) {
        require(now > 0)
        val target = swarm.lookup(own).shuffled(java.security.SecureRandom()).first()
        val signature = ED25519.sign(keys.secretKey.data, "retrieve$now".encodeToByteArray())
        val params = JSONObject().put("pubkey", own).put("timestamp", now)
            .put("pubkey_ed25519", Hex.toHexString(ed)).put("max_size", 512000)
            .put("signature", Base64.getEncoder().encodeToString(signature))
        cursor(target.ed)?.let { params.put("last_hash", it) }
        val messages = swarm.rpc(target, "retrieve", params).getJSONArray("messages")
        for (i in 0 until messages.length()) {
            val item = messages.getJSONObject(i)
            val hash = item.getString("hash")
            val data = item.getString("data")
            require(hash.length in 1..128 && data.length in 1..65536)
            val decoded = SessionProtocol.decodeFor1o1(keys.secretKey.data, Base64.getDecoder().decode(data), backendKey)
            require("05" + Hex.toHexString(decoded.senderX25519PubKey.data) == peer)
            val frame = decoded.contentPlainText.data
            require(frame.size in 1..14000 && frame.first() == 1.toByte())
            if (!consume(target.ed, hash, frame)) break
        }
    }
}
