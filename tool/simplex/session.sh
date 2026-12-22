#!/usr/bin/env bash
# Build time only. Keep the upstream JNI class names and package the ARM64 binary.
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -f "$tmp/sdk.aar" "$tmp/sdk.jar" "$tmp/sdk.so"; rmdir "$tmp"' EXIT
curl -fsSL --retry 2 --proto '=https' --proto-redir '=https' \
  https://oxen.rocks/session-foundation/libsession-util-android/maven/org/sessionfoundation/libsession-util-android/1.3.0/libsession-util-android-1.3.0.aar -o "$tmp/sdk.aar"
echo "ea796c4a22f366560d573087e0082dc1fb2fea8f9ff8ffbd7df8f692739f7359  $tmp/sdk.aar" | sha256sum -c -
unzip -p "$tmp/sdk.aar" classes.jar > "$tmp/sdk.jar"
unzip -p "$tmp/sdk.aar" jni/arm64-v8a/libsession_util.so > "$tmp/sdk.so"
echo "ab476551940117f208ee501a5e415c80819af843cba71d6e486c7d86c03c0c3e  $tmp/sdk.so" | sha256sum -c -
out=android/app/session-generated
install -Dm644 "$tmp/sdk.jar" "$out/session.jar"
install -Dm644 "$tmp/sdk.so" "$out/jni/arm64-v8a/libsession_util.so"
