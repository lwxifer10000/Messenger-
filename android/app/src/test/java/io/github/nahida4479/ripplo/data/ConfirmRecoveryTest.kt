package io.github.nahida4479.ripplo.data
import org.junit.*
import org.junit.Assert.*
import org.junit.rules.TemporaryFolder
import java.io.File

class ConfirmRecoveryTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun failedMarkAfterCommit() {
        val file = folder.newFile()
        val tmp = File(folder.root, "saved")
        val q = Inbox(file)
        val token = q.storeLeased(ByteArray(80){1})!!.receipt!!
        check(file.renameTo(tmp))
        check(file.mkdir())
        assertFalse(q.confirm(token))
        check(file.delete())
        check(tmp.renameTo(file))
        assertTrue(q.drain().isEmpty())
        assertTrue(q.confirm(token))
        assertTrue(q.drain().isEmpty())
    }
}
