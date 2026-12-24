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

 @Test fun releasedPageDoesNotStarveFollowingRecords() {
  val file = folder.newFile()
  val q = Inbox(file)
  val ids = List(40) { q.storeLeased(ByteArray(60000))!!.receipt!! }
  val first = q.drain(true)
  assertEquals(17, first.size)
  assertNull(q.drainDelay())
  first.forEach { assertTrue(q.release(it.receipt!!)) }
  assertEquals(40L, q.drainDelay())
  val second = q.drain()
  assertEquals(ids.drop(17).take(17), second.map { it.receipt })
  second.forEach { assertTrue(q.confirm(it.receipt!!)) }
  val last = q.drain()
  assertEquals(ids.drop(34), last.map { it.receipt })
  last.forEach { assertTrue(q.confirm(it.receipt!!)) }
  assertTrue(q.drain().isEmpty())
  assertEquals(ids.first(), q.retryReleased(ids.first())!!.receipt)
  assertTrue(q.confirm(ids.first()))
  assertEquals(ids.drop(1).take(16), Inbox(file).drain().map { it.receipt })
 }

 @Test fun activeLeaseBeforeLegacyDoesNotBlockAlternateStaging() {
  val file = folder.newFile()
  val q = Inbox(file)
  val first = q.storeLeased(ByteArray(80))!!.receipt!!
  assertTrue(q.add(ByteArray(80), "legacy"))
  val t = q.storeLeased(ByteArray(80))!!.receipt!!
  assertTrue(q.release(t))
  val blocker = java.io.File(file.path + ".tmp")
  assertTrue(blocker.mkdir())
  assertTrue(java.io.File(blocker, "keep").createNewFile())
  assertTrue(q.drain().isEmpty())
  assertEquals(1500L, q.drainDelay())
  val rows = q.drain()
  assertEquals(2, rows.size)
  assertEquals("legacy", rows.first().from)
  assertEquals(t, rows.last().receipt)
  assertTrue(q.confirm(first))
  assertTrue(q.confirm(t))
  assertNull(q.drainDelay())
  assertTrue(Inbox(file).drain().isEmpty())
 }

 @Test fun screenLockBetweenPagesContinuesOnlyRetainedMessages() {
  val file = folder.newFile()
  val q = Inbox(file)
  val ids = List(40) { q.storeLeased(ByteArray(60000))!!.receipt!! }
  assertTrue(q.add(ByteArray(80), "legacy"))
  val after = q.storeLeased(ByteArray(80))!!.receipt!!
  assertTrue(q.release(after))
  val seen = mutableListOf<String>()
  var batch = q.drain(restart = true)
  assertEquals(17, batch.size)
  while (batch.isNotEmpty()) {
   for (row in batch) {
    val receipt = requireNotNull(row.receipt)
    seen.add(receipt)
    assertTrue(q.confirm(receipt))
   }
   batch = q.drain(retainedOnly = true)
  }
  assertEquals(ids, seen)
  assertNull(q.drainDelay())
  val foreground = Inbox(file).drain()
  assertEquals(2, foreground.size)
  assertEquals("legacy", foreground.first().from)
  assertEquals(after, foreground.last().receipt)
 }

 @Test fun pausedDrainCannotResetLeasesOrTakeCallRecords() {
  val q = Inbox(folder.newFile())
  val id = q.storeLeased(ByteArray(80))!!.receipt!!
  assertTrue(q.addOpened(ByteArray(80), "call"))
  assertTrue(q.drain(retainedOnly = true).isEmpty())
  assertTrue(q.confirm(id))
  assertTrue(q.drain(retainedOnly = true).isEmpty())
  assertNull(q.drainDelay())
  assertEquals("~call", q.drain().single().from)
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

 @Test fun failedOpenYieldsToOtherPagesAndRetriesOnce() {
  val file = folder.newFile()
  val q = Inbox(file)
  val ids = List(40) { q.storeLeased(ByteArray(60000))!!.receipt!! }
  val first = q.drain(restart = true)
  assertEquals(17, first.size)
  for (row in first) assertTrue(q.deferOpen(row.receipt!!))
  assertEquals(40L, q.drainDelay())
  val seen = mutableListOf<String>()
  while (q.needsDrain()) {
   for (row in q.drain(retainedOnly = true)) {
    val id = requireNotNull(row.receipt)
    seen.add(id)
    assertTrue(q.confirm(id))
   }
  }
  assertEquals(ids.drop(17), seen)
  assertNotNull(q.retryReleased(ids.first()))
  assertFalse(q.deferOpen(ids.first()))
  assertNull(q.retryReleased(ids.first()))
  assertEquals(ids.take(17), Inbox(file).drain().map { it.receipt })
 }

 @Test fun transientKeyFailureWithoutAnotherPage() {
  val q = Inbox(folder.newFile())
  val token = q.storeLeased(ByteArray(80))!!.receipt!!
  assertTrue(q.deferOpen(token))
  assertTrue(q.drain().isEmpty())
  assertEquals(token, q.retryReleased(token)?.receipt)
  assertTrue(q.confirm(token))
  assertTrue(q.drain().isEmpty())
 }

 @Test fun pausedMessagesPassCallWithoutConsumingIt() {
  val q = Inbox(folder.newFile())
  assertTrue(q.addOpened(ByteArray(80), "call"))
  val ids = List(20) { q.storeLeased(ByteArray(80))!!.receipt!! }
  ids.forEach { assertTrue(q.release(it)) }
  assertEquals(ids, q.drain(retainedOnly = true).map { it.receipt })
  ids.forEach { assertTrue(q.confirm(it)) }
  assertEquals("~call", q.drain().single().from)
 }
}
