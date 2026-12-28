package io.github.nahida4479.ripplo.calls

import android.content.Context
import android.net.ConnectivityManager
import android.net.DnsResolver
import android.net.Network
import android.os.CancellationSignal
import android.os.SystemClock
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executor
import java.util.concurrent.TimeUnit

/** Access-network DNS SRV discovery for approved Internet calls only.
 * Never use a peer-supplied domain, persistent identifier or stored credentials. */
internal object NetworkTurn {
    private val label = Regex("[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?")
    fun domain(value: String?): String? {
        val d = value?.trim()?.split(Regex("[, ]+"))?.firstOrNull()?.trimEnd('.')?.lowercase() ?: return null
        return d.takeIf { it.length in 4..230 && '.' in it && it.split('.').all(label::matches) &&
            it.last().isLetter() && it.substringAfterLast('.') !in setOf("local","localhost","invalid","arpa","test","onion") }
    }

    // Only the owner name may be compressed. RFC 2782 forbids compression of Target.
    fun parse(bytes: ByteArray, domain: String): String? = runCatching {
        require(bytes.size in 12..4096)
        var pos = 0
        fun byte() = bytes[pos++].toInt() and 255
        fun word() = (byte() shl 8) or byte()
        fun name(pointer: Boolean): String {
            val parts = mutableListOf<String>()
            var resume = -1
            var jumps = 0
            while (true) {
                val n = byte()
                if (n == 0) break
                if (n >= 192) {
                    require(pointer && ++jumps <= 6)
                    val at = ((n and 63) shl 8) or byte()
                    require(at in 12 until pos-2)
                    if (resume < 0) resume = pos
                    pos = at
                } else {
                    require(n <= 63 && parts.size < 64)
                    val part = String(bytes, pos, n, Charsets.US_ASCII).lowercase()
                    require('.' !in part)
                    parts.add(part)
                    pos += n
                }
            }
            if (resume >= 0) pos = resume
            return parts.joinToString(".").also { require(it.length <= 253) }
        }
        word()
        require((word() and 0xfa0f) == 0x8000 && word() == 1)
        val count = word()
        require(count in 1..16)
        pos = 12
        val owner = "_turns._tcp.$domain"
        require(name(false) == owner && word() == 33 && word() == 1)
        var best: String? = null
        var priority = 65536
        repeat(count) {
            val host = name(true)
            val type = word()
            val klass = word()
            pos += 4
            val length = word()
            val end = pos + length
            require(end <= bytes.size)
            if (host == owner && type == 33 && klass == 1) {
                val rank = word()
                word()
                val port = word()
                val target = name(false)
                require(pos == end)
                if (rank < priority && port in setOf(443, 5349) && target.endsWith(".$domain") &&
                    target.split('.').all(label::matches)) {
                    priority = rank
                    best = "turns:$target:$port?transport=tcp"
                }
            }
            pos = end
        }
        best
    }.getOrNull()

    private data class Cached(val net: Network, val suffix: String, val until: Long, val url: String?)
    @Volatile private var last: Cached? = null

    // Worker only. Failure or no announcement leaves standard ICE running.
    fun lookup(context: Context): String? = runCatching {
        val cm = context.getSystemService(ConnectivityManager::class.java) ?: return null
        val net = cm.activeNetwork ?: return null
        val suffix = domain(cm.getLinkProperties(net)?.domains) ?: return null
        last?.let { if (it.net == net && it.suffix == suffix && it.until > SystemClock.elapsedRealtime()) return it.url }
        val done = CountDownLatch(1)
        val cancel = CancellationSignal()
        var url: String? = null
        DnsResolver.getInstance().rawQuery(net, "_turns._tcp.$suffix", 1, 33,
            DnsResolver.FLAG_NO_RETRY, Executor { it.run() }, cancel,
            object : DnsResolver.Callback<ByteArray> {
                override fun onAnswer(answer: ByteArray, rcode: Int) {
                    if (rcode == 0) url = parse(answer, suffix)
                    done.countDown()
                }
                override fun onError(error: DnsResolver.DnsException) { done.countDown() }
            })
        if (!done.await(350, TimeUnit.MILLISECONDS)) { cancel.cancel(); return null }
        if (cm.activeNetwork != net) return null
        last = Cached(net, suffix, SystemClock.elapsedRealtime() + 30000, url)
        url
    }.getOrNull()
}
