package io.github.nahida4479.ripplo.data
import org.junit.*
import org.junit.Assert.*
import org.junit.rules.TemporaryFolder
class LeaseRecoveryTest {
 @get:Rule val folder=TemporaryFolder()
 @Test fun delayedRecoveryIsTargetedBoundedAndDurable() {
  val file = folder.newFile()
  val q = Inbox(file)
  val payload = ByteArray(80) { it.toByte() }
  val first = q.storeLeased(payload)!!.receipt!!
  val other = q.storeLeased(ByteArray(80))!!.receipt!!
  assertNull(q.retryReleased(first))
  assertTrue(q.release(first))
  assertNull(q.retryReleased("missing"))
  assertArrayEquals(payload, q.retryReleased(first)!!.packet)
  assertNull(q.retryReleased(first))
  assertTrue(q.confirm(other))
  assertTrue(q.release(first))
  assertNull(q.retryReleased(first))
  val restarted = Inbox(file)
  assertEquals(first, restarted.drain().single().receipt)
  assertTrue(restarted.confirm(first))
  assertNull(restarted.retryReleased(first))
  assertTrue(Inbox(file).drain().isEmpty())
 }

 @Test fun delayedRetryTracksCompactionAndLosesToForegroundDrain() {
  val q = Inbox(folder.newFile())
  assertTrue(q.addOpened(ByteArray(80), "oldCall"))
  val payload = ByteArray(100) { 42 }
  val token = q.storeLeased(payload)!!.receipt!!
  assertTrue(q.release(token))
  q.removeCall("oldCall")
  assertArrayEquals(payload, q.retryReleased(token)!!.packet)
  assertTrue(q.confirm(token))
  val second = q.storeLeased(payload)!!.receipt!!
  assertTrue(q.release(second))
  assertEquals(second, q.drain().single().receipt)
  assertNull(q.retryReleased(second))
  assertTrue(q.confirm(second))
 }

 @Test fun largeJournalDrainsInOrderWithBoundedMemory() {
  val file = folder.newFile()
  val source = Inbox(file)
  val ids = List(560) { n ->
   source.storeLeased(ByteArray(60000) { n.toByte() })!!.receipt!!
  }
  val reader = Inbox(file)
  var total = 0
  do {
   val rows = reader.drain()
   assertTrue(rows.isNotEmpty())
   assertTrue(rows.sumOf { it.packet.size } <= 1048576)
   assertTrue(reader.drain().isEmpty())
   for (row in rows) {
    assertEquals(ids[total], row.receipt)
    assertEquals(total.toByte(), row.packet.first())
    assertTrue(reader.confirm(row.receipt!!))
    total++
   }
  } while (reader.needsDrain())
  assertEquals(ids.size, total)
  assertTrue(Inbox(file).drain().isEmpty())
 }

 @Test fun alternateStagingRestoresLegacyPrefixAndCapacity() {
  val file = folder.newFile()
  val q = Inbox(file)
  val blocker = java.io.File(file.path + ".tmp")
  assertTrue(blocker.mkdir())
  assertTrue(java.io.File(blocker, "keep").createNewFile())
  assertTrue(q.add(ByteArray(80), "legacy"))
  val t = q.storeLeased(ByteArray(80))!!.receipt!!
  assertTrue(q.release(t))
  assertTrue(q.drain().isEmpty())
  assertTrue(q.needsDrain())
  val batch = q.drain()
  assertEquals("legacy", batch.first().from)
  assertEquals(t, batch.last().receipt)
  repeat(256) { assertTrue(q.confirm(q.storeLeased(ByteArray(80))!!.receipt!!)) }
  assertTrue(q.hasRoom())
  assertTrue(q.confirm(t))
  assertTrue(Inbox(file).drain().isEmpty())
 }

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
