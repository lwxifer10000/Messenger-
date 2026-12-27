"""Verify a signed Messenger ARM64 APK against this checkout and the last trusted APK.

Requires aapt2, apksigner and zipalign from Android Build Tools on PATH.
Takes public APKs only. No signing material or network access is needed.
"""

import argparse
from pathlib import Path
import re
import struct
import subprocess
from zipfile import ZipFile

from check_no_telephony import BLOCKED, check_apk
from release_inventory import digest

ROOT = Path(__file__).resolve().parents[1]
APP = "org.meshchat.messenger"
LIBS = {"libapp.so", "libflutter.so", "libsignal_jni.so",
        "liblkjingle_peerconnection_so.so"}


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def check_elf(stream, name, *, abi="arm64-v8a"):
    """The ZIP alignment check alone does not cover ELF load segments."""
    header = stream.read(64)
    require(len(header) == 64 and header[:6] == b"\x7fELF\x02\x01",
            f"Expected a 64-bit little-endian ELF: {name}")
    machine = {"arm64-v8a": 183, "x86_64": 62}.get(abi)
    require(machine is not None and struct.unpack_from("<H", header, 18)[0] == machine,
            f"Expected {abi}: {name}")
    offset = struct.unpack_from("<Q", header, 32)[0]
    size, count = struct.unpack_from("<HH", header, 54)
    require(64 <= offset <= 65536 and size == 56 and 0 < count <= 1024,
            f"Invalid program headers: {name}")
    stream.read(offset - len(header))
    loads = 0
    for _ in range(count):
        raw = stream.read(size)
        require(len(raw) == size, f"Truncated program header: {name}")
        kind, _, pos, address, _, _, _, align = struct.unpack("<IIQQQQQQ", raw)
        if kind == 1:  # PT_LOAD
            loads += 1
            require(align >= 16384 and align & (align - 1) == 0
                    and (pos - address) % align == 0, f"Invalid 16 KiB alignment: {name}")
    require(loads, f"No loadable segments: {name}")


def signer_digest(verified_output):
    # Parse only after apksigner verify has returned a successful exit code.
    counts = re.findall(r"^Number of signers: (.*)$", verified_output, re.M)
    require(not counts or counts == ["1"], "Expected one verified APK signer")
    lines = [line for line in verified_output.splitlines()
             if "certificate SHA-256 digest:" in line]
    require(len(lines) == 1, "Missing or ambiguous certificate digest")
    match = re.fullmatch(
        r"(Signer #1|V3\.[012] Signer:) certificate SHA-256 digest: ([0-9a-f]{64})",
        lines[0])
    require(match and (counts or match[1] == "Signer #1"), "Unsupported signer format")
    return match[2]


def describe(apk):
    cert = subprocess.check_output(
        ["apksigner", "verify", "--verbose", "--print-certs", str(apk)], text=True)
    signer = signer_digest(cert)
    info = subprocess.check_output(["aapt2", "dump", "badging", str(apk)], text=True)
    package = re.search(r"^package: name='([^']+)' versionCode='(\d+)' versionName='([^']+)'", info, re.M)
    require(package and package[1] == APP, "Unexpected application ID")
    require("application-debuggable" not in info, "Debuggable release")
    require("native-code: 'arm64-v8a'" in info.splitlines(), "Unexpected ABI")
    permissions = set(re.findall(r"^uses-permission(?:-sdk-\d+)?: name='([^']+)'", info, re.M))
    require(permissions, "Cannot read permissions")
    require(not {p.split(".")[-1] for p in permissions} & BLOCKED, "Carrier or contacts permission")
    return signer, int(package[2]), package[3], permissions


def review_permissions(old_build, build, previous, current):
    added = current - previous
    if (old_build, build) == (6713, 6714):
        # Only the two declared foreground service types were reviewed.
        # Neither grants runtime camera or microphone access.
        expected = {"android.permission.FOREGROUND_SERVICE_CAMERA",
                    "android.permission.FOREGROUND_SERVICE_SPECIAL_USE"}
        require(added == expected and previous <= current,
                f"Unexpected 6714 permission delta: {sorted(current ^ previous)}")
    elif (old_build, build) == (6755, 6756):
        # Android 14+ requires this type for a user-started GPS service.
        # It grants neither GPS access nor ACCESS_BACKGROUND_LOCATION.
        require(current == previous | {"android.permission.FOREGROUND_SERVICE_LOCATION"}
                and "android.permission.ACCESS_FINE_LOCATION" in previous
                and "android.permission.ACCESS_BACKGROUND_LOCATION" not in current,
                f"Unexpected 6756 permission delta: {sorted(current ^ previous)}")
    elif (old_build, build) == (6779, 6780):
        # Android 17 gates direct LAN connections behind this runtime permission.
        require(added == {"android.permission.ACCESS_LOCAL_NETWORK"}
                and previous - current == {"android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"},
                f"Unexpected 6780 permission delta: {sorted(current ^ previous)}")
    else:
        require(not added, f"Review added permissions: {sorted(added)}")


def verify(previous, candidate):
    old_signer, old_build, _, old_permissions = describe(previous)
    signer, build, version, permissions = describe(candidate)
    require(signer == old_signer, "Signing certificate changed")
    require(build > old_build, "Not an upgrade")
    expected = re.search(r"^version: (\S+)$", (ROOT / "pubspec.yaml").read_text(), re.M)[1]
    require(f"{version}+{build}" == expected, "APK version differs from pubspec")
    review_permissions(old_build, build, old_permissions, permissions)
    print(f"Added permissions {sorted(permissions-old_permissions)}")
    subprocess.run(["zipalign", "-c", "-P", "16", "4", str(candidate)], check=True)
    with ZipFile(candidate) as z:
        names = set(z.namelist())
        require(len(names) == len(z.namelist()), "Duplicate ZIP entries")
        require(z.testzip() is None, "Corrupt ZIP entry")
        require("classes.dex" in names, "Missing application dex")
        removed = {"libsimplex.so", "libtor.so", "libgojni.so", "libnostr_sdk_ffi.so", "libjnidispatch.so"}
        require(not any(name.split('/')[-1] in removed for name in names), "Legacy transport packaged")
        required = {"lib/arm64-v8a/" + lib for lib in LIBS}
        if build <= 6714:
            required.add("lib/arm64-v8a/libsession_util.so")
        else:
            require("lib/arm64-v8a/libsession_util.so" not in names, "Obsolete Session SDK")
        require(required <= names, f"Missing libraries: {sorted(required-names)}")
        require(not any("libsignal_jni_testing" in name for name in names), "Test library included")
        for name in sorted(names):
            if name.startswith("lib/") and name.endswith(".so"):
                with z.open(name) as stream:
                    check_elf(stream, name)
    check_apk(candidate)
    print(f"{APP} {version}+{build} upgrades {old_build}")
    print(f"Signer SHA-256 {signer}")
    print(f"Removed permissions {sorted(old_permissions-permissions)}")
    with candidate.open("rb") as f:
        print(f"{digest(f)}  {candidate.name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trusted_previous", type=Path)
    parser.add_argument("candidate", type=Path)
    args = parser.parse_args()
    verify(args.trusted_previous, args.candidate)
