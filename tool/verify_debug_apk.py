"""Check an ARM64 Flutter Debug APK against the matching compiler output."""
import argparse
from pathlib import Path
import subprocess
from zipfile import ZipFile

from release_inventory import digest

KERNEL = "assets/flutter_assets/kernel_blob.bin"
MAGIC = bytes.fromhex("90abcdef")


def check_debug_kernel(archive, reference):
    if archive.namelist().count(KERNEL) != 1:
        raise ValueError("Missing or duplicate Dart kernel")
    if reference.read(4) != MAGIC:
        raise ValueError("Expected a complete Dart kernel from the debug compiler")
    reference.seek(0)
    with archive.open(KERNEL) as blob:
        if digest(blob) != digest(reference):
            raise ValueError("Packaged Dart kernel does not match compiler output")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    parser.add_argument("dill", type=Path, help="app.dill from the same Debug build")
    args = parser.parse_args()
    subprocess.run(["apksigner", "verify", str(args.apk)], check=True)
    metadata = subprocess.check_output(["aapt2", "dump", "badging", str(args.apk)], text=True)
    if not {"application-debuggable", "native-code: 'arm64-v8a'"} <= set(metadata.splitlines()):
        raise ValueError("Expected a debuggable ARM64 package")
    with ZipFile(args.apk) as archive, args.dill.open("rb") as reference:
        check_debug_kernel(archive, reference)
        if archive.testzip() is not None:
            raise ValueError("Damaged Debug APK")
        print(f"Verified Debug APK, {archive.getinfo(KERNEL).file_size} kernel bytes")


if __name__ == "__main__":
    main()
