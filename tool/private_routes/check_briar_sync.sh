#!/usr/bin/env bash
# JDK 21, extracted Briar sources from BRAMBLE_NOTICE.md, Messenger JVM
# classpath including Kotlin stdlib, Bramble and Bouncy Castle.
set -euo pipefail
root=${1:?Briar source root}
cp=${2:?Messenger JVM classpath}
core="$root/bramble-core/src/main/java/org/briarproject/bramble"
api="$root/bramble-api/src/main/java/org/briarproject/bramble/api"
briar="$root/briar-core/src/main/java/org/briarproject/briar"
bapi="$root/briar-api/src/main/java/org/briarproject/briar/api"
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
for source in "$api"/sync/GroupFactory.java "$core"/sync/GroupFactoryImpl.java "$briar"/privategroup/PrivateGroupFactoryImpl.java \
  "$api"/{client/ContactGroupFactory,crypto/KeyPair,crypto/PrivateKey,identity/AuthorFactory,identity/LocalAuthor}.java \
  "$core"/{identity/AuthorFactoryImpl,client/ContactGroupFactoryImpl}.java \
  "$api"/data/{BdfDictionary,BdfList,BdfReader,BdfWriter}.java \
  "$api"/data/{BdfReaderFactory,BdfWriterFactory,MetadataEncoder}.java \
  "$api"/{db/Metadata,client/BdfMessageContext,client/BdfMessageValidator,sync/MessageContext,sync/InvalidMessageException,sync/validation/MessageValidator,system/Clock}.java \
  "$api"/{Nameable,identity/Author,identity/AuthorId,identity/AuthorConstants,crypto/PublicKey,crypto/CryptoConstants}.java \
  "$bapi"/{client/BaseGroup,client/NamedGroup,sharing/Shareable,privategroup/MessageType,privategroup/PrivateGroup,privategroup/PrivateGroupFactory,privategroup/PrivateGroupConstants}.java \
  "$briar"/privategroup/{GroupMessageValidator,GroupConstants,invitation/GroupInvitationValidator,invitation/MessageType}.java \
  "$api"/../util/{StringUtils,ValidationUtils}.java \
  "$bapi"/{attachment/AttachmentHeader,messaging/PrivateMessage,messaging/PrivateMessageFactory,messaging/PrivateMessageFormat}.java \
  "$briar"/messaging/PrivateMessageFactoryImpl.java \
  "$bapi"/{attachment/MediaConstants,autodelete/AutoDeleteConstants,messaging/MessagingConstants}.java \
  "$briar"/{client/MessageTrackerConstants,attachment/CountingInputStream,messaging/MessageTypes,messaging/MessagingConstants,messaging/PrivateMessageValidator,util/ValidationUtils}.java \
  "$core"/data/{BdfReaderImpl,BdfWriterImpl,BdfReaderFactoryImpl,BdfWriterFactoryImpl,MetadataEncoderImpl,Types}.java \
  "$core"/versioning/{ClientVersioningConstants,ClientVersioningValidator}.java \
  "$core"/crypto/{AuthenticatedCipher,FrameEncoder,XSalsa20Poly1305AuthenticatedCipher,StreamEncrypterImpl,StreamDecrypterImpl}.java \
  "$core"/record/Record{Reader,Writer}Impl.java \
  "$core"/transport/Stream{Reader,Writer}Impl.java \
  "$core"/sync/SyncRecord{Reader,Writer}Impl.java; do
  # Relocate the upstream stream and BSP classes so both implementations coexist.
  # API and implementation packages contain files with the same basename.
  target="$tmp/$(dirname "${source#"$root"/}")"
  mkdir -p "$target"
  sed -E -e 's/^package org.briarproject.bramble.(sync|crypto|transport|record|client|identity);/package interop;/' \
    -e '/^import (javax.annotation|javax.inject|org.briarproject.nullsafety)/d' \
    -e 's/@(Inject|Nullable|NotThreadSafe|NotNullByDefault|Immutable|ThreadSafe)//g' \
    "$source" > "$target/${source##*/}"
done
# Use upstream identifier derivation independently of the Messenger implementation.
cat > "$tmp/CryptoComponent.java" <<'JAVA'
package org.briarproject.bramble.api.crypto;
import org.briarproject.bramble.util.*;
import org.bouncycastle.crypto.Digest;
import org.bouncycastle.crypto.digests.Blake2bDigest;
import static org.briarproject.bramble.util.ByteUtils.INT_32_BYTES;
public final class CryptoComponent {
    public KeyPair generateSignatureKeyPair() { throw new UnsupportedOperationException(); }
JAVA
sed -n '/public byte\[\] hash(String label,/,/^	}/p' "$core/crypto/CryptoComponentImpl.java" >> "$tmp/CryptoComponent.java"
echo '}' >> "$tmp/CryptoComponent.java"
cat > "$tmp/PrivateGroupManager.java" <<'JAVA'
package org.briarproject.briar.api.privategroup;
import org.briarproject.bramble.api.sync.ClientId;
public interface PrivateGroupManager {
JAVA
sed -n '/ClientId CLIENT_ID =/p; /int MAJOR_VERSION =/p' "$bapi/privategroup/PrivateGroupManager.java" >> "$tmp/PrivateGroupManager.java"
echo '}' >> "$tmp/PrivateGroupManager.java"
cat > "$tmp/Contact.java" <<'JAVA'
package org.briarproject.bramble.api.contact;
import org.briarproject.bramble.api.identity.*;
public interface Contact {
    AuthorId getLocalAuthorId();
    Author getAuthor();
}
JAVA
cat > "$tmp/GroupFactories.java" <<'JAVA'
package interop;
import org.briarproject.bramble.api.identity.*;
import org.briarproject.bramble.api.sync.*;
import org.briarproject.bramble.api.client.ClientHelper;
public final class GroupFactories {
    public static AuthorFactory authors() {
        return new AuthorFactoryImpl(new org.briarproject.bramble.api.crypto.CryptoComponent());
    }
    public static GroupId contact(ClientHelper helper, String client, AuthorId a, AuthorId b) {
        return new ContactGroupFactoryImpl(upstream(), helper)
                .createContactGroup(new ClientId(client), 0, a, b).getId();
    }
    public static org.briarproject.bramble.api.sync.GroupFactory upstream() {
        return new GroupFactoryImpl(new org.briarproject.bramble.api.crypto.CryptoComponent());
    }
}
JAVA
# Keep the validator classes unchanged. Supply only their factory contracts.
# Use the upstream canonical decoder without loading Briar's Android database.
cat > "$tmp/ClientHelper.java" <<'JAVA'
package org.briarproject.bramble.api.client;
import org.briarproject.bramble.api.FormatException;
import org.briarproject.bramble.api.data.BdfList;
import org.briarproject.bramble.api.sync.Message;
public interface ClientHelper {
    default Message createMessage(org.briarproject.bramble.api.sync.GroupId group,
            long stamp, BdfList body) throws FormatException {
        return new org.briarproject.bramble.sync.MessageFactoryImpl()
                .createMessage(group, stamp, toByteArray(body));
    }
    default BdfList toList(org.briarproject.bramble.api.identity.Author a) {
        return BdfList.of(a.getFormatVersion(), a.getName(), a.getPublicKey().getEncoded());
    }
    default BdfList toList(byte[] raw) throws FormatException {
        try { return org.briarproject.bramble.data.CheckBriarWire.canonicalList(raw); }
        catch (Exception e) { throw new FormatException(); }
    }
    default byte[] toByteArray(BdfList list) throws FormatException {
        try { return org.briarproject.bramble.data.CheckBriarWire.encode(list); }
        catch (Exception e) { throw new FormatException(); }
    }
    BdfList toList(Message m, boolean canonical) throws FormatException;
    default org.briarproject.bramble.api.identity.Author parseAndValidateAuthor(BdfList a)
            throws FormatException { throw new UnsupportedOperationException(); }
    default void verifySignature(byte[] signature, String label, BdfList body,
            org.briarproject.bramble.api.crypto.PublicKey key)
            throws java.security.GeneralSecurityException { throw new UnsupportedOperationException(); }
}
JAVA
cat > "$tmp/GroupMessageFactory.java" <<'JAVA'
package org.briarproject.briar.api.privategroup;
public interface GroupMessageFactory {
    String SIGNING_LABEL_JOIN = "org.briarproject.briar.privategroup/JOIN";
    String SIGNING_LABEL_POST = "org.briarproject.briar.privategroup/POST";
}
JAVA
cat > "$tmp/GroupInvitationFactory.java" <<'JAVA'
package org.briarproject.briar.api.privategroup.invitation;
import org.briarproject.bramble.api.data.BdfList;
import org.briarproject.bramble.api.identity.AuthorId;
import org.briarproject.bramble.api.sync.GroupId;
public interface GroupInvitationFactory {
    String SIGNING_LABEL_INVITE = "org.briarproject.briar.privategroup.invitation/INVITE";
    BdfList createInviteToken(AuthorId creator, AuthorId member, GroupId group, long stamp);
}
JAVA
cat > "$tmp/MessageEncoder.java" <<'JAVA'
package org.briarproject.briar.privategroup.invitation;
import org.briarproject.bramble.api.data.BdfDictionary;
import org.briarproject.bramble.api.sync.GroupId;
interface MessageEncoder {
    BdfDictionary encodeMetadata(MessageType type, GroupId group, long stamp, long timer);
}
JAVA
mapfile -d '' sources < <(find "$tmp" -type f -name '*.java' -print0)
javac -proc:none -cp "$cp" -d "$tmp" "${sources[@]}" "$here"/CheckBriar{Sync,Wire,Validator,Versions,Group,Invitation}.java
java -cp "$tmp:$cp" interop.CheckBriarSync
java -cp "$tmp:$cp" org.briarproject.bramble.data.CheckBriarWire
