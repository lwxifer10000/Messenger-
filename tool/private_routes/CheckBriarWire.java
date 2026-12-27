package org.briarproject.bramble.data;

import io.github.nahida4479.ripplo.bridge.*;
import java.io.*;
import java.nio.ByteBuffer;
import java.security.*;
import java.security.spec.X509EncodedKeySpec;
import java.util.*;
import org.bouncycastle.crypto.params.*;
import org.briarproject.bramble.api.data.BdfList;

/** JVM harness, compile alongside upstream BdfReaderImpl and BdfWriterImpl.
 * Uses synthetic keys only and never connects to a service. */
public class CheckBriarWire {
    public static BdfList canonicalList(byte[] raw) throws Exception {
        var reader = new BdfReaderImpl(new ByteArrayInputStream(raw),8,65535,true);
        var list = reader.readList();
        if (!reader.eof()) throw new IOException("trailing bytes");
        return list;
    }
    public static org.briarproject.bramble.api.data.MetadataEncoder metadataEncoder() {
        return new MetadataEncoderImpl(new BdfWriterFactoryImpl());
    }
    public static org.briarproject.bramble.api.data.BdfReaderFactory readerFactory() {
        return new BdfReaderFactoryImpl();
    }
    public static byte[] encode(BdfList list) throws Exception {
        var out = new ByteArrayOutputStream();
        new BdfWriterImpl(out).writeList(list);
        return out.toByteArray();
    }
    public static byte[] clients(long revision, boolean invite, boolean group) throws Exception {
        var states = BdfList.of(
            BdfList.of("org.briarproject.briar.messaging", 0, 3, true),
            BdfList.of("org.briarproject.briar.privategroup", 0, 0, group),
            BdfList.of("org.briarproject.briar.privategroup.invitation", 0, 1, invite));
        return encode(BdfList.of(states, revision));
    }

