import json
import struct
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

from check_rtc_jni import BASELINE, JNIZERO, definitions, verify


def dex(names, defined):
    # Minimal standalone DEX tables for the parser. Other names may exist as
    # strings/types but not class definitions, which must not satisfy the gate.
    n = len(names)
    st = 112
    ty = st + n * 4
    cl = ty + n * 4
    data = bytearray(cl + len(defined) * 32)
    data[:8] = b"dex\n035\0"
    struct.pack_into("<I", data, 40, 0x12345678)
    struct.pack_into("<4I", data, 56, n, st, n, ty)
    struct.pack_into("<2I", data, 96, len(defined), cl)
    for i, name in enumerate(names):
        struct.pack_into("<I", data, st + i * 4, len(data))
        struct.pack_into("<I", data, ty + i * 4, i)
        data += bytes([len(name)]) + name.encode() + b"\0"
    for i, index in enumerate(defined):
        struct.pack_into("<I", data, cl + i * 32, index)
    struct.pack_into("<I", data, 32, len(data))
    return bytes(data)


class RtcJniGate(unittest.TestCase):
    def test_inventory(self):
        names = json.loads(BASELINE.read_text())["classes"]
        self.assertEqual(len(names), 441)
        self.assertEqual(len(set(names)), len(names))
        self.assertEqual(sum(n.startswith("Llivekit/org/jni_zero/") for n in names), 22)
        self.assertIn(JNIZERO, names)

    def test_definitions_not_strings(self):
        helper = "Llivekit/org/jni_zero/CommonApis;"
        self.assertEqual(definitions(dex([JNIZERO, helper], [1])), {helper})
        self.assertEqual(definitions(dex([JNIZERO, helper], [0, 1])), {JNIZERO, helper})
        with self.assertRaises(ValueError):
            definitions(dex([JNIZERO], [0])[:-1])

    def test_apk_gate_fails_closed(self):
        helper = "Llivekit/org/jni_zero/CommonApis;"
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "app.apk"
            inv = {"classes": [JNIZERO, helper]}
            def write(defined, native=True, duplicate=False):
                with ZipFile(p, "w") as z:
                    z.writestr("classes.dex", dex([JNIZERO, helper], defined))
                    if native:
                        z.writestr("lib/arm64-v8a/liblkjingle_peerconnection_so.so", b"fixture")
                    if duplicate:
                        z.writestr("classes2.dex", dex([JNIZERO], [0]))
            write([0, 1])
            self.assertEqual(verify(p, inv), 2)
            for args in (([1],), ([0, 1], False), ([0, 1], True, True)):
                write(*args)
                with self.assertRaises(ValueError):
                    verify(p, inv)
