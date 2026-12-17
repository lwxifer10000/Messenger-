import io.github.nahida4479.ripplo.calls.HdProfile;
import io.github.nahida4479.ripplo.calls.DirectIce;
import io.github.nahida4479.ripplo.calls.IcePolicy;
import io.github.nahida4479.ripplo.calls.LocalIce;
import java.nio.charset.StandardCharsets;

/** Test bridge. Read observer events followed by SDP, never write either to disk. */
public class SessionFilter {
    public static void main(String[] args) throws Exception {
        boolean media = Boolean.parseBoolean(args[0]);
        boolean lan = args[1].equals("lan");
        IcePolicy policy = new IcePolicy(lan, !lan, null, null, null, false, false);
        String description = new String(System.in.readAllBytes(), StandardCharsets.US_ASCII);
        LocalIce session = new LocalIce();
        while (!description.startsWith("v=0")) {
            int end = description.indexOf('\n');
            if (end < 0) throw new IllegalArgumentException("missing SDP");
            String[] fields = description.substring(0, end).split("\\t", 3);
            session.add(Integer.parseInt(fields[0]), fields[1], fields[2]);
            description = description.substring(end + 1);
        }
        String out = session.description(description, policy, media);
        if (media) out = HdProfile.INSTANCE.voiceOffer(out);
        System.out.print(DirectIce.INSTANCE.description(out, policy, media, true));
    }
}
