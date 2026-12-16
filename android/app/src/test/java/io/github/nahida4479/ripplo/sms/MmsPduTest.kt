package io.github.nahida4479.ripplo.sms

import org.junit.Assert.*
import org.junit.Test

class MmsPduTest {
    private fun hex(s: String) = s.replace(" ", "").chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    private fun z(s: String) = s.toByteArray() + 0.toByte()
    private val notice = hex("8c82 98") + z("T1") + hex("8d92 89 11 80") + z("+4012/TYPE=PLMN") +
        hex("8a80 8e03010203 880481020e10 83") + z("http://10.2.3.4/mms/1")
    private val retrieve = hex("8c84 8d92 8503010203 84 03 b3 89 83 02 04 03 038381ea 41c483 01 04 9e ffd8ffd9")
    private val jpeg = hex("ffd8ffd9")
    private fun rejects(block: () -> Unit) = assertTrue(runCatching(block).isFailure)

    @Test fun incoming() {
        assertEquals(MmsPdu.Notice("+4012", "http://10.2.3.4/mms/1", 66051, 3600500),
            MmsPdu.notice(notice, 500))
        val msg = MmsPdu.retrieve(retrieve)
        assertEquals("Aă", msg.body)
        assertArrayEquals(jpeg, msg.photo)
        assertFalse(msg.partial)
    }

    @Test fun truncation() {
        for (i in notice.indices) rejects { MmsPdu.notice(notice.copyOf(i), 0) }
        for (i in retrieve.indices) rejects { MmsPdu.retrieve(retrieve.copyOf(i)) }
        rejects { MmsPdu.retrieve(hex("8c8484a3818181818100")) }
        rejects { MmsPdu.retrieve(hex("8c8484a30101019e")) }
        rejects { MmsPdu.retrieve(hex("8c8499c08483") + z("error")) }
    }

    @Test fun locations() {
        for (bad in listOf("content://a.b/1", "file:///etc", "https://127.0.0.1", "http://localhost",
            "http://10.0.0.1@site.net", "https://site.net#x", "http://169.254.1.1",
            "http://127.1", "http://[::1]", "http://host.n\\bad", "http://host.local"))
            rejects { MmsPdu.host(bad) }
        assertEquals("mms.example.org", MmsPdu.host("https://mms.example.org:443/m?x=3"))
    }

    @Test fun outgoingBytes() {
        val expected = hex("8c8098") + z("A") + hex("8d9289018197") + z("+4012/TYPE=PLMN") +
            hex("84a30118 04 0c9e85") + z("photo.jpg") + hex("8e") + z("photo.jpg") + jpeg
        assertArrayEquals(expected, MmsPdu.send("+4012", "", jpeg, "A", expected.size))
        rejects { MmsPdu.send("+4012", "", jpeg, "A", expected.size - 1) }
        rejects { MmsPdu.send("123,456", "a", jpeg, "A", 500) }
        rejects { MmsPdu.send("123", "a".repeat(1001), jpeg, "A", 5000) }
    }

    @Test fun longParts() {
        for (n in listOf(127, 128, 16383, 16384, 300000)) {
            val photo = jpeg.copyOf(n)
            val sent = MmsPdu.send("123", "Bună", photo, "T1", 400000)
            sent[1] = 0x84.toByte()
            val received = MmsPdu.retrieve(sent)
            assertEquals("Bună", received.body)
            assertArrayEquals(photo, received.photo)
        }
    }

    @Test fun partialAndConfirmation() {
        val part = MmsPdu.retrieve(hex("8c8484a3020101834101039d010203"))
        assertTrue(part.partial)
        assertEquals("A", part.body)
        val conf = hex("8c8198") + z("ABC") + hex("8d929280")
        assertTrue(MmsPdu.accepted(conf, "ABC"))
        assertFalse(MmsPdu.accepted(conf, "DEF"))
        assertFalse(MmsPdu.accepted(conf.copyOf().apply { this[lastIndex] = -127 }, "ABC"))
    }
}
