package io.github.nahida4479.ripplo.bridge

import java.io.ByteArrayOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import org.junit.Assert.*
import org.junit.Test

class VaultViewerTest {
    private fun archive(vararg entries: Pair<String,String>): ByteArray {
        val buf = ByteArrayOutputStream()
        ZipOutputStream(buf).use { zip ->
            for ((file, content) in entries) {
                zip.putNextEntry(ZipEntry(file))
                zip.write(content.toByteArray())
                zip.closeEntry()
            }
        }
        return buf.toByteArray()
    }

    @Test fun videoReadsBoundedRangesAndClearsMemory() {
        val data = byteArrayOf(1,2,3,4)
        val video = MemoryVideo(data)
        val buf = ByteArray(3)
        assertEquals(2,video.readAt(2,buf,1,2))
        assertArrayEquals(byteArrayOf(0,3,4),buf)
        assertEquals(-1,video.readAt(Long.MAX_VALUE,buf,0,1))
        video.close()
        assertArrayEquals(ByteArray(4),data)
    }

    @Test fun documentsExtractOnlyText() {
        val word = archive("word/document.xml" to """<w:document xmlns:w="urn:test"><w:p><w:t>Salut!</w:t></w:p></w:document>""",
            "word/vbaProject.bin" to "ignored")
        assertEquals("Salut!",VaultText.extract(word,"docx"))
        val epub = archive("c1.xhtml" to "<html><head>meta</head><body><script>hidden</script><p>Chapter</p></body></html>")
        assertEquals("Chapter",VaultText.extract(epub,"epub"))
        val sheet = archive("xl/sharedStrings.xml" to "<sst><si><t>Name</t></si></sst>",
            "xl/worksheets/sheet1.xml" to """<sheet><row><c t="s"><v>0</v></c><c><f>ignore</f><v>35</v></c></row></sheet>""")
        val text = VaultText.extract(sheet,"xlsx")
        assertTrue(text.contains("Name") && text.contains("35") && !text.contains("ignore"))
    }
    @Test fun rejectsDocumentDeclarationsAndNonXmlWorksheets() {
        val epub = archive("chapter.xhtml" to "<!DOCTYPE html><html><p>Chapter</p></html>")
        assertThrows(IllegalArgumentException::class.java) {
            VaultText.extract(epub, "epub")
        }
        val invalid = archive("xl/worksheets/sheet1Xxml" to "<sheet>Ignored</sheet>")
        assertThrows(IllegalArgumentException::class.java) {
            VaultText.extract(invalid, "xlsx")
        }
    }

    @Test fun refusesOversizedArchives() {
        assertThrows(IllegalArgumentException::class.java) {
            VaultText.extract(archive("unused" to "a".repeat(13*1024*1024)),"docx")
        }
    }
}
