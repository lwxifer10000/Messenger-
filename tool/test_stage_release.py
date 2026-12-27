import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from zipfile import ZipFile

import stage_release as release


class StagingTest(unittest.TestCase):
    def setUp(self):
        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        self.apk = Path(td.name) / 'signed.apk'
        self.sums = Path(td.name) / 'sums.txt'
        self.make(self.apk, b'tested', True)
        self.sha = 'a' * 40
        self.draft = dict(id=45, target_commitish=self.sha, tag_name='v1.0.0', body='abc')
        self.args = (None, self.apk, self.sums, 'build/messenger-stable', self.sha, 45)

    def make(self, path, code, signed=False):
        with ZipFile(path, 'w') as archive:
            archive.writestr('classes.dex', code)
            archive.writestr('META-INF/services/provider', b'entry')
            if signed:
                archive.writestr('META-INF/CERT.RSA', b'sig')

    def test_compare_payload(self):
        other = self.apk.with_name('other.apk')
        self.make(other, b'tested')
        self.assertEqual(release.payload(other), release.payload(self.apk))
        with ZipFile(other, 'a') as z:
            z.writestr('META-INF/services/other', b'new')
        self.assertNotEqual(release.payload(other), release.payload(self.apk))

    def test_forbidden_branch(self):
        with self.assertRaises(ValueError):
            release.stage(*self.args[:3], 'build/messenger-smp-lab', self.sha, 45, True)

    def test_staging(self):
        for case in ('dry', 'pending', 'changed', 'different', 'upload'):
            current = self.draft | {'body': 'other'} if case == 'changed' else self.draft
            with self.subTest(case=case), patch.object(release, 'api', side_effect=[
                self.draft, current, self.draft | {'assets': [{}, {}]}
            ]), patch.object(release, 'workflow'), patch.object(release, 'verify'), \
                patch.object(release, 'check', return_value=('v1.0.0','digest')), \
                patch.object(release, 'ready', return_value=None if case == 'pending' else
                             {'id': 42, 'digest': 'abc'}), \
                patch.object(release, 'extract', side_effect=lambda a, d, p:
                             self.make(p, b'other' if case == 'different' else b'tested')), \
                patch.object(release.subprocess, 'run') as run:
                if case in ('pending', 'different', 'changed'):
                    with self.assertRaises(ValueError):
                        release.stage(*self.args, True)
                else:
                    release.stage(*self.args, case != 'dry')
                uploads = [c.args[0] for c in run.call_args_list if 'upload' in c.args[0]]
                self.assertEqual(len(uploads), int(case == 'upload'))
                for command in uploads:
                    self.assertNotIn('--clobber', command)
