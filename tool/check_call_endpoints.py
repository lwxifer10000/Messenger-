"""Reject hardcoded public call discovery endpoints in shipped Android/Dart code."""
import re
import sys
import zipfile

BANNED = (b'stun.cloudflare.com', b'stunserver2025.stunprotocol.org',
          b'turn.cloudflare.com', b'rtc.live.cloudflare.com')
PUBLIC_STUN = re.compile(rb'(?:stun|turn)s?:(?://)?(?:[a-z0-9.-]+|\[[0-9a-f:]+\]):[0-9]{1,5}')

def check(path):
    dex = dart = False
    with zipfile.ZipFile(path) as apk:
        for name in apk.namelist():
            if re.fullmatch(r'classes\d*\.dex', name):
                dex = True
            elif name.endswith('/libapp.so'):
                dart = True
            elif not name.endswith('.so'):
                continue
            data = apk.read(name).lower()
            if any(host in data for host in BANNED) or PUBLIC_STUN.search(data):
                raise ValueError(f'embedded call discovery endpoint in {name}')
    if not dex or not dart:
        raise ValueError('missing Android or Flutter code')

if __name__ == '__main__':
    check(sys.argv[1])
    print('Call endpoint checks passed')
