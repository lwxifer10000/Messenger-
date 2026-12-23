import hashlib
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import prepare_attachment as attach


class AttachmentTest(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.root = Path(d.name)
        self.apk = self.root / 'Messenger-v0.66.115-arm64-v8a.apk'
        self.apk.write_bytes(b'0123456789')
        self.sums = self.root / 'SHA256SUMS-0.66.115.txt'
        self.record = hashlib.sha256(self.apk.read_bytes()).hexdigest() + '  ' + self.apk.name
        self.sums.write_text(self.record)
        self.draft = dict(id=45, url='https://api.github.com/repos/lwxifer10000/Messenger-/releases/45',
                          draft=True, prerelease=False, assets=[], tag_name='v0.66.115',
                          target_commitish='f'*40, body='<!-- messenger-abi -->\n'+self.record)

    @patch.object(attach, 'PART_SIZE', 4)
    def test_exact_bytes_and_scope(self):
        folder = self.root / 'parts'
        attach.split(self.apk, folder)
        self.assertEqual(self.apk.read_bytes(), b''.join(p.read_bytes() for p in sorted(folder.iterdir())))
        with self.assertRaises(FileExistsError):
            attach.split(self.apk, folder)
        result = attach.workflow(self.apk, self.sums, self.draft, 'a'*40)
        self.assertIn('cat 000.part 001.part 002.part', result)
        self.assertIn('distribution/attach-0.66.115', result)
        self.assertNotIn('--clobber', result)
        self.assertNotIn('gh release create', result)
        self.assertNotRegex(result, r'@[A-Z_]+@')
        for step in result.split('run: |')[1:]:
            subprocess.run(['bash','-n'], input=step.split('\n      - name:')[0], text=True, check=True)

    def test_reject_unsafe_draft(self):
        for change in (dict(id=46), dict(draft=False), dict(prerelease=True),
                       dict(assets=[{}]), dict(target_commitish='main'), dict(tag_name='v0.66.116'),
                       dict(body=self.record), dict(body=self.draft['body']+'\n'+self.record)):
            with self.assertRaises(ValueError):
                attach.workflow(self.apk, self.sums, self.draft | change, 'a'*40)
        self.apk.write_bytes(b'different')
        with self.assertRaises(ValueError):
            attach.workflow(self.apk, self.sums, self.draft, 'a'*40)
