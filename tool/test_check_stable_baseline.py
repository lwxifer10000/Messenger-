import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from zipfile import ZipFile
from check_stable_baseline import BASELINE, verify_badging, verify_archive

BASE = json.loads(BASELINE.read_text())
BADGING = "\n".join([
    "package: name='org.meshchat.messenger.stable' versionCode='6833' versionName='0.66.233'",
    "minSdkVersion:'31'", "targetSdkVersion:'37'", "native-code: 'arm64-v8a'",
    *(f"uses-permission: name='{name}'" for name in BASE["permissions"]),
])


class StableBaseline(unittest.TestCase):
    def test_permission_and_identity_fail_closed(self):
        self.assertEqual(len(BASE["permissions"]), 35)
        verify_badging(BADGING, BASE)
        verify_badging(BADGING.replace("minSdkVersion", "sdkVersion"), BASE)
        for bad in (BADGING + "\nuses-permission: name='android.permission.READ_CONTACTS'",
                    BADGING.replace(BASE["permissions"][0], "different"),
                    BADGING.replace("org.meshchat.messenger.stable", "other"),
                    BADGING + "\napplication-debuggable",
                    BADGING.replace("arm64-v8a", "x86_64"),
                    BADGING.replace("minSdkVersion:'31'", "minSdkVersion:'30'"),
                    BADGING.replace("targetSdkVersion:'37'", "targetSdkVersion:'38'")):
            with self.subTest(bad=bad[-100:]), self.assertRaises(ValueError):
                verify_badging(bad, BASE)

    def test_transport_hashes_and_legacy_libraries(self):
        with tempfile.TemporaryDirectory() as directory:
            apk = Path(directory) / "app.apk"
            content = {"lib/arm64-v8a/libsimplex.so": b"smp",
                       "lib/arm64-v8a/libtor.so": b"tor"}
            baseline = dict(BASE, transports={name: hashlib.sha256(data).hexdigest()
                                              for name, data in content.items()})
            def write(entries):
                with ZipFile(apk, "w") as z:
                    for name, data in entries.items():
                        z.writestr(name, data)
            write(content)
            verify_archive(apk, baseline)
            for bad in (dict(content, **{"lib/arm64-v8a/libtor.so": b"modified"}),
                        {"lib/arm64-v8a/libtor.so": b"tor"},
                        dict(content, **{"lib/arm64-v8a/libirohdart_ffi.so": b"legacy"})):
                write(bad)
                with self.assertRaises(ValueError):
                    verify_archive(apk, baseline)
