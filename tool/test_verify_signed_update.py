from io import BytesIO
import struct
import unittest

from verify_signed_update import check_elf, review_permissions


def library(align=16384, address=0, arch=183, kind=1):
    header = bytearray(64)
    header[:6] = b"\x7fELF\x02\x01"
    struct.pack_into("<H", header, 18, arch)
    struct.pack_into("<Q", header, 32, len(header))
    struct.pack_into("<HH", header, 54, 56, 1)
    return header + struct.pack("<IIQQQQQQ", kind, 0, 0, address, 0, 0, 0, align)


class PermissionReview(unittest.TestCase):
    def test_direct_lan_upgrade(self):
        old = {"android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS", "android.permission.INTERNET"}
        current = {"android.permission.ACCESS_LOCAL_NETWORK", "android.permission.INTERNET"}
        review_permissions(6779, 6780, old, current)
        for build, candidate in [(6780, current | old), (6780, current | {"android.permission.CAMERA"}),
                                 (6780, current - old), (6781, current)]:
            with self.assertRaises(ValueError):
                review_permissions(6779, build, old, candidate)

    def test_live_service_only(self):
        old = {"android.permission.ACCESS_FINE_LOCATION"}
        current = old | {"android.permission.FOREGROUND_SERVICE_LOCATION"}
        review_permissions(6755, 6756, old, current)
        for build, candidate in [(6756, current | {"android.permission.ACCESS_BACKGROUND_LOCATION"}),
                                 (6756, current - old), (6756, old), (6757, current)]:
            with self.assertRaises(ValueError):
                review_permissions(6755, build, old, candidate)

    def test_scoped_service_types(self):
        old = {"android.permission.CAMERA"}
        current = old | {"android.permission.FOREGROUND_SERVICE_CAMERA",
                         "android.permission.FOREGROUND_SERVICE_SPECIAL_USE"}
        review_permissions(6713, 6714, old, current)
        for build, candidate in [(6714, current | {"android.permission.READ_CONTACTS"}),
                                 (6714, current - old), (6714, old), (6715, current)]:
            with self.assertRaises(ValueError):
                review_permissions(6713, build, old, candidate)


class ElfAlignment(unittest.TestCase):
    def test_android_arm64(self):
        for align in (16384, 65536):
            check_elf(BytesIO(library(align)), "valid.so")

    def test_architecture_is_explicit(self):
        check_elf(BytesIO(library(arch=62)), "desktop.so", abi="x86_64")
        for abi in ("x86_64", "unknown"):
            with self.assertRaises(ValueError):
                check_elf(BytesIO(library()), "arm.so", abi=abi)

    def test_invalid_load_or_header(self):
        for case in (library(4096), library(32767), library(address=1), library(arch=62),
                     library(kind=0), library()[:-1], b""):
            with self.subTest(case=case), self.assertRaises(ValueError):
                check_elf(BytesIO(case), "bad.so")


if __name__ == "__main__":
    unittest.main()
