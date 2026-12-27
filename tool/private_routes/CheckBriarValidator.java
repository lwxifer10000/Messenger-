package org.briarproject.briar.messaging;

import io.github.nahida4479.ripplo.bridge.BrambleChat;
import org.briarproject.bramble.api.sync.*;
import org.briarproject.bramble.api.system.Clock;
import org.briarproject.bramble.data.CheckBriarWire;
import org.briarproject.bramble.record.*;
import org.briarproject.bramble.sync.*;
import org.briarproject.briar.api.attachment.MediaConstants;
import java.io.*;
import java.util.Arrays;
import java.util.List;
import org.briarproject.briar.api.attachment.AttachmentHeader;
import org.briarproject.briar.privategroup.CheckBriarGroup;
import static org.briarproject.briar.api.autodelete.AutoDeleteConstants.NO_AUTO_DELETE_TIMER;

/** Exercise the official Briar private-message validator against actual outbound BSP. */
public class CheckBriarValidator {
    public static void run() throws Exception {
        var validator = new PrivateMessageValidator(CheckBriarWire.readerFactory(),
            CheckBriarWire.metadataEncoder(), new Clock() {
                public long currentTimeMillis() { return System.currentTimeMillis(); }
                public void sleep(long ms) throws InterruptedException { Thread.sleep(ms); }
            });
        var factory = new MessageFactoryImpl();
        var group = new Group(new GroupId(new byte[32]), new ClientId(BrambleChat.CLIENT), 0, new byte[0]);
        var input = new ByteArrayOutputStream();
        var writer = new SyncRecordWriterImpl(factory, new RecordWriterImpl(input));
        writer.writeVersions(new Versions(SyncConstants.SUPPORTED_VERSIONS));
        writer.flush();
        var output = new ByteArrayOutputStream();
        byte[] versionId = new byte[32];
        versionId[0] = 1;
        var chat = new BrambleChat(new ByteArrayInputStream(input.toByteArray()), output,
            "fixture", new GroupId(versionId), group.getId(), true);
        chat.restoreNegotiation(3, false, 1, (a,b,c,d) -> kotlin.Unit.INSTANCE);
        chat.start();
        long t = System.currentTimeMillis();
        chat.submit("Salut, țară!", t);
        chat.submitRich("Timer", t+1, 60000L, "", null);
        byte[] image = new byte[MediaConstants.MAX_IMAGE_SIZE];
        Arrays.fill(image, (byte) 7);
        chat.submitRich("", t+2, 3600000L, "image/jpeg", image);
        var reader = new SyncRecordReaderImpl(factory,
            new RecordReaderImpl(new ByteArrayInputStream(output.toByteArray())));
        reader.readVersions();
        var announcement = reader.readMessage();
        CheckBriarWire.checkInvitationVersion(announcement.getBody());
        org.briarproject.bramble.versioning.CheckBriarVersions.run(announcement);
        for (int i=0; i<4; i++) {
            var message = reader.readMessage();
            if (!message.getGroupId().equals(group.getId())) throw new AssertionError("group");
            var meta = validator.validateMessage(message, group).getMetadata();
            if (meta.containsKey(MessagingConstants.MSG_KEY_AUTO_DELETE_TIMER) != (i==1 || i==3)
                    || meta.containsKey(MediaConstants.MSG_KEY_DESCRIPTOR_LENGTH) != (i==2))
                throw new AssertionError("unexpected upstream metadata at " + i);
        }
        if (!reader.eof()) throw new AssertionError("extra outgoing record");
        // Generate the incoming records with the same factory used by Briar.
        var official = new PrivateMessageFactoryImpl(new CheckBriarGroup());
        var id = group.getId();
        var legacy = official.createLegacyPrivateMessage(id, t, "Bună 👋").getMessage();
        var plain = official.createPrivateMessage(id, t+1, "Salut", List.of()).getMessage();
        var untimed = official.createPrivateMessage(id, t+2, "Fără timer", List.of(),
                NO_AUTO_DELETE_TIMER).getMessage();
        var part = factory.createMessage(id, t+3, CheckBriarWire.photoPart(image));
        var photo = official.createPrivateMessage(id, t+3, null,
                List.of(new AttachmentHeader(id, part.getId(), "image/jpeg")), 60000L).getMessage();
        input.reset();
        writer = new SyncRecordWriterImpl(factory, new RecordWriterImpl(input));
        writer.writeVersions(new Versions(SyncConstants.SUPPORTED_VERSIONS));
        for (var message : List.of(legacy, plain, untimed, photo, part)) {
            validator.validateMessage(message, group);
            writer.writeMessage(message);
        }
        writer.flush();
        var inbound = new BrambleChat(new ByteArrayInputStream(input.toByteArray()),
                new ByteArrayOutputStream(), "fixture", new GroupId(versionId), id, true);
        inbound.start();
        var delivered = new java.util.ArrayList<MessageId>();
        while (inbound.next((mid, body) -> {
            int index = delivered.size();
            if (!body.getText().equals(List.of("Bună 👋", "Salut", "Fără timer", "").get(index))
                    || body.getTimer() != (index == 3 ? 60000L : 0L))
                throw new AssertionError("incorrect private message");
            if (index == 3 && !Arrays.equals(image, body.getParts().get(part.getId()).getData()))
                throw new AssertionError("incorrect image");
            delivered.add(mid);
            return kotlin.Unit.INSTANCE;
        })) { }
        if (!delivered.equals(List.of(legacy.getId(), plain.getId(), untimed.getId(), photo.getId())))
            throw new AssertionError("inbound delivery");
        System.out.println("PASS official PrivateMessageFactoryImpl to Messenger, legacy, modern, timer and image");
        var malformed = factory.createMessage(group.getId(), t, new byte[]{0});
        try {
            validator.validateMessage(malformed, group);
            throw new AssertionError("invalid input accepted");
        } catch (InvalidMessageException expected) { }
        System.out.println("PASS official Briar PrivateMessageValidator: text, timer, attachment, header, invalid input");
    }
}
