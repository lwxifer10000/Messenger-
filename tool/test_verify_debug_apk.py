from io import BytesIO
import unittest
from zipfile import ZipFile

from verify_debug_apk import check_debug_kernel, KERNEL, MAGIC


class DebugKernel(unittest.TestCase):
    def verify(self, actual, source):
        data = BytesIO()
        with ZipFile(data, "w") as archive:
            if actual is not None:
                archive.writestr(KERNEL, actual)
        with ZipFile(data) as archive:
            check_debug_kernel(archive, BytesIO(source))

    def test_exact_kernel(self):
        self.verify(MAGIC + b"payload", MAGIC + b"payload")

    def test_missing_empty_both_truncated_or_stale(self):
        good = MAGIC + b"payload"
        for kernel, source in ((None, good), (b"", good), (b"", b""),
                               (good[:-1], good), (MAGIC + b"changed", good)):
            with self.subTest(kernel=kernel), self.assertRaises(ValueError):
                self.verify(kernel, source)
