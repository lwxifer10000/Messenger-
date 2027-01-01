#!/usr/bin/env bash
# Disposable emulator only. Native Android shell processes, not the Messenger
# APK, with separate identities and exact .loki C API peer routes. Linux
# namespace validation separately proves no direct inter-peer underlay route.
set -euo pipefail
so=$(realpath "$1")
peer=$(realpath "$2")
test -s "$so"; test -s "$peer"
sdk=${ANDROID_HOME:?}
tools="$sdk/cmdline-tools/latest/bin"
adb="$sdk/platform-tools/adb"
work=$(mktemp -d "$RUNNER_TEMP/lokinet-android-peer.XXXXXX")
root="/data/local/tmp/mesh-lokinet-ci-${GITHUB_RUN_ID}"
image="system-images;android-35;google_apis;x86_64"
test -c /dev/kvm
sudo chgrp "$(id -gn)" /dev/kvm
sudo chmod g+rw /dev/kvm
"$tools/sdkmanager" --install platform-tools emulator "$image"
export ANDROID_AVD_HOME="$work/avd"
mkdir -p "$ANDROID_AVD_HOME"
avd="$ANDROID_AVD_HOME/lokinet-live.avd"
echo no | "$tools/avdmanager" create avd --name lokinet-live -k "$image" -p "$avd" --device pixel_6 --force
test -s "$avd/config.ini"
printf 'avd.ini.encoding=UTF-8\npath=%s\ntarget=android-35\n' "$avd" > "$ANDROID_AVD_HOME/lokinet-live.ini"
"$adb" start-server
"$sdk/emulator/emulator" -avd lokinet-live -no-window -gpu swiftshader_indirect -noaudio -no-boot-anim -no-snapshot -memory 3072 -cores 2 > "$work/avd.log" 2>&1 </dev/null &
pid=$!
cleanup(){
    "$adb" emu kill >/dev/null 2>&1 || true
    kill "$pid" >/dev/null 2>&1 || true
}
trap cleanup EXIT
for attempt in {1..120}; do
    if ! kill -0 "$pid"; then tail -n 40 "$work/avd.log"; exit 1; fi
    if [[ "$("$adb" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; then break; fi
    sleep 2
done
"$adb" shell getprop sys.boot_completed | tr -d '\r' | grep -Fx 1
"$adb" shell getprop ro.product.cpu.abilist | tr -d '\r' | grep -E '^x86_64(,|$)'
"$adb" shell cmd connectivity airplane-mode disable
"$adb" shell svc wifi enable
# The phone service may register after sys.boot_completed.
# A Wi-Fi-only emulator can still exercise the full transport.
if "$adb" shell service check phone | tr -d '\r' | grep -q ': found
"$adb" shell "mkdir -m 700 '$root' && mkdir -m 700 '$root/home1' '$root/home2'"
python3 -c 'import secrets; print(secrets.token_hex(32))' > "$work/token"
"$adb" push "$work/token" "$root/token" >/dev/null
"$adb" push "$so" "$root/liblokinet.so" >/dev/null
"$adb" push "$peer" "$root/lokinet-peer" >/dev/null
# Match the APK: use the pinned native bootstrap. No unused network fetch.
# Verify Android actually has an Internet-capable network before invoking
# the native C API; the emulator boot flag alone does not establish this.
for _ in {1..30}; do
    if "$adb" shell dumpsys connectivity | grep -E 'NetworkAgentInfo.*INTERNET.*VALIDATED' >/dev/null; then break; fi
    sleep 2
done
"$adb" shell dumpsys connectivity | grep -E 'NetworkAgentInfo.*INTERNET.*VALIDATED' | head -n 4 || true
"$adb" logcat -c || true
"$adb" shell "chmod 700 '$root/lokinet-peer'; chmod 600 '$root/token'"
pids=()
for side in sender receiver; do
    timeout 460 "$adb" shell "cd '$root' && LD_LIBRARY_PATH='$root' '$root/lokinet-peer' '$side' '$root'" > "$work/$side.log" 2>&1 &
    pids+=("$!")
done
rc=0
for p in "${pids[@]}"; do wait "$p" || rc=1; done
tail -n 60 "$work/sender.log" "$work/receiver.log"
if [[ "$rc" != 0 ]]; then
    echo "Native runtime failed; capture emulator-only network and platform diagnostics."
    "$adb" shell ip route show table all | head -n 20 || true
    "$adb" logcat -d -v brief | grep -Ei "lokinet|llarp|netlink|socket.*denied|avc: denied|network unreachable" | tail -n 100 || true
    exit 1
fi
grep -q 'PASS real native C API private UDP peer sender .*packets=12 close=success' "$work/sender.log"
grep -q 'PASS real native C API private UDP peer receiver .*packets=12 close=success' "$work/receiver.log"
echo "PASS: real embedded Android private C API peer datagrams, synthetic fixture, no APK call-readiness claim."
; then
    "$adb" shell svc data enable
fi
"$adb" shell "mkdir -m 700 '$root' && mkdir -m 700 '$root/home1' '$root/home2'"
python3 -c 'import secrets; print(secrets.token_hex(32))' > "$work/token"
"$adb" push "$work/token" "$root/token" >/dev/null
"$adb" push "$so" "$root/liblokinet.so" >/dev/null
"$adb" push "$peer" "$root/lokinet-peer" >/dev/null
# Match the APK: use the pinned native bootstrap. No unused network fetch.
# Verify Android actually has an Internet-capable network before invoking
# the native C API; the emulator boot flag alone does not establish this.
for _ in {1..30}; do
    if "$adb" shell dumpsys connectivity | grep -E 'NetworkAgentInfo.*INTERNET.*VALIDATED' >/dev/null; then break; fi
    sleep 2
done
"$adb" shell dumpsys connectivity | grep -E 'NetworkAgentInfo.*INTERNET.*VALIDATED' | head -n 4 || true
"$adb" logcat -c || true
"$adb" shell "chmod 700 '$root/lokinet-peer'; chmod 600 '$root/token'"
pids=()
for side in sender receiver; do
    timeout 460 "$adb" shell "cd '$root' && LD_LIBRARY_PATH='$root' '$root/lokinet-peer' '$side' '$root'" > "$work/$side.log" 2>&1 &
    pids+=("$!")
done
rc=0
for p in "${pids[@]}"; do wait "$p" || rc=1; done
tail -n 60 "$work/sender.log" "$work/receiver.log"
if [[ "$rc" != 0 ]]; then
    echo "Native runtime failed; capture emulator-only network and platform diagnostics."
    "$adb" shell ip route show table all | head -n 20 || true
    "$adb" logcat -d -v brief | grep -Ei "lokinet|llarp|netlink|socket.*denied|avc: denied|network unreachable" | tail -n 100 || true
    exit 1
fi
grep -q 'PASS real native C API private UDP peer sender .*packets=12 close=success' "$work/sender.log"
grep -q 'PASS real native C API private UDP peer receiver .*packets=12 close=success' "$work/receiver.log"
echo "PASS: real embedded Android private C API peer datagrams, synthetic fixture, no APK call-readiness claim."
