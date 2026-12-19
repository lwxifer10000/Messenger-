import io.github.nahida4479.ripplo.crypto.SignalCore;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.Base64;
import java.util.HashMap;
import java.util.Map;
import java.util.StringJoiner;

/** One disposable Messenger Signal identity. Test-only protocol on stdin/stdout. */
public final class SignalLoopback implements SignalCore.Storage {
    private final Map<String, byte[]> vault = new HashMap<>();
    public byte[] get(String key) { return vault.get(key); }
    public void put(String key, byte[] value) { vault.put(key, value); }
    public void delete(String key) { vault.remove(key); }

    private static void reply(byte[]... parts) {
        StringJoiner line = new StringJoiner(" ");
        for (byte[] part : parts) line.add(Base64.getEncoder().encodeToString(part));
        System.out.println(line);
    }

    public static void main(String[] args) throws Exception {
        SignalCore signal = new SignalCore(new SignalLoopback());
        var input = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.US_ASCII));
        for (String line; (line = input.readLine()) != null; ) {
            String[] fields = line.split(" ", -1);
            byte[][] p = new byte[fields.length - 1][];
            for (int i = 1; i < fields.length; i++) p[i - 1] = Base64.getDecoder().decode(fields[i]);
            try {
                switch (fields[0]) {
                    case "init" -> reply(signal.init(), signal.identityKey());
                    case "contact" -> reply(signal.addContact(p[0]));
                    case "seal" -> reply(signal.seal(p[0], p[1]));
                    case "proof" -> reply(signal.proof(p[0], p[1], p[2], p[3]));
                    case "open" -> {
                        var r = signal.open(p[0]);
                        reply(r.getTag(), r.getIk(), r.getPlaintext());
                    }
                    default -> throw new IllegalArgumentException();
                }
            } catch (Exception failure) {
                System.out.println("!" + failure.getClass().getSimpleName());
            }
        }
    }
}
