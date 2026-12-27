package interop;

import io.github.nahida4479.ripplo.bridge.BrambleChat;
import java.io.*;
import io.github.nahida4479.ripplo.bridge.BrambleContactRecords;
import org.briarproject.bramble.api.record.Record;
import java.security.SecureRandom;
import org.briarproject.bramble.api.crypto.SecretKey;
import static org.briarproject.bramble.api.transport.TransportConstants.*;
import org.briarproject.bramble.data.CheckBriarWire;
import java.util.*;
import org.briarproject.bramble.api.sync.*;
import org.briarproject.bramble.sync.MessageFactoryImpl;

/** Compile with upstream SyncRecordReaderImpl and SyncRecordWriterImpl in
 * package interop, so Messenger uses its own distinct codec on the other end. */
public final class CheckBriarSync {
    private static byte[] random(int size) {
        byte[] bytes = new byte[size];
        new SecureRandom().nextBytes(bytes);
        return bytes;
    }

    // Use independent upstream classes at one end. This covers transport
    // framing after key agreement, including the final frame and stream tag.
    private static InputStream transport(byte[] records, boolean fromBriar) throws IOException {
        var wire = new ByteArrayOutputStream();
        var header = new SecretKey(random(SecretKey.LENGTH));
        var frame = new SecretKey(random(SecretKey.LENGTH));
        var nonce = random(STREAM_HEADER_NONCE_LENGTH);
        var tag = random(TAG_LENGTH);
        long number = 27;
        try (OutputStream out = fromBriar
                ? new StreamWriterImpl(new StreamEncrypterImpl(wire,
                    new XSalsa20Poly1305AuthenticatedCipher(), number, tag, nonce, header, frame))
                : new org.briarproject.bramble.transport.StreamWriterImpl(
                    new org.briarproject.bramble.crypto.StreamEncrypterImpl(wire,
                    new org.briarproject.bramble.crypto.XSalsa20Poly1305AuthenticatedCipher(),
                    number, tag, nonce, header, frame))) {
            out.write(records, 0, 7);
            out.flush();
            // An idle flush must produce an encrypted frame, but no bytes
            // may appear inside the partially delivered record at the peer.
            int before = wire.size();
            out.flush();
            if (wire.size() <= before) throw new IOException("missing keepalive frame");
            out.write(records, 7, records.length - 7);
        }
        var input = new ByteArrayInputStream(wire.toByteArray());
        if (!Arrays.equals(input.readNBytes(TAG_LENGTH), tag)) throw new IOException("stream tag");
        try (InputStream in = fromBriar
                ? new org.briarproject.bramble.transport.StreamReaderImpl(
                    new org.briarproject.bramble.crypto.StreamDecrypterImpl(input,
                    new org.briarproject.bramble.crypto.XSalsa20Poly1305AuthenticatedCipher(),
                    number, header))
                : new StreamReaderImpl(new StreamDecrypterImpl(input,
                    new XSalsa20Poly1305AuthenticatedCipher(), number, header))) {
            byte[] decoded = in.readAllBytes();
            if (!Arrays.equals(decoded, records) || input.available() != 0)
                throw new IOException("incomplete stream");
            return new ByteArrayInputStream(decoded);
        }
    }

    private static void capabilities() throws Exception {
        var factory = new MessageFactoryImpl();
        var input = new ByteArrayOutputStream();
        var writer = new SyncRecordWriterImpl(factory, new RecordWriterImpl(input));
        var versions = new GroupId(random(32));
        var messages = new GroupId(random(32));
        writer.writeVersions(new Versions(SyncConstants.SUPPORTED_VERSIONS));
        var early = factory.createMessage(messages, 97, CheckBriarWire.modern("retry", false));
        writer.writeMessage(early);
        writer.writeMessage(factory.createMessage(versions, 98, new byte[]{96, 96}));
        writer.writeMessage(factory.createMessage(versions, 99, CheckBriarWire.clients(-1, true, true)));
        long[] revisions = {0, 1, 2, 1, 3};
        boolean[] allowed = {false, false, true, true, false};
        for (int i = 0; i < revisions.length; i++) {
            writer.writeMessage(factory.createMessage(versions, 100+i,
                CheckBriarWire.clients(revisions[i], i != 0 && i != 3, i != 1 && i != 4)));
        }
        writer.writeMessage(early);
        writer.flush();
        var replies = new ByteArrayOutputStream();
        var chat = new BrambleChat(transport(input.toByteArray(), true),
            replies, "fixture", versions, messages, false);
        chat.start();
        int before = replies.size();
        if (!chat.next((id, body) -> {throw new AssertionError("premature delivery");})
                || replies.size() != before || chat.getReady()) throw new AssertionError("premature ACK");
        for (int i = 0; i < 2; i++) {
            if (!chat.next((id, body) -> {throw new AssertionError("Unexpected text");})
                    || !chat.getUnsupported() || chat.getReady() || chat.getPrivateGroups()
                    || replies.size() != before) throw new AssertionError("invalid version ACK");
        }
        for (int i = 0; i < revisions.length; i++) {
            if (!chat.next((id, body) -> {throw new AssertionError("Unexpected text");})
                || !chat.getReady() || chat.getPrivateGroups() != allowed[i]
                || chat.getGroupFiles()) throw new AssertionError("capability update " + i);
            chat.submit("private", 500+i);
        }
        var retried = new ArrayList<MessageId>();
        if (!chat.next((id, body) -> {
            if (!body.getText().equals("retry")) throw new AssertionError("retry text");
            retried.add(id);
            return kotlin.Unit.INSTANCE;
        }) || !retried.equals(List.of(early.getId()))) throw new AssertionError("retry lost");
        System.out.println("PASS private history retried after version negotiation, no premature ACK");
        System.out.println("PASS malformed capability records skipped without ACK before valid negotiation");
        System.out.println("PASS independent group and invitation support, stale revision, private messages");
    }

