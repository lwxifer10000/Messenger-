#!/usr/bin/env bash
# The official AAR contains Java 24 classes. Compile its matching Java
# sources on the project's JDK 21 instead. Never execute downloaded code here.
set -euo pipefail
out=android/app/tor-generated
mkdir -p "$out/java"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
# Only the download host changes. All artifacts still require pinned hashes.
fetch_central() {
  local host
  for host in repo.maven.apache.org/maven2 maven-central.storage-download.googleapis.com/maven2 repo1.maven.org/maven2; do
    if curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 "https://$host/$1" -o "$2"; then
      return 0
    fi
  done
  return 1
}
base=info/guardianproject/tor-android/0.4.9.18.1/tor-android-0.4.9.18.1
for suffix in .aar -sources.jar; do
  fetch_central "$base$suffix" "$tmp/tor$suffix"
done
echo "85083f2e4dcffdda46849b10cda81cbfaf7e484fb0fad3c23b91ee5f7c9ab061  $tmp/tor.aar" | sha256sum -c -
echo "b86165ca7c0736e069532f3457708ba80e511dcbdf4a8a473fd519a55db50423  $tmp/tor-sources.jar" | sha256sum -c -
unzip -p "$tmp/tor.aar" jni/arm64-v8a/libtor.so > "$tmp/libtor.so"
echo "2b75a5d76ee5baa739c1cf507252ce04f81d39fb3128117cf02e3c110598378e  $tmp/libtor.so" | sha256sum -c -
unzip -qo "$tmp/tor-sources.jar" '*.java' -d "$out/java"
install -D -m644 "$tmp/libtor.so" "$out/jni/arm64-v8a/libtor.so"
