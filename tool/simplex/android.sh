#!/usr/bin/env bash
# Run from the repository root before assembling the ARM64 Android application.
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -f "$tmp/simplex.apk" "$tmp/libsimplex.so"; rmdir "$tmp"' EXIT
curl -fLSs --proto '=https' --proto-redir '=https' --retry 2 \
  https://github.com/simplex-chat/simplex-chat/releases/download/v7.1.7/simplex-aarch64.apk -o "$tmp/simplex.apk"
echo "98630f27fd8736901b9c9a0c798e87ce6d27bdc00699c25f0f9731089fef761d  $tmp/simplex.apk" | sha256sum --check
unzip -p "$tmp/simplex.apk" lib/arm64-v8a/libsimplex.so > "$tmp/libsimplex.so"
echo "785fcbe7a2c895f02433c2dc0f46ff95092d01e75794f8c8a9e39f5759322a44  $tmp/libsimplex.so" | sha256sum --check
install -D -m644 "$tmp/libsimplex.so" android/app/src/main/jniLibs/arm64-v8a/libsimplex.so
bash tool/simplex/tor.sh
bash tool/simplex/session.sh
