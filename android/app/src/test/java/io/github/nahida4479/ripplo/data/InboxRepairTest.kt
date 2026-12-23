package io.github.nahida4479.ripplo.data
import org.junit.*
import org.junit.Assert.*
import org.junit.rules.TemporaryFolder
import java.io.RandomAccessFile
import java.io.File
class InboxRepairTest {
 @get:Rule val folder=TemporaryFolder()
 @Test fun malformedTail() {
  val f=folder.newFile()
  val q=Inbox(f)
  assertTrue(q.storeLeased(ByteArray(80))!=null)
  RandomAccessFile(f,"rw").use { it.seek(it.length());it.writeUTF("~!partial");it.writeInt(0) }
  val next=Inbox(f)
  assertTrue(next.hasRoom())
  val good=next.drain(true).single()
  assertTrue(next.confirm(good.receipt!!))
  assertNotNull(next.storeLeased(ByteArray(80)))
  val copy=folder.root.listFiles()!!.single { it.extension=="damaged" }
  RandomAccessFile(copy,"r").use { assertEquals("~!partial",it.readUTF());assertEquals(0,it.readInt()) }
 }
 @Test fun compactCannotWrite() {
  val f=folder.newFile()
  val q=Inbox(f)
  val a=q.storeLeased(ByteArray(80))!!
  val b=q.storeLeased(ByteArray(80))!!
  assertTrue(q.confirm(a.receipt!!))
  val tmp=File(f.path+".tmp")
  tmp.mkdir()
  val guard=File(tmp,"guard")
  guard.createNewFile()
  assertEquals(b.receipt,q.drain(true).single().receipt)
  assertTrue(q.drain().isEmpty())
  q.release(b.receipt!!)
  guard.delete()
  tmp.delete()
  assertEquals(b.receipt,q.drain().single().receipt)
 }
}
