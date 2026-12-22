package io.github.nahida4479.ripplo.bridge

import java.io.InputStream
import java.io.OutputStream
import org.briarproject.bramble.api.sync.*
import org.briarproject.bramble.api.crypto.SecretKey
import org.briarproject.bramble.api.transport.TransportConstants
import org.briarproject.bramble.crypto.*
import org.briarproject.bramble.transport.StreamReaderImpl
import org.briarproject.bramble.transport.StreamWriterImpl
import java.security.SecureRandom
import org.briarproject.bramble.record.RecordReaderImpl
import org.briarproject.bramble.record.RecordWriterImpl
import org.briarproject.bramble.sync.MessageFactoryImpl
import org.briarproject.bramble.sync.SyncRecordReaderImpl
import org.briarproject.bramble.sync.SyncRecordWriterImpl

/** One bounded BSP exchange on an already authenticated, encrypted Bramble stream.
 * The caller owns stream deadlines, contact verification and durable inbox writes.
 * A BSP ACK only acknowledges this hop. It is never a Messenger delivery receipt.
 */
internal class BrambleExchange(
    input: InputStream, output: OutputStream, private val group: GroupId,
    incoming: Direction, outgoing: Direction,
) {
    // The transport demultiplexer owns the tags. Never reuse a direction/number pair.
    class Direction(val number: Long, val key: SecretKey) {
        init { require(number >= 0) }
    }
    init { require(!incoming.key.bytes.contentEquals(outgoing.key.bytes)) }

    private val source = StreamReaderImpl(StreamDecrypterImpl(
        input, XSalsa20Poly1305AuthenticatedCipher(), incoming.number, incoming.key,
    ))
    private val sink = SecureRandom().let { rng ->
        StreamWriterImpl(StreamEncrypterImpl(
            output, XSalsa20Poly1305AuthenticatedCipher(), outgoing.number, null,
            ByteArray(TransportConstants.STREAM_HEADER_NONCE_LENGTH).also(rng::nextBytes),
            outgoing.key, SecretKey(ByteArray(SecretKey.LENGTH).also(rng::nextBytes)),
        ))
    }
    private val factory = MessageFactoryImpl()
    private val reader = SyncRecordReaderImpl(factory, RecordReaderImpl(source))
    private val writer = SyncRecordWriterImpl(factory, RecordWriterImpl(sink))

    private fun negotiate() {
        writer.writeVersions(Versions(SyncConstants.SUPPORTED_VERSIONS))
        writer.flush()
        check(reader.hasVersions() && SyncConstants.PROTOCOL_VERSION in reader.readVersions().supportedVersions)
    }

    private fun checkFrame(bytes: ByteArray) {
        require(bytes.size in 1..14000 && bytes.first() == 1.toByte())
    }

    fun offer(frame: ByteArray, sentAt: Long): MessageId {
        checkFrame(frame)
        require(sentAt > 0)
        val message = factory.createMessage(group, sentAt, frame.copyOf())
        val ids = listOf(message.id)
        negotiate()
        writer.writeOffer(Offer(ids))
        writer.flush()
        if (reader.hasRequest()) {
            check(reader.readRequest().messageIds.toList() == ids)
            writer.writeMessage(message)
            writer.flush()
        }
        check(reader.hasAck() && reader.readAck().messageIds.toList() == ids)
        return message.id
    }

    fun receive(stored: (MessageId) -> Boolean, persist: (MessageId, ByteArray) -> Boolean) {
        negotiate()
        check(reader.hasOffer())
        val id = reader.readOffer().messageIds.single()
        if (!stored(id)) {
            writer.writeRequest(Request(listOf(id)))
            writer.flush()
            check(reader.hasMessage())
            val m = reader.readMessage()
            check(m.groupId == group && m.id == id && m.timestamp > 0)
            checkFrame(m.body)
            check(persist(id, m.body))
        }
        writer.writeAck(Ack(listOf(id)))
        writer.flush()
    }
}