    static void group() throws Exception {
        var keys = KeyPairGenerator.getInstance("Ed25519").generateKeyPair();
        byte[] pub = keys.getPublic().getEncoded();
        var author = BdfList.of(1, "Creator", Arrays.copyOfRange(pub, pub.length-32, pub.length));
        var api = BrambleGroups.Companion;
        var hex = HexFormat.of();
        var localKey = new Ed25519PrivateKeyParameters(new SecureRandom());
        var session = new BrambleGroups(localKey,
                hex.formatHex(api.author(author)));
        var salt = new byte[32];
        var gid = api.group(BrambleGroups.CLIENT, encode(BdfList.of(author,"Friends",salt)));
        var payload = encode(BdfList.of(100,session.getInvites().getBytes(),gid.getBytes()));
        var label = "org.briarproject.briar.privategroup.invitation/INVITE".getBytes("UTF-8");
        var sig = Signature.getInstance("Ed25519");
        sig.initSign(keys.getPrivate());
        sig.update(ByteBuffer.allocate(label.length+payload.length+8)
                .putInt(label.length).put(label).putInt(payload.length).put(payload).array());
        var factory = new org.briarproject.bramble.sync.MessageFactoryImpl();
        var invite = factory.createMessage(session.getInvites(),100,
                encode(BdfList.of(0,author,"Friends",salt,"Bun venit",sig.sign(),60000L)));
        var room = hex.formatHex(gid.getBytes());
        var receivedInvite = session.receive(invite);
        if (!Long.valueOf(60000L).equals(receivedInvite.get("inviteTimer"))) throw new IOException("timer");
        if (!"Bun venit".equals(receivedInvite.get("note"))) throw new IOException("invitation text");
        if (!room.equals(session.receive(invite).get("room"))) throw new IOException("invite");
        // An offline refusal must reproduce the same LEAVE after the note expires.
        var restored = new BrambleGroups(localKey, hex.formatHex(api.author(author)));
        restored.restore(List.of(Map.of("room",room, "id",receivedInvite.get("id"),
                "time",100L, "kind","invite")));
        var decline = restored.create(room,"decline",101,"").getFirst();
        if (!Arrays.equals(decline.getBody(),encode(BdfList.of(2,gid.getBytes(),null))))
            throw new IOException("restored refusal dependency");
        var accept = session.create(room,"accept",101,"").getFirst();
        if (!Arrays.equals(accept.getBody(),encode(BdfList.of(1,gid.getBytes(),null))))
            throw new IOException("accept");
        session.receive(factory.createMessage(session.getInvites(),102,
                encode(BdfList.of(1,gid.getBytes(),invite.getId().getBytes(),60000L))));
        var join = session.create(room,"join",103,"").getFirst();
        var post = session.create(room,"post",104,"Hello").getFirst();
        for (var message : List.of(join, post)) {
            var reader = new BdfReaderImpl(new ByteArrayInputStream(message.getBody()),8,65535,true);
            var list = reader.readList();
            if (!reader.eof() || !Arrays.equals(encode(list), message.getBody()))
                throw new IOException("group canonical");
        }
        // The parent and author's previous message must be distinct here:
        // otherwise swapping the two fields would still pass this check.
        var next = session.create(room,"post",105,"Next").getFirst();
        var reply = session.create(room,"post",106,"Reply",hex.formatHex(post.getId().getBytes())).getFirst();
        org.briarproject.briar.privategroup.CheckBriarGroup.run(
                author, salt, join, post, next, reply);
        var replyReader = new BdfReaderImpl(new ByteArrayInputStream(reply.getBody()),8,65535,true);
        var answer = replyReader.readList();
        if (!replyReader.eof() || !Arrays.equals(reply.getBody(),encode(BdfList.of(
                1,answer.getList(1),post.getId().getBytes(),next.getId().getBytes(),"Reply",answer.getRaw(5)))))
            throw new IOException("reply references");
        var replyLabel = "org.briarproject.briar.privategroup/POST".getBytes("UTF-8");
        var replyPayload = encode(BdfList.of(gid.getBytes(),106,answer.getList(1),
                post.getId().getBytes(),next.getId().getBytes(),"Reply"));
        byte[] replyKey = pub.clone();
        System.arraycopy(answer.getList(1).getRaw(2),0,replyKey,replyKey.length-32,32);
        sig.initVerify(java.security.KeyFactory.getInstance("Ed25519").generatePublic(
                new java.security.spec.X509EncodedKeySpec(replyKey)));
        sig.update(ByteBuffer.allocate(replyLabel.length+replyPayload.length+8)
                .putInt(replyLabel.length).put(replyLabel).putInt(replyPayload.length).put(replyPayload).array());
        if (!sig.verify(answer.getRaw(5))) throw new IOException("reply signature");
        var leave = session.create(room,"closed",107,"").getFirst();
        if (!Arrays.equals(leave.getBody(),encode(BdfList.of(2,gid.getBytes(),accept.getId().getBytes()))))
            throw new IOException("guest leave dependency");
        var localInvite = session.create(hex.formatHex(salt),"invite",106,"Friends").getFirst();
        var reader = new BdfReaderImpl(new ByteArrayInputStream(localInvite.getBody()),8,65535,true);
        var body = reader.readList();
        var creator = body.getList(1);
        var helper = new org.briarproject.briar.privategroup.CheckBriarGroup();
        var sender = helper.parseAndValidateAuthor(creator).getId();
        var recipient = helper.parseAndValidateAuthor(author).getId();
        if (!Arrays.equals(sender.getBytes(), session.getMine()) ||
            !Arrays.equals(recipient.getBytes(), api.author(author))) throw new IOException("author ID");
        for (String client : List.of(BrambleGroups.INVITATIONS, "org.briarproject.briar.messaging")) {
            var expected = interop.GroupFactories.contact(helper, client, sender, recipient);
            if (!expected.equals(interop.GroupFactories.contact(helper, client, recipient, sender)) ||
                !expected.equals(api.contact(client, recipient.getBytes(), sender.getBytes())))
                throw new IOException("contact group ID");
            if (client.equals(BrambleGroups.INVITATIONS) && !expected.equals(session.getInvites()))
                throw new IOException("invitation channel");
        }
        System.out.println("PASS official author IDs and bidirectional private messaging and invitation channel IDs");
        var localId = api.group(BrambleGroups.CLIENT, encode(BdfList.of(creator,"Friends",salt)));
        if (!reader.eof() || !Arrays.equals(localInvite.getBody(),
                encode(BdfList.of(0,creator,"Friends",salt,null,body.getRaw(5)))))
            throw new IOException("creator invitation");
        byte[] der = pub.clone();
        System.arraycopy(creator.getRaw(2),0,der,der.length-32,32);
        sig.initVerify(java.security.KeyFactory.getInstance("Ed25519").generatePublic(
                new java.security.spec.X509EncodedKeySpec(der)));
        payload = encode(BdfList.of(106,session.getInvites().getBytes(),localId.getBytes()));
        sig.update(ByteBuffer.allocate(label.length+payload.length+8)
                .putInt(label.length).put(label).putInt(payload.length).put(payload).array());
        if (!sig.verify(body.getRaw(5))) throw new IOException("creator signature");
        session.receive(factory.createMessage(session.getInvites(),107,
                encode(BdfList.of(1,localId.getBytes(),null))));
        String localRoom = hex.formatHex(localId.getBytes());
        var shared = session.create(localRoom,"shared",108,"").getFirst();
        if (!Arrays.equals(shared.getBody(),encode(BdfList.of(1,localId.getBytes(),localInvite.getId().getBytes()))))
            throw new IOException("creator sharing dependency");
        var stop = session.create(localRoom,"closed",109,"").getFirst();
        if (!Arrays.equals(stop.getBody(),encode(BdfList.of(2,localId.getBytes(),shared.getId().getBytes()))))
            throw new IOException("creator leave dependency");
        org.briarproject.briar.privategroup.invitation.CheckBriarInvitation.run(
                localId, localInvite, shared, stop, accept, invite, decline);
        System.out.println("PASS upstream BDF invite, JDK signatures, accept, JOIN, threaded POST and LEAVE in both roles");
    }
    public static byte[] modern(String text, boolean timed) throws Exception {
        var out = new ByteArrayOutputStream();
        var body = BdfList.of(0, text, new BdfList());
        if (timed) body.add(60000L);
        new BdfWriterImpl(out).writeList(body);
        return out.toByteArray();
    }
    public static byte[] photoPart(byte[] bytes) throws Exception {
        var out = new ByteArrayOutputStream();
        new BdfWriterImpl(out).writeList(BdfList.of(1, "image/jpeg"));
        out.write(bytes);
        return out.toByteArray();
    }
    public static byte[] untimedPhoto(byte[] id) throws Exception {
        return encode(BdfList.of(0, "photo", BdfList.of(BdfList.of(id, "image/jpeg"))));
    }
    public static byte[] photoHeader(byte[]... ids) throws Exception {
        var out = new ByteArrayOutputStream();
        var refs = new BdfList();
        for (byte[] id : ids) refs.add(BdfList.of(id, "image/jpeg"));
        new BdfWriterImpl(out).writeList(BdfList.of(0, "photo", refs, 3600000L));
        return out.toByteArray();
    }
    public static void checkInvitationVersion(byte[] bytes) throws Exception {
        var reader = new BdfReaderImpl(new ByteArrayInputStream(bytes),8,65535,true);
        var body = reader.readList();
        if (!reader.eof() || body.getLong(1) <= 10) throw new IOException("stale capability revision");
        var states = body.getList(0);
        for (int i = 0; i < states.size(); i++) {
            var row = states.getList(i);
            if ("org.briarproject.briar.privategroup.invitation".equals(row.getString(0))
                    && row.getInt(1) == 0 && row.getInt(2) == 1 && row.getBoolean(3)) return;
        }
        throw new IOException("missing invitation timer capability");
    }
    public static void main(String[] args) throws Exception {
        group();
        for (long timer : new long[]{60000L, 3600000L, 86400000L, 31536000000L}) {
            byte[] body = BrambleBdf.INSTANCE.encode(0, "message", List.of(), timer);
            var reader = new BdfReaderImpl(new ByteArrayInputStream(body),8,65535,true);
            if (reader.readList().getLong(3) != timer || !reader.eof()) throw new IOException("timer");
        }
        var random = new SecureRandom();
        var local = new X25519PrivateKeyParameters(random);
        var other = new X25519PrivateKeyParameters(random);
        var handshake = new BrambleHandshake(local, other.generatePublicKey().getEncoded());
        var master = new byte[32];
        random.nextBytes(master);
        for (boolean alice : new boolean[]{true,false}) {
            var key = new Ed25519PrivateKeyParameters(random);
            var exchange = new BrambleContact(handshake, master, alice, key, null);
            byte[] raw = exchange.payload(System.currentTimeMillis());
            var in = new BdfReaderImpl(new ByteArrayInputStream(raw),8,65535,true);
            var record = in.readList();
            var out = new ByteArrayOutputStream();
            new BdfWriterImpl(out).writeList(record);
            if (!in.eof() || !Arrays.equals(raw,out.toByteArray())) throw new IOException("BDF disagreement");
            var prefix = HexFormat.of().parseHex("302a300506032b6570032100");
            var encoded = ByteBuffer.allocate(prefix.length+32).put(prefix).put(record.getList(0).getRaw(2));
            var pub = KeyFactory.getInstance("Ed25519").generatePublic(new X509EncodedKeySpec(encoded.array()));
            var check = Signature.getInstance("Ed25519");
            check.initVerify(pub);
            var digest = new org.bouncycastle.crypto.digests.Blake2bDigest(master,32,null,null);
            var label = ("org.briarproject.bramble.contact/"+(alice?"ALICE":"BOB")+"_NONCE").getBytes("UTF-8");
            var input = ByteBuffer.allocate(9+label.length).putInt(label.length).put(label).putInt(1).put((byte)1).array();
            digest.update(input,0,input.length);
            byte[] nonce = new byte[32];
            digest.doFinal(nonce,0);
            var sign = "org.briarproject.briar.contact/EXCHANGE".getBytes("UTF-8");
            check.update(ByteBuffer.allocate(sign.length+40).putInt(sign.length).put(sign).putInt(32).put(nonce).array());
            if (!check.verify(record.getRaw(2))) throw new SignatureException("Briar binding");
        }
        var reversed = new java.util.LinkedHashMap<String,String>();
        reversed.put("z", "last");
        reversed.put("a", "first");
        var canonical = BrambleBdf.INSTANCE.encode(reversed);
        var strict = new BdfReaderImpl(new ByteArrayInputStream(canonical),8,65535,true);
        if (!strict.readList().getDictionary(0).getString("a").equals("first") || !strict.eof())
            throw new IOException("noncanonical properties");
        System.out.println("PASS official canonical BDF reader for unordered transport properties");
        for (String text : List.of("Bună 👋","a".repeat(127),"b".repeat(128),"c".repeat(30720))) {
            var out = new ByteArrayOutputStream();
            new BdfWriterImpl(out).writeList(BdfList.of(text));
            if (!text.equals(BrambleChat.Companion.text(out.toByteArray()))) throw new IOException("text");
        }
        System.out.println("PASS canonical Briar BDF, JDK Ed25519 both roles, four text fixtures");
    }
}
