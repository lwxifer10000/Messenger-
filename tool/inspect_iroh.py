"""Measure APK entries and require all messaging runtimes for this test build."""
from pathlib import Path
import os
import sys
import zipfile


def inspect(path, without_iroh=False):
    with zipfile.ZipFile(path) as apk:
        entries = apk.infolist()
        names = {e.filename for e in entries}
        if len(entries) != len(names):
            raise ValueError("Duplicate APK entries")
        libs = [e for e in entries if e.filename.startswith('lib/') and e.filename.endswith('.so')]
        if any(not e.filename.startswith('lib/arm64-v8a/') for e in libs):
            raise ValueError('Unexpected architecture')
        required = {'libapp.so', 'libflutter.so', 'libirohdart_ffi.so',
                    'libsimplex.so', 'libtor.so', 'libsignal_jni.so'}
        if without_iroh:
            required.remove('libirohdart_ffi.so')
            if any('iroh' in name.lower() for name in names):
                raise ValueError('Unexpected Iroh runtime')
        missing = required - {Path(e.filename).name for e in libs}
        if missing:
            raise ValueError(f'Missing libraries {missing}')
        if 'lib/arm64-v8a/liblkjingle_peerconnection_so.so' not in names:
            raise ValueError('Missing WebRTC')
        saved = sum(e.file_size - e.compress_size for e in libs)
        if saved <= 0:
            raise ValueError('Native compression missing')
        lines = [f'APK {Path(path).stat().st_size:,} bytes, native compression saved {saved:,} bytes',
                 '', '| Entry | Original | Packed |','|---|---:|---:|']
        for e in sorted(entries, key=lambda e: -e.file_size)[:22]:
            lines.append(f'| {e.filename} | {e.file_size} | {e.compress_size} |')
        return '\n'.join(lines)


if __name__ == '__main__':
    report = inspect(sys.argv[1], '--without-iroh' in sys.argv)
    print(report)
    if os.getenv('GITHUB_STEP_SUMMARY'):
        with open(os.environ['GITHUB_STEP_SUMMARY'], 'a') as f:
            print(report, file=f)
