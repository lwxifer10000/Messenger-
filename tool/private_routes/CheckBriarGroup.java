package org.briarproject.briar.privategroup;

import io.github.nahida4479.ripplo.bridge.BrambleGroups;
import org.briarproject.bramble.api.FormatException;
import org.briarproject.bramble.api.client.ClientHelper;
import org.briarproject.bramble.api.crypto.PublicKey;
import org.briarproject.bramble.api.data.BdfList;
import org.briarproject.bramble.api.identity.*;
import org.briarproject.bramble.api.sync.*;
import org.briarproject.bramble.api.system.Clock;
import org.briarproject.bramble.data.CheckBriarWire;
import org.briarproject.briar.api.privategroup.*;
import java.nio.ByteBuffer;
import java.security.*;
import java.security.spec.X509EncodedKeySpec;
import java.util.*;
import static java.nio.charset.StandardCharsets.UTF_8;
import static org.briarproject.bramble.api.crypto.CryptoConstants.KEY_TYPE_SIGNATURE;

/** Official group validator with in-memory fixture factories and JDK signature checks. */
public final class CheckBriarGroup implements ClientHelper {
    public BdfList toList(Message m, boolean canonical) throws FormatException {
        try {
            return CheckBriarWire.canonicalList(m.getBody());
        } catch (Exception e) { throw new FormatException(); }
    }

    public Author parseAndValidateAuthor(BdfList a) throws FormatException {
        var key = a.getRaw(2);
        if (a.size() != 3 || a.getInt(0) != 1 || key.length != 32) throw new FormatException();
        return interop.GroupFactories.authors().createAuthor(a.getString(1),
            new PublicKey() {
                public String getKeyType() { return KEY_TYPE_SIGNATURE; }
                public byte[] getEncoded() { return key.clone(); }
            });
    }

    public void verifySignature(byte[] signature, String label, BdfList body, PublicKey key)
            throws GeneralSecurityException {
        var prefix = HexFormat.of().parseHex("302a300506032b6570032100");
        var der = ByteBuffer.allocate(prefix.length + 32).put(prefix).put(key.getEncoded());
        var check = Signature.getInstance("Ed25519");
        check.initVerify(KeyFactory.getInstance("Ed25519").generatePublic(new X509EncodedKeySpec(der.array())));
        byte[] data;
        try { data = CheckBriarWire.encode(body); }
        catch (Exception e) { throw new GeneralSecurityException(e); }
        var tag = label.getBytes(UTF_8);
        check.update(ByteBuffer.allocate(tag.length + data.length + 8)
                .putInt(tag.length).put(tag).putInt(data.length).put(data).array());
        if (!check.verify(signature)) throw new SignatureException();
    }

    public static PrivateGroupFactory groups() {
        return new PrivateGroupFactoryImpl(interop.GroupFactories.upstream(), new CheckBriarGroup(), new SecureRandom());
    }

    public static void run(BdfList creator, byte[] salt, Message join, Message post,
                           Message next, Message reply) throws Exception {
        var helper = new CheckBriarGroup();
        var factory = groups();
        var room = factory.createPrivateGroup("Friends", helper.parseAndValidateAuthor(creator), salt);
        var group = room.getGroup();
        if (!group.getId().equals(join.getGroupId())) throw new AssertionError("group identifier");
        System.out.println("PASS upstream private group descriptor and identifier");
        var validator = new GroupMessageValidator(factory, helper, CheckBriarWire.metadataEncoder(), new Clock() {
            public long currentTimeMillis() { return System.currentTimeMillis(); }
            public void sleep(long ms) { throw new UnsupportedOperationException(); }
        }, (owner, member, id, stamp) -> BdfList.of(stamp,
                interop.GroupFactories.contact(helper, BrambleGroups.INVITATIONS, owner, member), id));
        for (Message m : List.of(join, post, next, reply)) {
            var context = validator.validateMessage(m, group);
            var expected = m == join ? Set.of() : m == post ? Set.of(join.getId()) :
                    m == next ? Set.of(post.getId()) : Set.of(post.getId(), next.getId());
            if (!new HashSet<>(context.getDependencies()).equals(expected)) throw new AssertionError("dependencies");
        }
        var changed = new org.briarproject.bramble.sync.MessageFactoryImpl()
                .createMessage(group.getId(), reply.getTimestamp()+1, reply.getBody());
        try {
            validator.validateMessage(changed, group);
            throw new AssertionError("changed timestamp accepted");
        } catch (InvalidMessageException expected) { }
        System.out.println("PASS official GroupMessageValidator JOIN, posts, reply dependencies and invalid timestamp");
    }
}
