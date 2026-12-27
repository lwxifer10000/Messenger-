#!/usr/bin/env bash
set -euo pipefail
cd "$1"
fetch() {
  curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 "$1" -o "$3"
  echo "$2  $3" | sha256sum -c -
}
fetch 'https://github.com/simplex-chat/simplex-chat/releases/download/v7.1.7/simplex-desktop-ubuntu-24_04-x86_64.deb' '0ad9e5a8240c0317dc8751bca1eae41ebcae37bfbfe002f691bb1bdab60082f1' desktop.deb
fetch 'https://github.com/simplex-chat/simplexmq/releases/download/v7.2.0/smp-server-ubuntu-24_04-x86-64' '10d61424366ef4070fc956e99f48d79b27f6342851d0c88f176d604ea2103563' smp
fetch 'https://github.com/simplex-chat/simplexmq/releases/download/v7.2.0/xftp-server-ubuntu-24_04-x86-64' '8c8a9f9c763adbbf6ac54a9554e1eecb7a7637bad11c7585a98122647a3c9cbb' xftp
chmod +x smp xftp
dpkg-deb -x desktop.deb desktop
if ! find desktop -name libsimplex.so | grep -q .; then
  python3 - <<'PY'
from pathlib import Path
from zipfile import ZipFile
for jar in Path('desktop').rglob('*.jar'):
    with ZipFile(jar) as arc:
        for name in arc.namelist():
            if name.endswith('libsimplex.so') and 'arm' not in name and 'aarch' not in name:
                print(jar.name, name)
                Path('libsimplex.so').write_bytes(arc.read(name))
                raise SystemExit(0)
raise SystemExit('Missing native library')
PY
fi
find . -name libsimplex.so -exec file {} \;