    private static void contactExtensions() throws Exception {
        byte[] payload = {9, 8, 7};
        for (String pattern : List.of("i", "eie", "eeeeeeeeieeeeeeee", "", "e", "ii",
                "vi", "iv", "eeeeeeeeieeeeeeeee", "it")) {
            var out = new ByteArrayOutputStream();
            var writer = new RecordWriterImpl(out);
            for (char c : pattern.toCharArray()) {
                writer.writeRecord(new Record((byte)(c == 'v' ? 2 : 1),
                    (byte)(c == 'i' ? 0 : 7), c == 'i' ? payload : new byte[]{1}));
            }
            writer.flush();
            byte[] raw = out.toByteArray();
            if (pattern.endsWith("t")) raw = Arrays.copyOf(raw, raw.length - 1);
            var records = new BrambleContactRecords(new ByteArrayInputStream(raw));
            boolean valid = false;
            try {
                if (!Arrays.equals(records.info(), payload)) throw new AssertionError("contact info");
                records.finish();
                valid = true;
            } catch (org.briarproject.bramble.api.FormatException | EOFException expected) {
                // Incompatible version, missing, duplicate, excessive or truncated record.
            }
            if (valid != List.of("i", "eie", "eeeeeeeeieeeeeeee").contains(pattern))
                throw new AssertionError("contact extension " + pattern);
        }
        System.out.println("PASS upstream contact record extensions, version and framing checks");
    }

