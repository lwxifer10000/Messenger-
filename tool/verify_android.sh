#!/usr/bin/env bash
# Run in a disposable, unprivileged source checkout with no signing secrets.
set -euo pipefail
cd "$(dirname "$0")/.."
export TZ=Europe/Warsaw
if [[ -n "${RIPPLO_KEYSTORE_FILE-}${RIPPLO_KEYSTORE_PASSWORD-}${RIPPLO_KEY_ALIAS-}${RIPPLO_KEY_PASSWORD-}" ]]; then
    echo "Use a build environment without release credentials." >&2
    exit 1
fi
unset RIPPLO_DEV_BUILD
echo '497c8c2a7e5031f6aa847f88104aa80a93532ec32ee17bdb8d1d2f67a194a9c7  android/gradle/wrapper/gradle-wrapper.jar' | sha256sum -c -
grep -Fxq 'distributionSha256Sum=a3c4ba4aca8f0075688b9c5b18939fd28e8cb4357c227da5c1d9f38343791439' android/gradle/wrapper/gradle-wrapper.properties
python3 tool/check_no_telephony.py
[[ "${1-}" == --preflight ]] && exit 0
java -version 2>&1 | grep -E 'version "21[.]'
flutter --version --machine | python3 -c 'import json,sys
if json.load(sys.stdin)["frameworkRevision"] != "ae9b586f34a8443573f82ef57c3bf914a908cbf7":
    sys.exit("Use Flutter 3.50.1")'
flutter pub get --enforce-lockfile
bash tool/simplex/android.sh
dart analyze lib test
flutter test --no-pub
flutter build apk --release --flavor full --target-platform android-arm64 --no-pub
out=build/app/outputs/flutter-apk
apk="$out/app-full-release.apk"
test -s "$apk"
(cd android && ./gradlew --no-daemon :app:testFullReleaseUnitTest)
(cd android && ./gradlew --no-daemon :app:dependencies --configuration fullReleaseRuntimeClasspath) > "$out/runtime.txt"
if grep -q ' FAILED' "$out/runtime.txt"; then exit 1; fi
python3 tool/check_no_telephony.py android/app/src/main/AndroidManifest.xml "$apk"
python3 tool/release_inventory.py "$apk" > "$out/components.cdx.json"
sha256sum "$apk" > "$out/SHA256SUMS"
if [[ -n "${1-}" ]]; then cmp "$apk" "$1"; fi
