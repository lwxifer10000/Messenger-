"""Verify native payloads of local Android builds before signing."""
import argparse
from zipfile import ZIP_STORED, ZipFile

from verify_signed_update import LIBS, check_elf, require


def verify(apk, architectures):
    required = LIBS | {"libdartjni.so", "libopus.so", "libfzx.so"}
    with ZipFile(apk) as archive:
        files = {abi: set() for abi in architectures}
        for entry in archive.infolist():
            if not entry.filename.startswith("lib/") or not entry.filename.endswith(".so"):
                continue
            _, abi, name = entry.filename.split("/")
            require(entry.compress_type == ZIP_STORED, f"Native library requires extraction: {entry.filename}")
            require(abi in files and name not in files[abi], f"Unexpected library: {entry.filename}")
            with archive.open(entry) as stream:
                check_elf(stream, entry.filename, abi=abi)
            files[abi].add(name)
        for abi, names in files.items():
            require(required <= names, f"{abi} missing {sorted(required - names)}")
            print(f"{abi}: {len(names)} libraries verified")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk")
    parser.add_argument("abi", choices=["arm64-v8a", "x86_64"], nargs="+")
    args = parser.parse_args()
    verify(args.apk, args.abi)
