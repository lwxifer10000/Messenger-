package io.github.nahida4479.ripplo.bridge

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.media.MediaDataSource
import android.media.MediaPlayer
import android.os.ParcelFileDescriptor
import android.view.Surface
import io.flutter.view.TextureRegistry
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File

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

internal class VaultMovie(textures: TextureRegistry, bytes: ByteArray) {
    private val source = MemoryVideo(bytes)
    private val entry = textures.createSurfaceTexture()
    private val surface = Surface(entry.surfaceTexture())
    private val player = MediaPlayer()
    private var ready = false
    private var failed = false
    private var pending: MethodChannel.Result? = null
    fun open(result: MethodChannel.Result) {
        pending = result
        player.setOnErrorListener { _, _, _ ->
            failed = true
            pending?.error("video", null, null)
            pending = null
            true
        }
        player.setOnPreparedListener {
            val width = it.videoWidth
            val height = it.videoHeight
            if (width in 1..8192 && height in 1..8192 && it.duration > 0) {
                entry.surfaceTexture().setDefaultBufferSize(width, height)
                ready = true
                pending?.success(mapOf("texture" to entry.id(), "width" to width,
                    "height" to height, "duration" to it.duration))
            } else pending?.error("video", null, null)
            pending = null
        }
        player.setSurface(surface)
        player.setDataSource(source)
        player.prepareAsync()
    }
    fun control(action: String, ms: Int?): Map<String,Any> {
        check(ready && !failed)
        when(action) {
            "play" -> player.start()
            "pause" -> player.pause()
            "seek" -> player.seekTo(requireNotNull(ms).coerceIn(0,player.duration))
            "status" -> Unit
            else -> error("invalid control")
        }
        return mapOf("position" to player.currentPosition, "playing" to player.isPlaying)
    }
    fun close() {
        pending?.error("closed",null,null)
        pending = null
        player.release()
        surface.release()
        entry.release()
        source.close()
    }
}

// PdfRenderer needs a seekable descriptor. Unlink the empty file first.
internal fun vaultPage(ctx: Context, data: ByteArray, page: Int): Map<String,Any> {
    val temp = File.createTempFile("page",null,ctx.cacheDir)
    try {
        ParcelFileDescriptor.open(temp, ParcelFileDescriptor.MODE_READ_WRITE).use { fd ->
            check(temp.delete())
            ParcelFileDescriptor.AutoCloseOutputStream(ParcelFileDescriptor.dup(fd.fileDescriptor)).use { it.write(data) }
            PdfRenderer(ParcelFileDescriptor.dup(fd.fileDescriptor)).use { pdf ->
                require(page in 0 until pdf.pageCount)
                pdf.openPage(page).use { p ->
                    require(p.width > 0 && p.height > 0)
                    val scale = 1800.0 / maxOf(p.width,p.height)
                    val bitmap = Bitmap.createBitmap(maxOf(1,(p.width*scale).toInt()),
                        maxOf(1,(p.height*scale).toInt()),Bitmap.Config.ARGB_8888)
                    try {
                        bitmap.eraseColor(Color.WHITE)
                        p.render(bitmap,null,null,PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        val out = ByteArrayOutputStream()
                        check(bitmap.compress(Bitmap.CompressFormat.PNG,100,out))
                        return mapOf("pages" to pdf.pageCount, "data" to out.toByteArray())
                    } finally { bitmap.recycle() }
                }
            }
        }
    } finally { temp.delete(); data.fill(0) }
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
