package interop;

import io.github.nahida4479.ripplo.bridge.BrambleChat;
import java.io.*;
import org.briarproject.bramble.data.CheckBriarWire;
import java.util.*;
import org.briarproject.bramble.api.sync.*;
import org.briarproject.bramble.record.RecordReaderImpl;
import org.briarproject.bramble.record.RecordWriterImpl;
import org.briarproject.bramble.sync.MessageFactoryImpl;

/** Compile with upstream SyncRecordReaderImpl and SyncRecordWriterImpl in
 * package interop, so Messenger uses its own distinct codec on the other end. */
public final class CheckBriarSync {
    public static void main(String[] args) throws Exception {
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
        byte[] binary = new byte[32668];
        new Random(715).nextBytes(binary);
        var part = factory.createMessage(group, 125, CheckBriarWire.photoPart(binary));
        sender.writeMessage(factory.createMessage(group, 125, CheckBriarWire.photoHeader(part.getId().getBytes())));
        sender.writeMessage(part);
        sender.flush();
        var chat = new BrambleChat(new ByteArrayInputStream(input.toByteArray()),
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
        chat.next((id, body) -> { throw new AssertionError("Premature delivery"); });
        if (!chat.next((id, body) -> {
            var received = body.getParts().get(part.getId());
            if (body.getTimer()!=3600000L || !body.getText().equals("photo") ||
                received==null || !Arrays.equals(received.getData(), binary)) throw new AssertionError("photo");
            texts.add(body.getText());
            return kotlin.Unit.INSTANCE;
        }) || texts.size()!=3) throw new AssertionError("Incomplete photo");
        var receiver = new SyncRecordReaderImpl(factory,
            new RecordReaderImpl(new ByteArrayInputStream(output.toByteArray())));
        if (!receiver.hasVersions()) throw new AssertionError("versions");
        receiver.readVersions();
        if (!receiver.hasMessage()) throw new AssertionError("announcement");
        receiver.readMessage();
        if (!receiver.hasAck() || !List.copyOf(receiver.readAck().getMessageIds()).equals(ids.subList(0,1)))
            throw new AssertionError("ack");
        if (!receiver.hasRequest() || !List.copyOf(receiver.readRequest().getMessageIds()).equals(ids.subList(1,ids.size())))
            throw new AssertionError("request");
        if (!receiver.eof()) throw new AssertionError("extra records");
        System.out.println("PASS upstream BSP offer, one ACK, " + (ids.size()-1) + " requested, timed media joined");
    }
}
