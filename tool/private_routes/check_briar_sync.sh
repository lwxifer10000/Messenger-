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
for source in "$api"/data/{BdfDictionary,BdfList,BdfReader,BdfWriter}.java \
  "$api"/data/{BdfReaderFactory,BdfWriterFactory,MetadataEncoder}.java \
  "$api"/{db/Metadata,client/BdfMessageContext,client/BdfMessageValidator,sync/MessageContext,sync/InvalidMessageException,sync/validation/MessageValidator,system/Clock}.java \
  "$api"/../util/ValidationUtils.java \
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
  sed -E -e 's/^package org.briarproject.bramble.(sync|crypto|transport|record);/package interop;/' \
    -e '/^import (javax.annotation|javax.inject|org.briarproject.nullsafety)/d' \
    -e 's/@(Inject|Nullable|NotThreadSafe|NotNullByDefault|Immutable|ThreadSafe)//g' \
    "$source" > "$target/${source##*/}"
done
# The isolated versioning validator only needs ClientHelper.toList.
# Use the upstream canonical decoder without loading Briar's Android database.
cat > "$tmp/ClientHelper.java" <<'JAVA'
package org.briarproject.bramble.api.client;
import org.briarproject.bramble.api.FormatException;
import org.briarproject.bramble.api.data.BdfList;
import org.briarproject.bramble.api.sync.Message;
public interface ClientHelper {
    BdfList toList(Message m, boolean canonical) throws FormatException;
}
JAVA
mapfile -d '' sources < <(find "$tmp" -type f -name '*.java' -print0)
javac -proc:none -cp "$cp" -d "$tmp" "${sources[@]}" "$here"/CheckBriar{Sync,Wire,Validator,Versions}.java
java -cp "$tmp:$cp" interop.CheckBriarSync
java -cp "$tmp:$cp" org.briarproject.bramble.data.CheckBriarWire
