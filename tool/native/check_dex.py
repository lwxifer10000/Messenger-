"""Check class ownership and packaging of a Messenger test APK."""
from pathlib import Path
from struct import unpack_from
import sys
import zipfile


def classes(data):
    def number(offset):
        return unpack_from('<I', data, offset)[0]

    def name(index):
        string_id = number(number(68) + index * 4)
        offset = number(number(60) + string_id * 4)
        while data[offset] & 128:
            offset += 1
        return data[offset + 1:data.index(b'\0', offset + 1)]

    defined = {name(number(number(100) + i * 32)) for i in range(number(96))}
    return defined, {name(i) for i in range(number(64))}


def check(apk, dex):
    found = set()
    app, references = classes(Path(dex).read_bytes())
    with zipfile.ZipFile(apk) as archive:
        assert archive.read('classes6.dex') == Path(dex).read_bytes()
        for name in archive.namelist():
            if name.endswith('.dex'):
                definitions, _ = classes(archive.read(name))
                assert not found.intersection(definitions), name
                found.update(definitions)
    missing = {t for t in references - found if t.startswith((
        b'Landroidx/', b'Lio/', b'Lorg/signal/', b'Lkotlin/', b'Lkotlinx/'))}
    assert not missing, sorted(missing)
    for part in ('MainActivity', 'ChatLocationPlugin', 'bridge/RipploMeshPlugin',
                 'crypto/SignalCore', 'transport/lora/LoraTransport',
                 'platform/AppLock', 'update/UpdateEngine'):
        assert ('Lio/github/nahida4479/ripplo/' + part + ';').encode() in app
    print(len(app), 'rebuilt app classes,', len(found), 'unique DEX classes')


if __name__ == '__main__':
    check(sys.argv[1], sys.argv[2])
