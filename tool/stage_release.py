"""Check an ARM64 release, optionally upload both files to its empty draft.

This command cannot sign, create tags, publish, overwrite or delete assets.
Use in a clean trusted release checkout, after signing outside Actions.
"""
import argparse
from pathlib import Path
import re
import subprocess
import tempfile
from zipfile import ZipFile

from check_update_assets import check
from ci_reuse_arm64 import REPO, api, extract
from prepare_attachment import workflow
from ready_arm64 import ready
from release_inventory import digest
from verify_signed_update import verify


def payload(path):
    result = {}
    with ZipFile(path) as archive:
        for entry in archive.infolist():
            name = entry.filename
            if re.fullmatch(r'META-INF/(MANIFEST\.MF|[^/]+\.(?:SF|RSA|DSA|EC))', name, re.I):
                continue
            if name in result:
                raise ValueError('Duplicate payload entry')
            with archive.open(entry) as data:
                result[name] = digest(data)
    if 'classes.dex' not in result:
        raise ValueError('Missing application code')
    return result


def stage(previous, apk, sums, branch, revision, draft_id, upload):
    if (not re.fullmatch(r'build/messenger-[a-zA-Z0-9._-]+', branch)
            or branch.startswith('build/messenger-smp-')
            or not re.fullmatch('[a-f0-9]{40}', revision) or draft_id < 1):
        raise ValueError('Invalid release branch, revision or draft')
    endpoint = f'releases/{draft_id}'
    draft = api(endpoint)
    if draft['id'] != draft_id or draft['target_commitish'] != revision:
        raise ValueError('Draft does not target checked-out commit')
    workflow(apk, sums, draft, revision)  # same validation as the split uploader
    artifact = ready(branch, revision)
    if not artifact:
        raise ValueError('Build or regressions still pending')
    verify(previous, apk)
    with apk.open('rb') as signed:
        signed_hash = digest(signed)
    with tempfile.TemporaryDirectory() as td:
        archive, unsigned = Path(td)/'source.zip', Path(td)/'unsigned.apk'
        with archive.open('wb') as out:
            subprocess.run(['gh', 'api', f"repos/{REPO}/actions/artifacts/{int(artifact['id'])}/zip"],
                           stdout=out, check=True, timeout=180)
        extract(archive, artifact['digest'], unsigned)
        if payload(unsigned) != payload(apk):
            raise ValueError('Signed application differs from tested candidate')
    if not upload:
        print('Checks passed. Draft unchanged.')
        return
    if (ready(branch, revision) or {}).get('id') != artifact['id']:
        raise ValueError('Tested candidate changed')
    current = api(endpoint)
    if any(current[k] != draft[k] for k in ('id', 'target_commitish', 'tag_name', 'body')):
        raise ValueError('Draft changed during checks')
    workflow(apk, sums, current, revision)
    with apk.open('rb') as signed:
        if digest(signed) != signed_hash:
            raise ValueError('Signed APK changed during checks')
    subprocess.run(['gh', 'release', 'upload', draft['tag_name'], str(apk.resolve()),
                    str(sums.resolve()), '--repo', REPO], check=True, timeout=300)
    final = api(endpoint)
    if (final['id'] != draft_id or final['target_commitish'] != revision
            or len(final['assets']) != 2):
        raise ValueError('Unexpected uploaded draft')
    print('Verified draft', *check(final, apk, sums, draft=True))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('previous', 'apk', 'sums'):
        parser.add_argument(name, type=Path)
    parser.add_argument('branch')
    parser.add_argument('draft_id', type=int)
    parser.add_argument('--upload', action='store_true')
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    revision = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip()
    if subprocess.check_output(['git', 'status', '--porcelain', '-uno'], cwd=root):
        parser.error('Modified tracked files in the release checkout')
    stage(args.previous, args.apk, args.sums, args.branch, revision, args.draft_id, args.upload)
