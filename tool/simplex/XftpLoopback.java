// Optional JVM bridge for the Linux loopback test. Only use synthetic data.
import io.github.nahida4479.ripplo.bridge.XftpFile;
import java.io.*;
import java.util.Base64;

public final class XftpLoopback {
    public static void main(String[] args) throws Exception {
        File plain = new File(args[1]), encrypted = new File(args[2]);
        long size = Long.parseLong(args[3]);
        if ("seal".equals(args[0])) {
            try (InputStream src = new FileInputStream(plain);
                 OutputStream dst = new FileOutputStream(encrypted)) {
                byte[] key = XftpFile.INSTANCE.seal(src, dst, size);
                System.out.print(Base64.getEncoder().encodeToString(key));
            }
        } else if ("open".equals(args[0])) {
            try (InputStream src = new FileInputStream(encrypted);
                 OutputStream dst = new FileOutputStream(plain)) {
                byte[] key = Base64.getDecoder().decode(System.getenv("TEST_XFTP_KEY"));
                XftpFile.INSTANCE.open(src, dst, key, size);
            }
        } else throw new IllegalArgumentException();
    }
}