    public static void main(String[] args) throws Exception {
        contactExtensions();
        org.briarproject.briar.messaging.CheckBriarValidator.run();
        capabilities();
        var ids = new ArrayList<MessageId>();
        for (int i = 0; i < SyncConstants.MAX_MESSAGE_IDS; i++) {
            byte[] raw = new byte[32];
            raw[0] = (byte)i;
            raw[1] = (byte)(i >> 8);
            ids.add(new MessageId(raw));
        }
        var factory = new MessageFactoryImpl();
        var input = new ByteArrayOutputStream();
        var output = new ByteArrayOutputStream();
        var sender = new SyncRecordWriterImpl(factory, new RecordWriterImpl(input));
        sender.writeVersions(new Versions(SyncConstants.SUPPORTED_VERSIONS));
        sender.writeOffer(new Offer(ids));
        var group = new GroupId(ids.get(1).getBytes());
        sender.writeMessage(factory.createMessage(group, 123, CheckBriarWire.modern("expire", true)));
        sender.writeMessage(factory.createMessage(group, 124, CheckBriarWire.modern("salut", false)));
        byte[] binary = new byte[SyncConstants.MAX_MESSAGE_BODY_LENGTH - CheckBriarWire.photoPart(new byte[0]).length];
        new Random(715).nextBytes(binary);
        var part = factory.createMessage(group, 125, CheckBriarWire.photoPart(binary));
        var photo = factory.createMessage(group, 125, CheckBriarWire.photoHeader(part.getId().getBytes()));
        var second = factory.createMessage(group, 126, CheckBriarWire.photoPart(new byte[]{1,2}));
        var album = factory.createMessage(group, 127,
                CheckBriarWire.photoHeader(part.getId().getBytes(), second.getId().getBytes()));
        var media = new io.github.nahida4479.ripplo.bridge.BrambleMedia();
        if (!media.receive(photo).isEmpty() || !media.receive(album).isEmpty()
                || !media.receive(part).containsKey(photo.getId())
                || !media.receive(second).containsKey(album.getId()))
            throw new AssertionError("shared photo lost before album completion");
        System.out.println("PASS shared part in two pending Briar messages");
        var late = new io.github.nahida4479.ripplo.bridge.BrambleMedia();
        var plain = factory.createMessage(group, 128, CheckBriarWire.untimedPhoto(part.getId().getBytes()));
        if (!late.receive(part).isEmpty() || !late.receive(plain).containsKey(plain.getId())
                || !late.receive(second).isEmpty() || !late.receive(album).containsKey(album.getId()))
            throw new AssertionError("late album lost a previously delivered part");
        System.out.println("PASS upstream BDF album after earlier standalone photo");
        sender.writeMessage(factory.createMessage(group, System.currentTimeMillis()+90000000L,
            CheckBriarWire.modern("future", false)));
        sender.writeMessage(photo);
        sender.writeMessage(part);
        sender.flush();
        var chat = new BrambleChat(transport(input.toByteArray(), true),
            output, "fixture", new GroupId(new byte[32]), new GroupId(ids.get(1).getBytes()), true);
        chat.remember(List.of(HexFormat.of().formatHex(ids.get(0).getBytes())));
        chat.start();
        chat.next((id, text) -> { throw new AssertionError("Unexpected text"); });
        var texts = new ArrayList<String>();
        for (int i=0; i<2; i++) chat.next((id, text) -> {
            texts.add(text.getText() + "/" + text.getTimer());
            return kotlin.Unit.INSTANCE;
        });
        if (chat.getUnsupported() || !texts.equals(List.of("expire/60000", "salut/0"))) throw new AssertionError("mixed history");
        if (!chat.next((id, body) -> { throw new AssertionError("future delivery"); })
                || !chat.getUnsupported()) throw new AssertionError("future record closed stream");
        chat.next((id, body) -> { throw new AssertionError("Premature delivery"); });
        if (!chat.next((id, body) -> {
            var received = body.getParts().get(part.getId());
            if (body.getTimer()!=3600000L || !body.getText().equals("photo") ||
                received==null || !Arrays.equals(received.getData(), binary)) throw new AssertionError("photo");
            texts.add(body.getText());
            return kotlin.Unit.INSTANCE;
        }) || texts.size()!=3) throw new AssertionError("Incomplete photo");
        var receiver = new SyncRecordReaderImpl(factory,
            new RecordReaderImpl(transport(output.toByteArray(), false)));
        if (!receiver.hasVersions()) throw new AssertionError("versions");
        receiver.readVersions();
        if (!receiver.hasMessage()) throw new AssertionError("announcement");
        receiver.readMessage();
        if (!receiver.hasAck() || !List.copyOf(receiver.readAck().getMessageIds()).equals(ids.subList(0,1)))
            throw new AssertionError("ack");
        if (!receiver.hasRequest() || !List.copyOf(receiver.readRequest().getMessageIds()).equals(ids.subList(1,ids.size())))
            throw new AssertionError("request");
        if (!receiver.eof()) throw new AssertionError("extra records");
        // A crash between saving the photo and delivering its ACKs.
        input.reset();
        output.reset();
        sender = new SyncRecordWriterImpl(factory, new RecordWriterImpl(input));
        sender.writeVersions(new Versions(SyncConstants.SUPPORTED_VERSIONS));
        // A stored record in a different BSP group must receive the same
        // acknowledgement whether it is offered or retransmitted directly.
        byte[] otherId = new byte[32];
        otherId[31] = 77;
        var other = factory.createMessage(new GroupId(otherId), 129, new byte[]{1,2,3});
        var stored = List.of(part.getId(), photo.getId(), other.getId());
        sender.writeOffer(new Offer(List.of(part.getId(), photo.getId(), other.getId(), ids.get(2))));
        sender.writeMessage(part);
        sender.writeMessage(photo);
        sender.writeMessage(other);
        sender.flush();
        var resumed = new BrambleChat(transport(input.toByteArray(), true),
            output, "fixture", new GroupId(new byte[32]), group, true);
        resumed.remember(stored.stream().map(id -> HexFormat.of().formatHex(id.getBytes())).toList());
        resumed.start();
        for (int i=0; i<4; i++)
            if (!resumed.next((id, body) -> { throw new AssertionError("duplicate photo"); }))
                throw new AssertionError("truncated retry");
        receiver = new SyncRecordReaderImpl(factory,
            new RecordReaderImpl(transport(output.toByteArray(), false)));
        receiver.readVersions();
        receiver.readMessage();
        if (!receiver.hasAck() || !List.copyOf(receiver.readAck().getMessageIds()).equals(stored))
            throw new AssertionError("missing durable ACKs");
        if (!receiver.hasRequest() || !List.copyOf(receiver.readRequest().getMessageIds()).equals(List.of(ids.get(2))))
            throw new AssertionError("wrong retry request");
        for (var id : stored)
            if (!receiver.hasAck() || !List.copyOf(receiver.readAck().getMessageIds()).equals(List.of(id)))
                throw new AssertionError("missing direct ACK");
        if (!receiver.eof()) throw new AssertionError("extra retry records");
        System.out.println("PASS lost photo and cross-group ACKs, mixed offer and direct retries");
        System.out.println("PASS bidirectional upstream Bramble streams, records, BSP offer, one ACK, " + (ids.size()-1) + " requested, timed media joined");
    }
}
