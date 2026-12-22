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
    public static byte[] photoHeader(byte[] id) throws Exception {
        var out = new ByteArrayOutputStream();
        var refs = BdfList.of(BdfList.of(id, "image/jpeg"));
        new BdfWriterImpl(out).writeList(BdfList.of(0, "photo", refs, 3600000L));
        return out.toByteArray();
    }
    public static void main(String[] args) throws Exception {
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
        for (String text : List.of("Bună 👋","a".repeat(127),"b".repeat(128),"c".repeat(30720))) {
            var out = new ByteArrayOutputStream();
            new BdfWriterImpl(out).writeList(BdfList.of(text));
            if (!text.equals(BrambleChat.Companion.text(out.toByteArray()))) throw new IOException("text");
        }
        System.out.println("PASS canonical Briar BDF, JDK Ed25519 both roles, four text fixtures");
    }
}
