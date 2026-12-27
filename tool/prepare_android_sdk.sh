#!/usr/bin/env bash
# Provision the same Android components on a fresh machine, without
# overwriting local.properties or implicitly accepting SDK licences.
set -euo pipefail
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
if [[ -z "$sdk" ]]; then
    echo "Set ANDROID_HOME to the Android SDK directory." >&2
    exit 1
fi
manager="$sdk/cmdline-tools/latest/bin/sdkmanager"
if [[ ! -x "$manager" ]]; then
    manager=$(command -v sdkmanager) || {
        echo "Install Android command-line tools under $sdk/cmdline-tools/latest." >&2
        exit 1
    }
fi
packages=(platform-tools 'platforms;android-37.0' 'build-tools;36.0.0' 'cmake;3.22.1' 'ndk;28.2.13676358')
case "${1:-}" in
    '') "$manager" --sdk_root="$sdk" "${packages[@]}" ;;
    --check) ;;
    *) echo "Usage: $0 [--check]" >&2; exit 2 ;;
esac
for file in platforms/android-37.0/android.jar build-tools/36.0.0/aapt2 platform-tools/adb cmake/3.22.1/bin/cmake ndk/28.2.13676358/source.properties; do
    if [[ ! -s "$sdk/$file" ]]; then
        echo "Missing $sdk/$file" >&2
        exit 1
    fi
done
"$sdk/build-tools/36.0.0/aapt2" version
"$sdk/platform-tools/adb" version
"$sdk/cmake/3.22.1/bin/cmake" --version
