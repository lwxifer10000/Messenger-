#!/usr/bin/env bash
# Standalone disposable APK, never uploaded or shipped.
set -euo pipefail
out=$1
lib=$(realpath "$2")
src=$(dirname "$(realpath "$0")")
mkdir -p "$out/classes" "$out/dex" "$out/archive/lib/x86_64"
bt="$ANDROID_HOME/build-tools/35.0.0"
android="$ANDROID_HOME/platforms/android-35/android.jar"
javac --release 8 -cp "$android" -d "$out/classes" "$src/RuntimeProbe.java"
"$bt/d8" --min-api 26 --lib "$android" --output "$out/dex" "$out/classes/org/meshchat/veilidlab/RuntimeProbe.class"
"$bt/aapt2" link -I "$android" --manifest "$src/AndroidManifest.xml" -o "$out/unsigned.apk"
cp "$out/dex/classes.dex" "$out/archive/"
cp "$lib" "$out/archive/lib/x86_64/"
out=$(realpath "$out")
(cd "$out/archive"; zip -q -r "$out/unsigned.apk" classes.dex lib)
"$bt/zipalign" -f -p 4 "$out/unsigned.apk" "$out/aligned.apk"
keytool -genkeypair -keystore "$out/lab.jks" -storepass disposable -keypass disposable -alias lab -keyalg RSA -keysize 2048 -validity 1 -dname CN=Disposable
"$bt/apksigner" sign --ks "$out/lab.jks" --ks-pass pass:disposable --key-pass pass:disposable --out "$out/lab.apk" "$out/aligned.apk"
"$bt/apksigner" verify "$out/lab.apk"
