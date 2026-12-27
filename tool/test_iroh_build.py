import unittest
import tempfile
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED
from inspect_iroh import inspect
from wait_iroh_checks import state


class IrohBuildTest(unittest.TestCase):
    def test_exact_ref(self):
        run = dict(id=1, head_branch='lab', head_sha='abc', head_repository={'full_name': 'repo'},
                   event='push', status='completed', conclusion='success', html_url='run')
        self.assertEqual(state([run], 'repo', 'lab', 'abc'), 'success')
        for field in ['head_branch', 'head_sha', 'event']:
            self.assertEqual(state([{**run, field:'other'}], 'repo', 'lab', 'abc'), 'pending')
        with self.assertRaises(ValueError):
            state([run, {**run, 'id': 2, 'conclusion': 'cancelled'}], 'repo', 'lab', 'abc')

    def test_abi_and_runtime(self):
        with tempfile.TemporaryDirectory() as work:
            apk = Path(work)/'test.apk'
            with ZipFile(apk, 'w', compression=ZIP_DEFLATED) as z:
                for name in ('app','flutter','signal_jni','lkjingle_peerconnection_so',
                             'simplex','irohdart_ffi'):
                    z.writestr(f'lib/arm64-v8a/lib{name}.so', bytes(1024))
            with self.assertRaises(ValueError):
                inspect(apk)
            with ZipFile(apk,'a') as z:
                z.writestr('lib/arm64-v8a/libtor.so', b'x')
            self.assertIn('compression saved', inspect(apk))
            with ZipFile(apk, 'a') as z:
                z.writestr('lib/x86/libapp.so', b'x')
            with self.assertRaises(ValueError):
                inspect(apk)
