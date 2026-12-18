package io.github.nahida4479.ripplo.platform

import java.text.SimpleDateFormat
import java.util.ArrayDeque
import java.util.Date
import java.util.Locale

internal object Diag {
    private const val MAX = 600
    private val address = Regex("(?i)(?:[0-9a-f]{2}:){5}[0-9a-f]{2}")
    private val ip = Regex("""\b(?:\d{1,3}\.){3}\d{1,3}(?::\d+)?\b|(?:[0-9a-fA-F]{0,4}:){2,}[0-9a-fA-F:]{0,39}(?:%\w+)?""")
    private val identifier = Regex("""\b(?:[0-9a-fA-F]{8,}|[0-9A-Z]{16})\b""")
    private val controls = Regex("[\\p{Cntrl}]")

    // Keep diagnostics local and bounded, including platform error messages.
    private fun clean(value: String): String =
        controls.replace(value.take(530), " ").replace(address, "[device]")
            .replace(ip, "[address]").replace(identifier, "[id]").take(512)

    private val lines = ArrayDeque<String>()
    private var added = 0L
    private val clock = SimpleDateFormat("HH:mm:ss.SSS", Locale.US)

    fun i(m: String) {
        add(m)
    }

    fun w(m: String) {
        add("! $m")
    }

    fun interface StageSink {
        fun onStage(medium: String, node: String, stage: String, detail: String)
    }

    @Volatile
    var sink: StageSink? = null

    fun stage(medium: String, node: String?, stage: String, detail: String?) {
        val n = if (node.isNullOrEmpty()) "-" else clean(node).take(8)
        val d = clean(detail ?: "")
        val suffix = if (d.isEmpty()) "" else " $d"
        add("$medium $n $stage$suffix")
        sink?.onStage(medium, n, stage, d)
    }

    @Synchronized
    private fun add(m: String) {
        if (lines.size >= MAX) lines.removeFirst()
        added++
        lines.addLast(clock.format(Date()) + " " + clean(m))
    }

    @Synchronized
    fun mark(): Long = added

    @Synchronized
    fun since(mark: Long): List<String> = lines.toList().takeLast(minOf(added - mark, lines.size.toLong()).toInt())

    @Synchronized
    fun dump(): String = lines.joinToString("") { "$it\n" }

    @Synchronized
    fun clear() {
        lines.clear()
    }
}
