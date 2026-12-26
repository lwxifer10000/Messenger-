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
  "$api"/{db/Metadata,client/BdfMessageContext,sync/MessageContext,sync/InvalidMessageException,sync/validation/MessageValidator,system/Clock}.java \
  "$api"/../util/ValidationUtils.java \
  "$bapi"/{attachment/MediaConstants,autodelete/AutoDeleteConstants,messaging/MessagingConstants}.java \
  "$briar"/{client/MessageTrackerConstants,attachment/CountingInputStream,messaging/MessageTypes,messaging/MessagingConstants,messaging/PrivateMessageValidator,util/ValidationUtils}.java \
  "$core"/data/{BdfReaderImpl,BdfWriterImpl,BdfReaderFactoryImpl,BdfWriterFactoryImpl,MetadataEncoderImpl,Types}.java \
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
mapfile -d '' sources < <(find "$tmp" -type f -name '*.java' -print0)
javac -proc:none -cp "$cp" -d "$tmp" "${sources[@]}" "$here"/CheckBriar{Sync,Wire,Validator}.java
java -cp "$tmp:$cp" interop.CheckBriarSync
java -cp "$tmp:$cp" org.briarproject.bramble.data.CheckBriarWire
