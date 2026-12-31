"""Verify retained WebRTC/JNI class definitions (not just strings) in a Release APK.

The checked-in inventory comes from the pinned WebRTC AAR's shadow-all.jar.
Requires a reviewed inventory when the dependency is deliberately updated.
"""
import argparse
import json
from pathlib import Path
import re
import struct
from zipfile import ZipFile

BASELINE = Path(__file__).with_name("webrtc_jni_baseline.json")
PREFIXES = ("Llivekit/org/webrtc/", "Llivekit/org/jni_zero/")
JNIZERO = "Llivekit/org/jni_zero/JniZero;"


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def definitions(data):
    require(len(data) >= 112 and re.fullmatch(rb"dex\n\d{3}\0", data[:8]),
            "Invalid DEX header")
    u32 = lambda pos: struct.unpack_from("<I", data, pos)[0]
    require(u32(32) == len(data), "Inconsistent DEX file size")
    # Standard standalone DEX only; no compact or concatenated container.
    require(u32(40) == 0x12345678, "Unsupported DEX byte order")
    strings, string_off, types, type_off = struct.unpack_from("<4I", data, 56)
    count, class_off = struct.unpack_from("<2I", data, 96)
    for size, offset, width in ((strings, string_off, 4), (types, type_off, 4),
                                (count, class_off, 32)):
        require(size == 0 or 112 <= offset <= len(data) - size * width,
                "Invalid DEX table bounds")

    def descriptor(index):
        require(index < types, "Invalid type index")
        name = u32(type_off + 4 * index)
        require(name < strings, "Invalid string index")
        pos = u32(string_off + 4 * name)
        require(112 <= pos < len(data), "Invalid string offset")
        for _ in range(5):  # ULEB128 UTF-16 length
            require(pos < len(data), "Truncated DEX string")
            byte = data[pos]
            pos += 1
            if byte < 128:
                break
        else:
            raise ValueError("Invalid DEX string length")
        end = data.find(b"\0", pos)
        require(end >= 0, "Unterminated DEX string")
        return data[pos:end].decode("utf-8", errors="replace")

    found = set()
    for i in range(count):
        name = descriptor(u32(class_off + i * 32))
        if name.startswith(PREFIXES):
            require(name not in found, "Duplicate WebRTC class definition")
            found.add(name)
    return found


def verify(apk, inventory):
    names = inventory["classes"]
    expected = set(names)
    require(JNIZERO in expected and len(expected) == len(names)
            and all(name.startswith(PREFIXES) and name.endswith(";") for name in expected),
            "Invalid reviewed WebRTC inventory")
    found = set()
    with ZipFile(apk) as z:
        dex = [n for n in z.namelist() if re.fullmatch(r"classes(?:[2-9]|[1-9]\d+)?\.dex", n)]
        require("classes.dex" in dex and len(dex) == len(set(dex)), "Missing/duplicate DEX")
        for name in dex:
            classes = definitions(z.read(name))
            require(not (found & classes), "Duplicate WebRTC classes across DEX files")
            found.update(classes)
        require(any(re.fullmatch(r"lib/(arm64-v8a|x86_64)/liblkjingle_peerconnection_so\.so", n)
                    for n in z.namelist()), "Missing WebRTC native library")
    missing = expected - found
    require(not missing, f"Missing {len(missing)} WebRTC JNI class definitions: {sorted(missing)}")
    return len(expected)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    args = parser.parse_args()
    inventory = json.loads(BASELINE.read_text())
    print(f"Verified {verify(args.apk, inventory)} reviewed WebRTC/JNI class definitions")
