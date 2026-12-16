package io.github.nahida4479.ripplo.transport.lora

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.hardware.usb.*
import java.io.IOException
import java.util.concurrent.atomic.AtomicBoolean

/** Android USB host, CDC ACM only. Port selection and permission are explicit. */
internal object LoraUsb {
    private fun manager(ctx: Context) = ctx.getSystemService(Context.USB_SERVICE) as? UsbManager
    private fun id(d: UsbDevice) = "usb:${d.vendorId}:${d.productId}:${d.deviceName}"
    private fun iface(d: UsbDevice, type: Int) =
        (0 until d.interfaceCount).map { d.getInterface(it) }.firstOrNull { it.interfaceClass == type }

    fun list(ctx: Context): List<LoraFound> = try {
        manager(ctx)?.deviceList?.values.orEmpty().filter {
            iface(it, UsbConstants.USB_CLASS_COMM)?.interfaceSubclass == 2 &&
                iface(it, UsbConstants.USB_CLASS_CDC_DATA) != null
        }.map { LoraFound(id(it), it.productName ?: "CDC ACM ${it.deviceId}", "usb") }
    } catch (_: SecurityException) { emptyList() }

    private fun device(manager: UsbManager, key: String) =
        manager.deviceList.values.firstOrNull { id(it) == key } ?: throw IOException("usb_missing")

    fun request(ctx: Context, key: String) {
        val m = manager(ctx) ?: throw IOException("usb_missing")
        val d = device(m, key)
        if (!m.hasPermission(d)) {
            val result = Intent(ctx.packageName + ".USB_PERMISSION").setPackage(ctx.packageName)
            m.requestPermission(d, PendingIntent.getBroadcast(ctx, d.deviceId, result,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
        }
    }

    fun open(ctx: Context, key: String, listener: LoraRadioListener): LoraRadio {
        val m = manager(ctx) ?: throw IOException("usb_missing")
        val d = device(m, key)
        val control = iface(d, UsbConstants.USB_CLASS_COMM) ?: throw IOException("usb_control")
        val data = iface(d, UsbConstants.USB_CLASS_CDC_DATA) ?: throw IOException("usb_data")
        val ends = (0 until data.endpointCount).map { data.getEndpoint(it) }
            .filter { it.type == UsbConstants.USB_ENDPOINT_XFER_BULK }
        val input = ends.firstOrNull { it.direction == UsbConstants.USB_DIR_IN } ?: throw IOException("usb_in")
        val output = ends.firstOrNull { it.direction == UsbConstants.USB_DIR_OUT } ?: throw IOException("usb_out")
        val until = android.os.SystemClock.elapsedRealtime() + 18000
        while (!m.hasPermission(d) && android.os.SystemClock.elapsedRealtime() < until) {
            if (device(m, key).deviceId != d.deviceId) throw IOException("usb_missing")
            Thread.sleep(200)
        }
        if (!m.hasPermission(d)) throw IOException("usb_permission")
        val conn = m.openDevice(d) ?: throw IOException("usb_open")
        try {
            if (!conn.claimInterface(control, true) || !conn.claimInterface(data, true)) throw IOException("usb_busy")
            val baud = byteArrayOf(0, 0xc2.toByte(), 1, 0, 0, 0, 8) // 115200 8N1
            if (conn.controlTransfer(0x21, 0x20, 0, control.id, baud, 7, 2000) != 7) throw IOException("usb_baud")
            conn.controlTransfer(0x21, 0x22, 1, control.id, null, 0, 2000)
            return object : LoraRadio {
                override val id = key
                override val name = d.productName ?: "CDC ACM"
                override val link = "usb"
                private val closed = AtomicBoolean()

                init {
                    Thread({
                        val buf = ByteArray(1024)
                        val frames = SerialFrames()
                        try {
                            while (!closed.get()) {
                                val n = conn.bulkTransfer(input, buf, buf.size, 1000)
                                if (n > 0) frames.feed(buf, n, listener::onFromRadio)
                                else {
                                    if (!m.deviceList.containsKey(d.deviceName)) break
                                    Thread.sleep(50)
                                }
                            }
                        } catch (_: Exception) {
                            // Transport will close this session and schedule reconnection.
                        } finally {
                            if (closed.compareAndSet(false, true)) {
                                conn.close()
                                listener.onClosed()
                            }
                        }
                    }, "messenger-usb").apply { isDaemon = true }.start()
                }

                @Synchronized override fun write(message: ByteArray) {
                    val bytes = SerialFrames.frame(message)
                    var pos = 0
                    while (pos < bytes.size) {
                        val n = conn.bulkTransfer(output, bytes, pos, bytes.size - pos, 2000)
                        if (n <= 0) throw IOException("usb_write")
                        pos += n
                    }
                }

                override fun close() {
                    if (closed.compareAndSet(false, true)) conn.close()
                }
            }
        } catch (e: Exception) {
            conn.close()
            throw e
        }
    }
}

internal class SerialFrames {
    private val buffer = ByteArray(512)
    private var size = 0
    private var pos = -4
    fun feed(bytes: ByteArray, length: Int, accept: (ByteArray) -> Unit) {
        for (i in 0 until length) {
            val b = bytes[i].toInt() and 255
            when (pos) {
                -4 -> if (b == 0x94) pos = -3
                -3 -> pos = when (b) { 0xc3 -> -2; 0x94 -> -3; else -> -4 }
                -2 -> { size = b shl 8; pos = -1 }
                -1 -> { size += b; pos = if (size in 1..512) 0 else -4 }
                else -> {
                    buffer[pos++] = bytes[i]
                    if (pos == size) { pos = -4; accept(buffer.copyOf(size)) }
                }
            }
        }
    }
    companion object {
        fun frame(payload: ByteArray): ByteArray {
            require(payload.size in 1..512)
            return byteArrayOf(0x94.toByte(), 0xc3.toByte(), (payload.size shr 8).toByte(), payload.size.toByte()) + payload
        }
    }
}
