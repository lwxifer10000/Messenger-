package org.briarproject.bramble.versioning;

import org.briarproject.bramble.api.sync.*;
import org.briarproject.bramble.api.system.Clock;
import org.briarproject.bramble.api.data.BdfList;
import org.briarproject.bramble.api.FormatException;
import org.briarproject.bramble.data.CheckBriarWire;

/** Run the official capability validator against the actual outbound BSP record. */
public final class CheckBriarVersions {
    public static void run(Message announcement) throws Exception {
        var validator = new ClientVersioningValidator((m, canonical) -> {
            if (!canonical) throw new AssertionError("strict decoder required");
            try {
                return CheckBriarWire.canonicalList(m.getBody());
            } catch (Exception malformed) {
                throw new FormatException();
            }
        }, CheckBriarWire.metadataEncoder(),
                new Clock() {
                    public long currentTimeMillis() { return System.currentTimeMillis(); }
                    public void sleep(long ms) throws InterruptedException { Thread.sleep(ms); }
                });
        var group = new Group(announcement.getGroupId(),
                new ClientId("org.briarproject.bramble.versioning"), 0, new byte[0]);
        if (validator.validateMessage(announcement, group).getMetadata().isEmpty())
            throw new AssertionError("missing version metadata");
        BdfList body = CheckBriarWire.canonicalList(announcement.getBody());
        var metadata = validator.validateMessage(announcement, group, body).getDictionary();
        if (metadata.getLong("version") != body.getLong(1) || metadata.getBoolean("local"))
            throw new AssertionError("incorrect versioning metadata");
        try {
            validator.validateMessage(announcement, group, BdfList.of(body.getList(0), -1));
            throw new AssertionError("negative revision accepted");
        } catch (org.briarproject.bramble.api.FormatException expected) { }
        System.out.println("PASS official ClientVersioningValidator for Messenger capability announcement");
    }
}
