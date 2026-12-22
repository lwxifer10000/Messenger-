package io.github.nahida4479.ripplo.bridge

import java.math.BigInteger
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.spec.NamedParameterSpec
import java.security.spec.XECPublicKeySpec
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import org.bouncycastle.util.encoders.Hex
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class SessionSwarmTest {
    @Test fun lookupThroughThreeDistinctHops() {
        val generator = KeyPairGenerator.getInstance("X25519")
        val pairs = List(6) { generator.generateKeyPair() }
        val nodes = pairs.mapIndexed { i, kp ->
            SessionSwarm.Node("192.0.2.${i+1}", 443, (i+1).toString().repeat(64),
                Hex.toHexString(kp.public.encoded.takeLast(32).toByteArray()))
        }
        val id = "05" + "ac".repeat(32)
        var corrupt = false
        var inject = false
        val swarm = SessionSwarm(nodes) { guard, wire ->
            var node = guard
            val visited = mutableSetOf<SessionSwarm.Node>()
            var key = ByteArray(0)
            var clear = wire
            var envelope = ByteArray(0)
            fun unpack(): JSONObject {
                val buf = ByteBuffer.wrap(clear).order(ByteOrder.LITTLE_ENDIAN)
                envelope = ByteArray(buf.int)
                buf.get(envelope)
                return JSONObject(clear.decodeToString(buf.position(), clear.size))
            }
            repeat(4) { step ->
                val meta = unpack()
                if (step > 0) node = nodes.single { it.ed == meta.getString("destination") }
                assertTrue(visited.add(node))
                val raw = Hex.decode(meta.getString("ephemeral_key"))
                val spec = XECPublicKeySpec(NamedParameterSpec.X25519, BigInteger(1, raw.reversedArray()))
                val agreement = KeyAgreement.getInstance("X25519")
                agreement.init(pairs[nodes.indexOf(node)].private)
                agreement.doPhase(KeyFactory.getInstance("X25519").generatePublic(spec), true)
                key = Mac.getInstance("HmacSHA256").apply {
                    init(SecretKeySpec("LOKI".toByteArray(), "HmacSHA256"))
                }.doFinal(agreement.generateSecret())
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, envelope, 0, 12))
                clear = cipher.doFinal(envelope, 12, envelope.size - 12)
            }
            assertEquals("", unpack().getString("headers"))
            val rpc = JSONObject(envelope.decodeToString())
            assertEquals("get_snodes_for_pubkey", rpc.getString("method"))
            assertEquals(id, rpc.getJSONObject("params").getString("pubkey"))
            val members = JSONArray()
            nodes.take(3).forEach {
                members.put(JSONObject().put("ip", if (inject) "127.0.0.1" else it.ip).put("port", it.port)
                    .put("pubkey_ed25519", it.ed).put("pubkey_x25519", it.x))
            }
            val response = JSONObject().put("status", 200).put("body", JSONObject().put("snodes", members).toString())
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"))
            val encrypted = cipher.iv + cipher.doFinal(response.toString().encodeToByteArray())
            if (corrupt) encrypted[0] = (encrypted[0].toInt() xor 1).toByte()
            Base64.getEncoder().encode(encrypted)
        }
        repeat(20) { assertEquals(nodes.take(3), swarm.lookup(id)) }
        inject = true
        assertThrows(IllegalStateException::class.java) { swarm.lookup(id) }
        inject = false
        corrupt = true
        assertThrows(javax.crypto.AEADBadTagException::class.java) { swarm.lookup(id) }
    }
}
