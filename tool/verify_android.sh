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
grep -Fxq 'distributionSha256Sum=553c78f50dafcd54d65b9a444649057857469edf836431389695608536d6b746' android/gradle/wrapper/gradle-wrapper.properties
python3 tool/check_no_telephony.py
python3 -B -m unittest discover -s tool -p 'test_*.py'
[[ "${1-}" == --preflight ]] && exit 0
java -version 2>&1 | grep -E 'version "21[.]'
if ! javac -version 2>&1 | grep -E '^javac 21([.]|$)'; then
    echo "Install the full JDK 21 and point JAVA_HOME and PATH at it." >&2
    exit 1
fi
flutter --version --machine | python3 -c 'import json,sys
if json.load(sys.stdin)["frameworkRevision"] != "ae9b586f34a8443573f82ef57c3bf914a908cbf7":
    sys.exit("Use Flutter 3.50.1")'
[[ "${1-}" == --check-tools ]] && exit 0
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed .
dart analyze lib test tool
flutter test --no-pub
flutter test --no-pub tool/*test.dart
flutter build apk --release --flavor full --target-platform android-arm64 --no-pub
out=build/app/outputs/flutter-apk
apk="$out/app-full-release.apk"
test -s "$apk"
python3 tool/check_native_abis.py "$apk" arm64-v8a
(cd android && ./gradlew --no-daemon -Ptarget-platform=android-arm64 :app:testFullReleaseUnitTest :app:lintFullRelease)
(cd android && ./gradlew --no-daemon -Ptarget-platform=android-arm64 :app:dependencies --configuration fullReleaseRuntimeClasspath) > "$out/runtime.txt"
if grep -q ' FAILED' "$out/runtime.txt"; then exit 1; fi
manifest=build/app/intermediates/packaged_manifests/fullRelease/processFullReleaseManifestForPackage/AndroidManifest.xml
python3 tool/check_no_telephony.py "$manifest" "$apk"
python3 tool/release_inventory.py "$apk" --runtime "$out/runtime.txt" > "$out/components.cdx.json"
sha256sum "$apk" > "$out/SHA256SUMS"
if [[ -n "${1-}" ]]; then cmp "$apk" "$1"; fi
