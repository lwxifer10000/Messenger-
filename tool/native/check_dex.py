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


def sender_chain_methods(data):
    """Compare the app's DEX references with libsignal's encoded methods."""
    def u32(p):
        return unpack_from('<I', data, p)[0]

    def text(index):
        p = u32(u32(60) + 4 * index)
        while data[p] & 128:
            p += 1
        return data[p + 1:data.index(b'\0', p + 1)]

    def descriptor(index):
        return text(u32(u32(68) + 4 * index))

    def leb():
        nonlocal offset
        value = shift = 0
        while True:
            byte = data[offset]
            offset += 1
            value |= (byte & 127) << shift
            if byte < 128:
                return value
            shift += 7

    owner = b'Lorg/signal/libsignal/protocol/state/SessionRecord;'
    if owner not in data:
        return set(), set()
    signatures = {}
    for i in range(u32(88)):
        cls, proto, name = unpack_from('<HHI', data, u32(92) + 8 * i)
        if text(name) != b'hasSenderChain' or descriptor(cls) != owner:
            continue
        p = u32(76) + 12 * proto
        args = u32(p + 8)
        params = unpack_from('<' + 'H' * u32(args), data, args + 4) if args else ()
        signatures[i] = (tuple(map(descriptor, params)), descriptor(u32(p + 4)))

    for i in range(u32(96)):
        p = u32(100) + 32 * i
        if descriptor(u32(p)) != owner:
            continue
        offset = u32(p + 24)
        static, instance, direct, virtual = leb(), leb(), leb(), leb()
        for _ in range(static + instance):
            leb()
            leb()
        methods = set()
        for count in (direct, virtual):
            index = 0
            for _ in range(count):
                index += leb()
                leb()
                leb()
                if index in signatures:
                    methods.add(signatures[index])
        return set(signatures.values()), methods
    return set(signatures.values()), set()


def check(apk, dex):
    found = set()
    app, references = classes(Path(dex).read_bytes())
    required, _ = sender_chain_methods(Path(dex).read_bytes())
    available = set()
    with zipfile.ZipFile(apk) as archive:
        assert archive.read('classes6.dex') == Path(dex).read_bytes()
        for name in archive.namelist():
            if name.endswith('.dex'):
                data = archive.read(name)
                definitions, _ = classes(data)
                available.update(sender_chain_methods(data)[1])
                assert not found.intersection(definitions), name
                found.update(definitions)
    assert required and required <= available, ('SessionRecord.hasSenderChain', required, available)
    print('SessionRecord.hasSenderChain resolved:', required)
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
