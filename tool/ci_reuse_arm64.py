"""Reuse only a verified unsigned artifact after a golden-only fast-forward."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import zipfile

NAME = "messenger-unsigned-arm64"
APK = "app-full-release.apk"
REPO = "lwxifer10000/Messenger-"


def snapshots_only(changes):
    # git diff --name-status -z --no-renames. Reject additions, type changes,
    # renames and deletions as well as an empty or malformed diff.
    fields = changes.split(b'\0')
    return (len(fields) >= 3 and len(fields) % 2 == 1 and fields[-1] == b''
            and all(status == b'M' and re.fullmatch(rb'test/goldens/[\w.-]+\.png', path)
                    for status, path in zip(fields[::2], fields[1::2])))


def git(*args):
    return subprocess.check_output(['git', *args], timeout=15)


def api(path):
    return json.loads(subprocess.check_output(
        ['gh', 'api', f'repos/{REPO}/{path}'], timeout=20))


def candidate(sha, branch):
    runs = api(f'actions/workflows/android-arm64.yml/runs?event=push&head_sha={sha}')
    for run in runs['workflow_runs']:
        if (run['head_sha'] != sha or run['head_branch'] != branch or
                run['head_repository']['full_name'] != REPO or
                run['status'] != 'completed' or run['conclusion'] != 'success'):
            continue
        artifacts = api(f"actions/runs/{int(run['id'])}/artifacts")['artifacts']
        matches = [a for a in artifacts if a['name'] == NAME and not a['expired']
                   and a['workflow_run']['head_sha'] == sha
                   and a['workflow_run']['id'] == run['id']]
        if len(matches) == 1:
            return matches[0]
    return None


def extract(archive, digest, target):
    with archive.open('rb') as stream:
        if 'sha256:' + hashlib.file_digest(stream, 'sha256').hexdigest() != digest:
            raise ValueError('artifact hash mismatch')
    with zipfile.ZipFile(archive) as z:
        entry, = z.infolist()
        if entry.filename != APK or not 0 < entry.file_size <= 300 * 1024**2:
            raise ValueError('unexpected APK entry')
        data = z.read(entry)
    target.write_bytes(data)


def reuse():
    env = os.environ
    if env['GITHUB_REPOSITORY'] != REPO or env['GITHUB_EVENT_NAME'] != 'push':
        return False
    before = json.loads(Path(env['GITHUB_EVENT_PATH']).read_text())['before']
    if not re.fullmatch('[a-f0-9]{40}', before) or before == '0' * 40:
        return False
    if git('rev-parse', 'HEAD').decode().strip() != env['GITHUB_SHA']:
        return False
    if git('show', '-s', '--format=%P', 'HEAD').decode().strip() != before:
        return False
    if not snapshots_only(git('diff', '--name-status', '--no-renames', '-z', before, 'HEAD')):
        return False
    a = candidate(before, env['GITHUB_REF_NAME'])
    if a is None:
        return False
    with tempfile.TemporaryDirectory() as td:
        archive = Path(td) / 'candidate.zip'
        with archive.open('wb') as out:
            subprocess.run(['gh', 'api', f"repos/{REPO}/actions/artifacts/{int(a['id'])}/zip"],
                           stdout=out, check=True, timeout=90, stderr=subprocess.DEVNULL)
        target = Path('build/app/outputs/flutter-apk') / APK
        target.parent.mkdir(parents=True, exist_ok=True)
        extract(archive, a['digest'], target)
    print(f"Verified Android run {a['workflow_run']['id']} for {before}, {a['digest']}")
    return True


if __name__ == '__main__':
    try:
        hit = reuse()
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError,
            zipfile.BadZipFile) as exc:
        print(f'::warning::Cannot reuse ({type(exc).__name__}). Running a clean build.')
        hit = False
    with open(os.environ['GITHUB_OUTPUT'], 'a') as output:
        print(f'reused={str(hit).lower()}', file=output)
