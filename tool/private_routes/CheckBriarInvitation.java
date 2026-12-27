package org.briarproject.briar.privategroup.invitation;

import io.github.nahida4479.ripplo.bridge.BrambleGroups;
import org.briarproject.bramble.api.data.BdfDictionary;
import org.briarproject.bramble.api.sync.*;
import org.briarproject.bramble.api.system.Clock;
import org.briarproject.bramble.data.CheckBriarWire;
import org.briarproject.briar.privategroup.CheckBriarGroup;
import java.util.*;

public final class CheckBriarInvitation {
    public static void run(GroupId room, Message invite, Message share, Message leave,
                           Message accept, Message timed, Message refusal) throws Exception {
        var channel = new Group(invite.getGroupId(), new ClientId(BrambleGroups.INVITATIONS), 0, new byte[0]);
        var groups = CheckBriarGroup.groups();
        var fields = CheckBriarWire.canonicalList(invite.getBody());
        var creator = new CheckBriarGroup().parseAndValidateAuthor(fields.getList(1));
        var target = groups.createPrivateGroup(fields.getString(2), creator, fields.getRaw(3));
        if (!room.equals(target.getGroup().getId())) throw new AssertionError("incorrect invitation group");
        var timers = new ArrayList<Long>();
        var validator = new GroupInvitationValidator(new CheckBriarGroup(),
                CheckBriarWire.metadataEncoder(), new Clock() {
                    public long currentTimeMillis() { return System.currentTimeMillis(); }
                    public void sleep(long ms) { throw new UnsupportedOperationException(); }
                }, groups, (type, group, stamp, timer) -> {
                    timers.add(timer);
                    var meta = new BdfDictionary();
                    meta.put("type", type.getValue());
                    return meta;
                });
        for (var m : List.of(invite, share, leave, accept)) {
            var context = validator.validateMessage(m, channel);
            var expected = m == share ? Set.of(invite.getId()) : m == leave ? Set.of(share.getId()) : Set.of();
            if (!new HashSet<>(context.getDependencies()).equals(expected)) throw new AssertionError("invitation order");
        }
        timers.clear();
        validator.validateMessage(timed, channel);
        if (!timers.equals(List.of(60000L))) throw new AssertionError("0.1 invitation timer");
        var response = validator.validateMessage(refusal, channel);
        if (!response.getDependencies().isEmpty()) throw new AssertionError("refusal dependency");
        System.out.println("PASS official 0.1 timed invitation and restored offline refusal");
        var abort = new org.briarproject.bramble.sync.MessageFactoryImpl().createMessage(
                channel.getId(), invite.getTimestamp()-1, CheckBriarWire.encode(
                org.briarproject.bramble.api.data.BdfList.of(3, room.getBytes())));
        if (!validator.validateMessage(abort, channel).getDependencies().isEmpty())
            throw new AssertionError("ABORT must not depend on the invitation");
        System.out.println("PASS official invitation ABORT with earlier remote timestamp");
        var invalid = new org.briarproject.bramble.sync.MessageFactoryImpl()
                .createMessage(channel.getId(), invite.getTimestamp()+1, invite.getBody());
        try {
            validator.validateMessage(invalid, channel);
            throw new AssertionError("changed invitation accepted");
        } catch (InvalidMessageException expected) { }
        System.out.println("PASS official GroupInvitationValidator INVITE, JOIN, LEAVE and changed timestamp");
    }
}
