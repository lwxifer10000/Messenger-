#!/usr/bin/env bash
# Run from the repository root. Download into the ignored build directory.
set -euo pipefail
sums="$PWD/tool/native/dependencies.sha256"
mkdir -p build/native/deps
cd build/native/deps
fetch() {
  path="$1"
  case "$1" in
    org/signal/*) base=https://build-artifacts.signal.org/libraries/maven ;;
    androidx*|com/android*) base=https://dl.google.com/dl/android/maven2 ;;
    *) base=https://repo.maven.apache.org/maven2 ;;
  esac
  fname=${path##*/}
  if ! test -s "$fname"; then
   curl -fLsS --max-time 100 "$base/$path" -o "$fname"
  fi
  grep -F "  $fname" "$sums" | sha256sum --check
  case "$fname" in
    android-prefixed-*.aar) unzip -p "$fname" libs/shadow-all.jar > "${fname%.aar}.jar" ;;
    *.aar) unzip -p "$fname" classes.jar > "${fname%.aar}.jar" ;;
  esac
  echo "ready $fname"
}
for mod in kotlin-compiler kotlin-stdlib kotlin-script-runtime kotlin-reflect; do fetch org/jetbrains/kotlin/$mod/2.3.20/$mod-2.3.20.jar; done
fetch org/jetbrains/kotlinx/kotlinx-coroutines-core-jvm/1.10.2/kotlinx-coroutines-core-jvm-1.10.2.jar
fetch org/jetbrains/annotations/24.1.0/annotations-24.1.0.jar
fetch org/signal/libsignal-client/0.108.5/libsignal-client-0.108.5.jar
fetch io/github/webrtc-sdk/android-prefixed/150.7871.10/android-prefixed-150.7871.10.aar
fetch com/android/tools/r8/9.3.16/r8-9.3.16.jar
fetch androidx/biometric/biometric/1.1.0/biometric-1.1.0.aar
fetch androidx/core/core/1.18.0/core-1.18.0.aar
fetch androidx/core/core-ktx/1.18.0/core-ktx-1.18.0.aar
fetch org/bouncycastle/bcprov-jdk15to18/1.87/bcprov-jdk15to18-1.87.jar
fetch androidx/fragment/fragment/1.8.9/fragment-1.8.9.aar
fetch androidx/activity/activity/1.10.1/activity-1.10.1.aar
fetch androidx/lifecycle/lifecycle-common-jvm/2.8.7/lifecycle-common-jvm-2.8.7.jar
fetch androidx/lifecycle/lifecycle-viewmodel-android/2.8.7/lifecycle-viewmodel-android-2.8.7.aar
fetch androidx/lifecycle/lifecycle-viewmodel-savedstate/2.8.7/lifecycle-viewmodel-savedstate-2.8.7.aar
fetch androidx/savedstate/savedstate/1.2.1/savedstate-1.2.1.aar
fetch junit/junit/4.13.2/junit-4.13.2.jar
fetch org/hamcrest/hamcrest-core/1.3/hamcrest-core-1.3.jar
fetch org/eclipse/jdt/ecj/3.39.0/ecj-3.39.0.jar
fetch org/robolectric/android-all/16-robolectric-13921718/android-all-16-robolectric-13921718.jar
