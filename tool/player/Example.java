import io.github.nahida4479.ripplo.bridge.*;
import java.nio.file.*;
public class Example {
 public static void main(String[] args) throws Exception {
 for (String provider : new String[]{"youtube","tiktok"}) {
 boolean yt=provider.equals("youtube");
 String embed=VideoProvider.INSTANCE.embed(provider,yt?"jNQXAC9IVRw":"7331234567890123456");
 String html=PlayerPage.INSTANCE.render(yt,embed,"https://org.meshchat.messenger",true);
 Files.writeString(Path.of(args[0],provider+".html"),html);
 }
 }
}
