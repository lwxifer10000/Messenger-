package io.github.nahida4479.ripplo.bridge

import android.media.MediaDataSource
import java.io.ByteArrayOutputStream

internal class MemoryVideo(private val data: ByteArray) : MediaDataSource() {
    override fun getSize() = data.size.toLong()
    override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
        if (size == 0) return 0
        if (position < 0 || position >= data.size) return -1
        val count = minOf(data.size - position.toInt(), size)
        data.copyInto(buffer, offset, position.toInt(), position.toInt() + count)
        return count
    }
    override fun close() { data.fill(0) }
}

// Text preview only. Never unpack paths, interpret relationships, run macros,
// evaluate formulas or fetch linked resources.
internal object VaultText {
    fun extract(data: ByteArray, kind: String): String {
        val parts = sortedMapOf<String,ByteArray>()
        java.util.zip.ZipInputStream(data.inputStream()).use { zip ->
            var remaining = 12 * 1024 * 1024
            var count = 0
            val buf = ByteArray(16384)
            while (true) {
                val name = zip.nextEntry?.name ?: break
                require(++count <= 2048)
                val keep = when (kind) {
                    "docx" -> name == "word/document.xml"
                    "xlsx" -> name == "xl/sharedStrings.xml" || name.matches(Regex("xl/worksheets/sheet[0-9]+[.]xml"))
                    "epub" -> name.endsWith(".xhtml") || name.endsWith(".html")
                    else -> false
                }
                val out = if (keep) ByteArrayOutputStream() else null
                while (true) {
                    val n = zip.read(buf)
                    if (n < 0) break
                    remaining -= n
                    require(remaining >= 0)
                    out?.write(buf,0,n)
                }
                if (out != null) parts[name] = out.toByteArray()
            }
        }
        val text = StringBuilder()
        val shared = mutableListOf<String>()
        val item = StringBuilder()
        for ((path, bytes) in parts) {
            val strings = path == "xl/sharedStrings.xml"
            val parser = org.xmlpull.v1.XmlPullParserFactory.newInstance().newPullParser()
            // Some providers never support DTDs and reject even an explicit false.
            val docDecl = org.xmlpull.v1.XmlPullParser.FEATURE_PROCESS_DOCDECL
            if (parser.getFeature(docDecl)) parser.setFeature(docDecl, false)
            require(!parser.getFeature(docDecl))
            parser.setFeature(org.xmlpull.v1.XmlPullParser.FEATURE_PROCESS_NAMESPACES,true)
            parser.setInput(bytes.inputStream(),"UTF-8")
            var reference = false
            var ignored = 0
            if (kind == "xlsx" && !strings) text.appendLine(path.substringAfterLast('/'))
            while (true) {
                val event = parser.nextToken()
                if (event == org.xmlpull.v1.XmlPullParser.END_DOCUMENT) break
                require(parser.depth < 100 && text.length <= 500000)
                val tag = parser.name
                when(event) {
                    org.xmlpull.v1.XmlPullParser.DOCDECL -> throw IllegalArgumentException()
                    org.xmlpull.v1.XmlPullParser.START_TAG -> {
                        if (tag in listOf("script","style","head","f")) ignored++
                        if (tag == "si") item.clear()
                        if (tag == "c") reference = parser.getAttributeValue(null,"t") == "s"
                        if (tag == "br") text.appendLine()
                    }
                    org.xmlpull.v1.XmlPullParser.TEXT, org.xmlpull.v1.XmlPullParser.CDSECT -> if (ignored == 0) {
                        val value = parser.text
                        require(value.length <= 500000)
                        if (strings) item.append(value)
                        else if (reference) text.append(shared.getOrNull(value.trim().toIntOrNull() ?: -1).orEmpty())
                        else text.append(value)
                    }
                    org.xmlpull.v1.XmlPullParser.END_TAG -> {
                        if (tag in listOf("script","style","head","f")) ignored--
                        if (tag == "si") { require(shared.size < 100000); shared.add(item.toString()) }
                        if (tag == "c") { reference = false; text.append('\t') }
                        if (tag in listOf("p","row","div","h1","h2","li")) text.appendLine()
                    }
                }
            }
        }
        return text.toString().trim().also { require(it.isNotBlank()) }
    }
}
