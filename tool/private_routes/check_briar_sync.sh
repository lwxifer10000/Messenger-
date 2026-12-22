#!/usr/bin/env bash
# JDK 21, extracted Briar sources from BRAMBLE_NOTICE.md, Messenger JVM
# classpath including Kotlin stdlib, Bramble and Bouncy Castle.
set -euo pipefail
root=${1:?Briar source root}
cp=${2:?Messenger JVM classpath}
core="$root/bramble-core/src/main/java/org/briarproject/bramble"
api="$root/bramble-api/src/main/java/org/briarproject/bramble/api"
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
for source in "$api"/data/{BdfDictionary,BdfList,BdfReader,BdfWriter}.java \
  "$core"/data/{BdfReaderImpl,BdfWriterImpl,Types}.java \
  "$core"/sync/SyncRecord{Reader,Writer}Impl.java; do
  # Relocate the upstream BSP classes so both implementations coexist.
  sed -E -e 's/^package org.briarproject.bramble.sync;/package interop;/' \
    -e '/^import (javax.annotation|org.briarproject.nullsafety)/d' \
    -e 's/@(Nullable|NotThreadSafe|NotNullByDefault|Immutable|ThreadSafe)//g' \
    "$source" > "$tmp/${source##*/}"
done
javac -proc:none -cp "$cp" -d "$tmp" "$tmp"/*.java "$here"/CheckBriar{Sync,Wire}.java
java -cp "$tmp:$cp" interop.CheckBriarSync
java -cp "$tmp:$cp" org.briarproject.bramble.data.CheckBriarWire
