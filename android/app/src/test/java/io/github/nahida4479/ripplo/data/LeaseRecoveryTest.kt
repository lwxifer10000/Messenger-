package io.github.nahida4479.ripplo.data
import org.junit.*
import org.junit.Assert.*
import org.junit.rules.TemporaryFolder
class LeaseRecoveryTest {
 @get:Rule val folder=TemporaryFolder()
 @Test fun noConsumerResponse(){
  val file=folder.newFile()
  val q=Inbox(file)
  val ids=(0 until 2000).map { q.storeLeased(ByteArray(80){1})!!.receipt }
  assertFalse(q.hasRoom())
  repeat(10){assertTrue(q.drain().isEmpty())}
  assertFalse(q.hasRoom())
  q.release(ids.first()!!)
  assertEquals(ids.first(),q.drain().single().receipt)
  val restarted=q.drain(restart=true)

  assertEquals(ids,restarted.map{it.receipt})
  assertTrue(q.confirm(restarted.first().receipt!!))
  assertTrue(q.hasRoom())
 }
}
