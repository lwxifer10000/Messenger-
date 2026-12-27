#!/usr/bin/env bash
# A disposable certificate for one sideload-only test, never a production key.
set -euo pipefail
umask 077
export PATH="$(find "$ANDROID_HOME/build-tools" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -1):$PATH"
source_apk=build/app/outputs/flutter-apk/app-full-release.apk
file=Messenger-Iroh-0.66.183-test2-arm64-v8a.apk
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
aapt2 dump badging "$source_apk" > "$work/info"
grep -Fq "package: name='org.meshchat.messenger.iroh2.dev' versionCode='6783' versionName='0.66.183'" "$work/info"
grep -Fxq "native-code: 'arm64-v8a'" "$work/info"
if grep -q 'application-debuggable' "$work/info"; then exit 1; fi
if apksigner verify "$source_apk" >/dev/null 2>&1; then exit 1; fi
mkdir -p dist
export TEST_PASS="$(openssl rand -hex 32)"
keytool -genkeypair -alias iroh-test -keyalg RSA -keysize 3072 -validity 3650 \
  -storetype PKCS12 -keystore "$work/test.p12" -storepass:env TEST_PASS \
  -dname "CN=Messenger Iroh Disposable Test"
apksigner sign --ks "$work/test.p12" --ks-pass env:TEST_PASS --ks-key-alias iroh-test \
  --v4-signing-enabled false --out "dist/$file" "$source_apk"
keytool -exportcert -alias iroh-test -keystore "$work/test.p12" -storepass:env TEST_PASS -file "$work/cert.der"
cert=$(sha256sum "$work/cert.der" | cut -d' ' -f1)
unset TEST_PASS
apksigner verify --verbose --print-certs "dist/$file" | tee "$work/signer"
zipalign -c -P 16 4 "dist/$file"
python3 tool/inspect_iroh.py "dist/$file"
python3 - "$source_apk" "dist/$file" <<'PY'
import sys, zipfile, hashlib
sys.path.insert(0, 'tool')
from verify_signed_update import check_elf
with zipfile.ZipFile(sys.argv[2]) as archive:
    for name in archive.namelist():
        if name.startswith('lib/') and name.endswith('.so'):
            with archive.open(name) as stream:
                check_elf(stream, name)
print('All native libraries support 16 KiB ELF alignment')
def payload(path):
    with zipfile.ZipFile(path) as z:
        return {name: hashlib.sha256(z.read(name)).digest() for name in z.namelist()
                if not name.startswith('META-INF/')}
if payload(sys.argv[1]) != payload(sys.argv[2]):
    sys.exit('Packaging changed during signing')
PY
cd dist
sha256sum "$file" | tee SHA256SUMS.txt
grep -Fq "certificate SHA-256 digest: $cert" "$work/signer"
printf 'Test certificate SHA-256: %s\n' "$cert" > CERTIFICATE.txt
