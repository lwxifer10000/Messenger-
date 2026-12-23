import hashlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

import ci_reuse_arm64 as ci


class ReuseTest(unittest.TestCase):
    def test_only_modified_snapshots(self):
        image = b'M\0test/goldens/settings-network-dark.png\0'
        self.assertTrue(ci.snapshots_only(image * 2))
        for change in (b'', image[:-1], image.replace(b'M', b'A'),
                       image.replace(b'M', b'T'), image.replace(b'M', b'D'),
                       image + b'M\0pubspec.yaml\0', image + b'M\0lib/main.dart\0',
                       image.replace(b'.png', b'.dart'), image.replace(b'goldens', b'other')):
            self.assertFalse(ci.snapshots_only(change))

    def test_provenance(self):
        run = dict(head_sha='abc', head_branch='build/messenger-ci', status='completed',
                   conclusion='success', head_repository=dict(full_name=ci.REPO), id=42)
        artifact = dict(name=ci.NAME, expired=False, workflow_run=dict(head_sha='abc', id=42))
        def lookup(r, a):
            with patch.object(ci, 'api', side_effect=[dict(workflow_runs=[r]), dict(artifacts=[a])]):
                return ci.candidate('abc', 'build/messenger-ci')
        self.assertEqual(lookup(run, artifact), artifact)
        for override in [dict(head_branch='other'), dict(conclusion='failure'),
                         dict(head_sha='def'), dict(status='in_progress'),
                         dict(head_repository=dict(full_name='other/repo'))]:
            self.assertIsNone(lookup(run | override, artifact))
        for override in [dict(expired=True), dict(name='other'),
                         dict(workflow_run=dict(head_sha='def', id=42))]:
            self.assertIsNone(lookup(run, artifact | override))

    def test_exact_verified_archive(self):
        with tempfile.TemporaryDirectory() as tmp:
            src, dst = Path(tmp)/'archive', Path(tmp)/'apk'
            for name in ['../bad', ci.APK]:
                with zipfile.ZipFile(src, 'w') as z:
                    z.writestr(name, b'test')
                digest = 'sha256:' + hashlib.sha256(src.read_bytes()).hexdigest()
                with self.assertRaises(ValueError):
                    ci.extract(src, digest + 'a', dst)
                if name != ci.APK:
                    with self.assertRaises(ValueError):
                        ci.extract(src, digest, dst)
                    self.assertFalse(dst.exists())
            ci.extract(src, digest, dst)
            self.assertEqual(dst.read_bytes(), b'test')
