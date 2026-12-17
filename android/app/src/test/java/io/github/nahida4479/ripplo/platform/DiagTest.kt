package io.github.nahida4479.ripplo.platform

import org.junit.Assert.*
import org.junit.Test

class DiagTest {
    @Test fun noBluetoothAddressesOrExtraLinesInDeviceDiagnostics() {
        val mark = Diag.mark()
        val address = "DE:ad:BE:ef:12:34"
        Diag.i("radio $address\nsecond line")
        Diag.w("x".repeat(4096))
        Diag.stage("ble", address, "connected", "peer=$address")
        val lines = Diag.since(mark)
        assertEquals(3, lines.size)
        assertTrue(lines.none { "DE:ad" in it || '\n' in it || it.length > 530 })
        assertTrue(lines.last().contains("connected"))
        Diag.clear()
        assertTrue(Diag.dump().isEmpty())
    }
}
