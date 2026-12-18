import io.github.nahida4479.ripplo.bridge.XftpFile;
import java.io.*;
import java.nio.file.*;
import java.security.*;
import java.util.Arrays;

/** Offline maximum-size test. Needs 1 GB of temporary space, no Android device. */
public final class XftpBoundary {
    public static void main(String[] args) throws Exception {
        XftpFile cipher = XftpFile.INSTANCE;
        long size = XftpFile.MAX;
        MessageDigest expected = MessageDigest.getInstance("SHA-256");
        MessageDigest actual = MessageDigest.getInstance("SHA-256");
        InputStream input = new InputStream() {
            long remaining = size;
            @Override public int read() {
                if (remaining != 0) throw new AssertionError("Expected bulk read");
                return -1;
            }
            @Override public int read(byte[] b, int off, int len) {
                if (remaining == 0) return -1;
                int count = (int) Math.min(remaining, len);
                Arrays.fill(b, off, off + count, (byte) (remaining % 251));
                expected.update(b, off, count);
                remaining -= count;
                return count;
            }
        };
        Path file = Files.createTempFile("xftp-boundary-", ".mxf");
        try {
            byte[] key;
            try (OutputStream out = Files.newOutputStream(file)) {
                key = cipher.seal(input, out, size);
            }
            if (Files.size(file) != cipher.wireSize(size)) throw new AssertionError("Wire size");
            try (InputStream src = Files.newInputStream(file);
                 OutputStream dst = new DigestOutputStream(OutputStream.nullOutputStream(), actual)) {
                cipher.open(src, dst, key, size);
            }
            if (!MessageDigest.isEqual(expected.digest(), actual.digest())) throw new AssertionError("Hash mismatch");
            System.out.println("Verified " + size + " bytes, encrypted " + Files.size(file));
        } finally {
            Files.deleteIfExists(file);
        }
    }
}
