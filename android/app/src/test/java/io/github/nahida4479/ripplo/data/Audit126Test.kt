package io.github.nahida4479.ripplo.data
import org.junit.*
import org.junit.Assert.*
import org.junit.rules.TemporaryFolder
import java.io.RandomAccessFile
import java.io.File
class Audit126Test {
 @get:Rule val folder=TemporaryFolder()
 @Test fun mixed(){
  val f=folder.newFile()
  val q=Inbox(f)
  val a=q.storeLeased(ByteArray(80))!!
  assertTrue(q.add(ByteArray(80),"test"))
  val tmp=File(f.path+".tmp")
  tmp.mkdir()
  File(tmp,"guard").createNewFile()
  val blocked=q.drain(true)
  assertTrue(q.drain().isEmpty())
  assertEquals(2,Inbox(f).run { File(tmp,"guard").delete();tmp.delete();drain(true).size })
  assertTrue(blocked.any{it.receipt==a.receipt})
 }
 @Test fun after128(){
  val f=folder.newFile()
  val q=Inbox(f)
  q.storeLeased(ByteArray(80))!!
  repeat(128){assertTrue(q.confirm(q.storeLeased(ByteArray(80))!!.receipt!!))}
  val tmp=File(f.path+".tmp")
  tmp.mkdir()
  File(tmp,"guard").createNewFile()
  assertTrue(q.hasRoom())
  val blocked=q.storeLeased(ByteArray(80))
  File(tmp,"guard").delete();tmp.delete()
  assertNotNull(q.storeLeased(ByteArray(80)))
  assertNotNull(blocked)
 }
 @Test fun shortTail(){
  val f=folder.newFile()
  val q=Inbox(f)
  q.storeLeased(ByteArray(80))!!
  val offset=f.length()
  q.storeLeased(ByteArray(80))!!
  q.storeLeased(ByteArray(80))!!
  RandomAccessFile(f,"rw").use {it.seek(offset);it.readUTF();it.writeInt(4096)}
  val rows=Inbox(f).drain(true)
  assertEquals(1,rows.size)
  assertEquals(offset,f.length())
  assertEquals(offset*2,folder.root.listFiles()!!.single{it.extension=="damaged"}.length())
  assertTrue(folder.root.listFiles()!!.any{it.extension=="damaged"})
 }
}
