"""Require successful test runs for this exact push, without write access."""
import json
import os
import subprocess
import time


def state(runs, repo, branch, revision):
    eligible = [r for r in runs if r['head_branch'] == branch and
                r['head_sha'] == revision and r['head_repository']['full_name'] == repo
                and r['event'] == 'push']
    if not eligible:
        return 'pending'
    run = max(eligible, key=lambda r: r['id'])
    if run['status'] != 'completed':
        return 'pending'
    if run['conclusion'] != 'success':
        raise ValueError(f"Unsuccessful check {run['html_url']}")
    return 'success'


def main():
    repo = os.environ['GITHUB_REPOSITORY']
    branch = os.environ['GITHUB_REF_NAME']
    sha = os.environ['GITHUB_SHA']
    if repo != 'lwxifer10000/Messenger-' or branch != 'lab/messenger-test-185':
        raise SystemExit('Not a test push')
    deadline = time.monotonic() + 1800
    while time.monotonic() < deadline:
        url = f'repos/{repo}/actions/runs?event=push&head_sha={sha}'
        runs = json.loads(subprocess.check_output(['gh', 'api', url], timeout=30))
        results = []
        for workflow in ('communications', 'iroh-lab', 'native-loopback'):
            matches = [r for r in runs['workflow_runs']
                       if r['path'] == f'.github/workflows/{workflow}.yml']
            results.append(state(matches, repo, branch, sha))
        if results == ['success'] * 3:
            print('Regression, QUIC and native relay runs passed for', sha)
            return
        time.sleep(20)
    raise SystemExit('Missing green checks')


if __name__ == '__main__':
    main()
