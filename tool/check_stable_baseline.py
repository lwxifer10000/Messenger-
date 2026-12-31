"""Read-only Stable regression gate, anchored to the verified 0.66.232 release.

No device data, credentials or network access. Updating the reviewed baseline
requires an explicit source change and a new review, not CI-generated values.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parent
BASELINE = ROOT / "stable_security_baseline.json"
LEGACY = {"libgojni.so", "libnostr_sdk_ffi.so", "libjnidispatch.so",
          "libirohdart_ffi.so", "libsession_util.so", "libsignal_jni_testing.so"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def verify_badging(badging, baseline):
    package = re.search(r"^package: name='([^']+)'", badging, re.M)
    require(package and package[1] == baseline["package"], "Stable package changed")
    require("application-debuggable" not in badging, "Debuggable release")
    require("native-code: 'arm64-v8a'" in badging.splitlines(), "Unexpected ABI")
    for field, key in ((r"(?:minSdkVersion|sdkVersion)", "min_sdk"),
                       ("targetSdkVersion", "target_sdk")):
        match = re.search(rf"^{field}:'(\d+)'$", badging, re.M)
        # Raising the minimum OS is a reviewed product decision; changing the
        # target also requires a review of Android permission behaviour.
        require(match and int(match[1]) == baseline[key], f"{field} changed")
    current = set(re.findall(r"^uses-permission(?:-sdk-\d+)?: name='([^']+)'",
                             badging, re.M))
    expected = set(baseline["permissions"])
    require(expected and current == expected,
            f"Permission delta: added={sorted(current-expected)} removed={sorted(expected-current)}")


def verify_archive(path, baseline):
    with ZipFile(path) as apk:
        names = apk.namelist()
        require(len(names) == len(set(names)), "Duplicate ZIP entries")
        require(not any(name.rsplit("/", 1)[-1] in LEGACY for name in names),
                "Legacy transport or test JNI library included")
        for name, expected in baseline["transports"].items():
            require(name in names, f"Missing reviewed transport: {name}")
            digest = hashlib.sha256()
            with apk.open(name) as source:
                for chunk in iter(lambda: source.read(1024 * 1024), b""):
                    digest.update(chunk)
            require(digest.hexdigest() == expected, f"Transport bytes changed: {name}")


def verify(path, baseline):
    badging = subprocess.check_output(["aapt2", "dump", "badging", str(path)], text=True)
    verify_badging(badging, baseline)
    verify_archive(path, baseline)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    args = parser.parse_args()
    baseline = json.loads(BASELINE.read_text())
    verify(args.apk, baseline)
    print(f"Stable security baseline {baseline['reference']} verified: "
          f"{len(baseline['permissions'])} unchanged permissions; pinned SimpleX and Tor")
