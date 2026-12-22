package io.github.nahida4479.ripplo.bridge

import java.io.File
import java.net.InetAddress
import java.security.KeyStore
import java.security.cert.X509Certificate
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class PeerRoutesTest {
    @Test fun directoryRequiresIndependentVotesAndMatchingKey() {
        val list = JSONArray()
        repeat(7) { i ->
            val key = (i+1).toString().repeat(64)
            list.put(JSONObject().put("public_ip","192.0.2.${i+1}").put("storage_port",1234)
                .put("pubkey_ed25519",key).put("pubkey_x25519",key))
        }
        val copy = JSONArray(list.toString())
        copy.getJSONObject(0).put("public_ip","127.0.0.1")
        assertEquals(6, SessionDirectory.consensus(listOf(list,copy)) { it }.size)
        assertThrows(IllegalStateException::class.java) { SessionDirectory.consensus(listOf(list)) { it } }
        assertThrows(IllegalStateException::class.java) { SessionDirectory.consensus(listOf(list,copy)) { "wrong" } }
        for (addr in listOf("localhost","127.0.0.1","1.1.1.1","192.168.01.2","::1")) {
            assertThrows(IllegalArgumentException::class.java) { BrambleLan.localAddress(addr) }
        }
    }

    private fun identity(): KeyStore.PrivateKeyEntry {
        val dir = java.nio.file.Files.createTempDirectory("messenger-tls").toFile()
        val file = File(dir,"test.p12")
        val password = "test-only"
        try {
            val process = ProcessBuilder(File(System.getProperty("java.home"),"bin/keytool").path,
                "-genkeypair","-alias","test","-keyalg","EC","-groupname","secp256r1",
                "-storetype","PKCS12","-keystore",file.path,"-storepass",password,
                "-dname","CN=localhost","-validity","1").redirectErrorStream(true).start()
            check(process.waitFor(20,TimeUnit.SECONDS) && process.exitValue()==0)
            val ks = KeyStore.getInstance("PKCS12")
            file.inputStream().use { ks.load(it,password.toCharArray()) }
            return ks.getEntry("test",KeyStore.PasswordProtection(password.toCharArray())) as KeyStore.PrivateKeyEntry
        } finally { file.delete(); dir.delete() }
    }

    @Test fun twoMutualTlsPeers() {
        val a = identity()
        val b = identity()
        fun pin(entry: KeyStore.PrivateKeyEntry) = BrambleLan.pin(entry.certificate as X509Certificate)
        assertThrows(java.security.cert.CertificateException::class.java) {
            BrambleLan.PeerTrust(pin(a)).verify(b.certificate as X509Certificate)
        }
        val pool = Executors.newSingleThreadExecutor()
        try {
            val ip = InetAddress.getLoopbackAddress()
            BrambleLan(a,pin(b),ip,ip).use { left ->
                BrambleLan(b,pin(a),ip,ip).use { right ->
                    repeat(4) { i ->
                        val frame = byteArrayOf(1,i.toByte(),3)
                        val src = if (i%2==0) left else right
                        val dst = if (i%2==0) right else left
                        val future = pool.submit<Boolean> {
                            var ok = false
                            dst.accept { ok = it.contentEquals(frame); ok }
                            ok
                        }
                        src.send(frame)
                        assertTrue(future.get(10,TimeUnit.SECONDS))
                    }
                }
            }
        } finally { pool.shutdownNow() }
    }
}
