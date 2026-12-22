import io.github.nahida4479.ripplo.bridge.BramblePending;

// Only synthetic keys from check_rendezvous.py. Never call with a real contact.
public class CheckRendezvous {
    public static void main(String[] args) {
        for (int i = 0; i < 32; i++) {
            var pending = new BramblePending();
            try (var attempt = pending.begin(args[0])) {
                System.out.println(pending.getLink() + " " + attempt.getLocalHost() + " " + attempt.getHost());
            }
        }
    }
}
