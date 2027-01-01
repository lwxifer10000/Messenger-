#!/usr/bin/env bash
# Builds and executes a disposable, offline, no-permission loader APK.
# It never calls the embedded network constructor or publishes any artifact.
set -euo pipefail

binary="$1"
adapter="$2"
netstack="$3"
test -s "$adapter"
test -s "$netstack"
work="$RUNNER_TEMP/lokinet-loader"
pkg=org.meshchat.lokinetcapilab
sdk="${ANDROID_HOME:?}"
tools="$sdk/cmdline-tools/latest/bin"
image="system-images;android-35;google_apis;x86_64"
buildtools="$sdk/build-tools/35.0.0"
jar="$sdk/platforms/android-35/android.jar"
test -s "$binary"
test -c /dev/kvm
sudo chgrp "$(id -gn)" /dev/kvm
sudo chmod g+rw /dev/kvm
"$tools/sdkmanager" --install platform-tools emulator "platforms;android-35" "build-tools;35.0.0" "$image"
mkdir -p "$work/classes" "$work/dex" "$work/apk/lib/x86_64"
javac -source 8 -target 8 -cp "$jar" -d "$work/classes" tool/lokinet_c_api_lab/LoadCheck.java
"$buildtools/d8" --min-api 23 --lib "$jar" --output "$work/dex" "$work/classes/org/meshchat/lokinetcapilab/LoadCheck.class"
"$buildtools/aapt2" link -I "$jar" --manifest tool/lokinet_c_api_lab/AndroidManifest.xml -o "$work/unaligned.apk"
cp "$work/dex/classes.dex" "$work/apk/"
cp "$binary" "$work/apk/lib/x86_64/liblokinet.so"
cp "$adapter" "$work/apk/lib/x86_64/libmessenger_lokinet_capi_lab.so"
cp "$netstack" "$work/apk/lib/x86_64/libmessenger_netstack_lab.so"
(
    cd "$work/apk"
    # Direct loading from the APK requires an uncompressed, aligned library.
    zip -q -0 "$work/unaligned.apk" classes.dex lib/x86_64/liblokinet.so lib/x86_64/libmessenger_lokinet_capi_lab.so lib/x86_64/libmessenger_netstack_lab.so
)
"$buildtools/zipalign" -P 16 -f 4 "$work/unaligned.apk" "$work/aligned.apk"
# Disposable lab-only key, never the Messenger production key.
keytool -genkeypair -keystore "$work/lab.p12" -storetype PKCS12 \
    -storepass lab-probe-only -keypass lab-probe-only -alias lokinet-loader \
    -keyalg RSA -keysize 2048 -validity 2 -dname "CN=Disposable Lokinet CI lab" -noprompt
"$buildtools/apksigner" sign --ks "$work/lab.p12" --ks-pass pass:lab-probe-only \
    --ks-key-alias lokinet-loader --key-pass pass:lab-probe-only \
    --out "$work/loader.apk" "$work/aligned.apk"
"$buildtools/apksigner" verify "$work/loader.apk"
"$buildtools/zipalign" -c -P 16 4 "$work/loader.apk"
"$buildtools/aapt2" dump permissions "$work/loader.apk" | tee "$work/permissions.txt"
if grep -E 'uses-permission' "$work/permissions.txt"; then
    echo "Unexpected permission in isolated probe APK" >&2
    exit 1
fi

export ANDROID_AVD_HOME="$work/avd"
mkdir -p "$ANDROID_AVD_HOME"
avd="$ANDROID_AVD_HOME/lokinet-loader.avd"
echo no | "$tools/avdmanager" create avd --name lokinet-loader -k "$image" -p "$avd" --device pixel_6 --force
test -s "$avd/config.ini"
printf 'avd.ini.encoding=UTF-8\npath=%s\ntarget=android-35\n' "$avd" > "$ANDROID_AVD_HOME/lokinet-loader.ini"
adb="$sdk/platform-tools/adb"
"$adb" start-server
"$sdk/emulator/emulator" -list-avds | grep -Fx lokinet-loader
"$sdk/emulator/emulator" -accel-check
"$sdk/emulator/emulator" -avd lokinet-loader -no-window -gpu swiftshader_indirect -noaudio -no-boot-anim -no-snapshot -memory 3072 -cores 2 > "$work/avd.log" 2>&1 </dev/null &
pid=$!
cleanup() {
    "$adb" emu kill >/dev/null 2>&1 || true
    kill "$pid" >/dev/null 2>&1 || true
}
trap cleanup EXIT
for attempt in {1..120}; do
    if ! kill -0 "$pid"; then tail -50 "$work/avd.log"; exit 1; fi
    if [[ "$("$adb" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; then break; fi
    sleep 2
done
"$adb" shell getprop sys.boot_completed | tr -d '\r' | grep -Fx 1
"$adb" shell getprop ro.product.cpu.abilist | tr -d '\r' | grep -E '^x86_64(,|$)'
"$adb" shell cmd connectivity airplane-mode enable
"$adb" shell svc wifi disable
"$adb" shell svc data disable
"$adb" shell settings get global airplane_mode_on | tr -d '\r' | grep -Fx 1
"$adb" install -t "$work/loader.apk"
"$adb" shell am instrument -w -r "$pkg/.LoadCheck" | tr -d '\r' | tee "$work/result.txt"
grep -Fx 'INSTRUMENTATION_RESULT: load_verified=yes' "$work/result.txt"
grep -Fx 'INSTRUMENTATION_RESULT: internet_permission=denied' "$work/result.txt"
grep -Fx 'INSTRUMENTATION_RESULT: network_context_started=no' "$work/result.txt"
grep -Fx 'INSTRUMENTATION_RESULT: peer_gate=passed' "$work/result.txt"
grep -Fx 'INSTRUMENTATION_RESULT: upstream_flow_guard=passed' "$work/result.txt"
grep -Fx 'INSTRUMENTATION_RESULT: packet_channel=passed' "$work/result.txt"
grep -Fx 'INSTRUMENTATION_RESULT: packet_platform=passed' "$work/result.txt"
grep -Fx 'INSTRUMENTATION_RESULT: stream_abi_null_context=passed' "$work/result.txt"
grep -Fx 'INSTRUMENTATION_RESULT: gateway_abi_rejects_invalid=passed' "$work/result.txt"
grep -Fx 'INSTRUMENTATION_RESULT: packet_context_config=passed' "$work/result.txt"
grep -Fx 'INSTRUMENTATION_RESULT: android_netstack_bridge=passed' "$work/result.txt"
grep -Fx 'INSTRUMENTATION_CODE: -1' "$work/result.txt"
! grep -E 'load_error=|INSTRUMENTATION_FAILED|Process crashed' "$work/result.txt"
echo "Android loader verified, no network context was started, no permission, no production approval."
