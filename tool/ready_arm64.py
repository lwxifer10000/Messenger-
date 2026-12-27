"""Prepare the exact unsigned candidate after both CI runs, outside the signer."""
import argparse
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time

from ci_reuse_arm64 import APK, REPO, api, candidate, extract


def green(workflow, branch, sha):
    runs = api(f'actions/workflows/{workflow}.yml/runs?event=push&head_sha={sha}')
    matching = [r for r in runs['workflow_runs']
                if r['head_sha'] == sha and r['head_branch'] == branch
                and r['head_repository']['full_name'] == REPO]
    if not matching:
        return None
    run = max(matching, key=lambda r: r['id'])
    if run['status'] != 'completed':
        return None
    if run['conclusion'] != 'success':
        raise RuntimeError(f"{workflow}: {run['conclusion']}")
    return run['id']


def ready(branch, sha):
    build = green('android-arm64', branch, sha)
    tests = green('communications', branch, sha)
    if not (build and tests):
        return None
    artifact = candidate(sha, branch)
    if not artifact or artifact['workflow_run']['id'] != build:
        raise RuntimeError('Missing, ambiguous or stale artifact')
    return artifact


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('branch')
    parser.add_argument('sha')
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    if not re.fullmatch('build/messenger-[a-zA-Z0-9._-]+', args.branch):
        parser.error('Expected build/messenger-*')
    if not re.fullmatch('[a-f0-9]{40}', args.sha):
        parser.error('Expected a full commit SHA')
    deadline = time.monotonic() + 3600
    while not (artifact := ready(args.branch, args.sha)):
        if time.monotonic() >= deadline:
            raise TimeoutError('No verified candidate in one hour')
        time.sleep(15)
    with tempfile.TemporaryDirectory() as td:
        archive = Path(td) / 'candidate.zip'
        apk = Path(td) / APK
        with archive.open('wb') as out:
            subprocess.run(['gh', 'api', f"repos/{REPO}/actions/artifacts/{int(artifact['id'])}/zip"],
                           stdout=out, check=True, timeout=180)
        extract(archive, artifact['digest'], apk)
        if (ready(args.branch, args.sha) or {}).get('id') != artifact['id']:
            raise RuntimeError('CI changed during download')
        with apk.open('rb') as src, args.output.open('xb') as dest:
            shutil.copyfileobj(src, dest)
    print('Unsigned candidate:', args.output, args.sha, artifact['digest'])


if __name__ == '__main__':
    main()
