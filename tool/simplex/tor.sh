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

# IPtProxy exposes Lyrebird and the Snowflake client, not the volunteer proxy.
fetch_central com/netzarchitekten/IPtProxy/5.10.0/IPtProxy-5.10.0.aar "$tmp/pt.aar"
echo "b93f7af359b0d6cf01ecd469cc3db52562ee147afbb3a4e93ad15ee122126631  $tmp/pt.aar" | sha256sum -c -
unzip -p "$tmp/pt.aar" jni/arm64-v8a/libgojni.so > "$tmp/libgojni.so"
echo "f71ffd6231fa31e9a344e94c409e5776cb8a82087f438d4ee61bee5b2307cb83  $tmp/libgojni.so" | sha256sum -c -
install -m644 "$tmp/libgojni.so" "$out/jni/arm64-v8a/libgojni.so"
unzip -p "$tmp/pt.aar" classes.jar > "$out/iptproxy.jar"
# Same immutable Orbot revision and mandatory checksum on both endpoints.
revision=f7de56a76c579bafd2a38816f9b70c6a807f5512
asset=app/src/main/assets/builtin-bridges.json
if ! curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 \
  "https://raw.githubusercontent.com/guardianproject/orbot/$revision/$asset" -o "$tmp/bridges.json"; then
  curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 \
    -H 'Accept: application/vnd.github.raw+json' \
    "https://api.github.com/repos/guardianproject/orbot/contents/$asset?ref=$revision" -o "$tmp/bridges.json"
fi
echo "4bda5015e91f28695f9924a4659f2d09cfa6237f7efae3f51b67963c38ad1332  $tmp/bridges.json" | sha256sum -c -
install -D -m644 "$tmp/bridges.json" "$out/assets/tor-bridges.json"
