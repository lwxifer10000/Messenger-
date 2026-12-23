"""Generate a draft-only attachment workflow locally. Never sign, push or publish."""
import argparse
import hashlib
import json
from pathlib import Path
import re

from verify_signed_update import verify

REPO = "lwxifer10000/Messenger-"
PART_SIZE = 60_000_000


def checksum(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def split(apk, folder):
    # Write into a new staging directory. Never replace an existing release.
    folder.mkdir()
    with apk.open('rb') as stream:
        index = 0
        while data := stream.read(PART_SIZE):
            (folder / f'{index:03d}.part').write_bytes(data)
            index += 1


def workflow(apk, sums, draft, revision):
    tag = draft['tag_name']
    target = draft['target_commitish']
    rid = draft['id']
    if (draft['draft'] is not True or draft['prerelease'] is not False
            or draft['assets'] != [] or type(rid) is not int or rid <= 0
            or not re.fullmatch(r'v\d+\.\d+\.\d+', tag, re.ASCII)
            or not all(re.fullmatch('[a-f0-9]{40}', s) for s in (target, revision))
            or draft['url'] != f'https://api.github.com/repos/{REPO}/releases/{rid}'):
        raise ValueError('Expected an empty Messenger draft with immutable revisions')
    v = tag[1:]
    if apk.name != f'Messenger-{tag}-arm64-v8a.apk' or sums.name != f'SHA256SUMS-{v}.txt':
        raise ValueError('Unexpected release asset name')
    digest = checksum(apk)
    for text in [draft['body'], sums.read_text()]:
        if [line.split() for line in text.splitlines() if line.strip().endswith(apk.name)] != [[digest, apk.name]]:
            raise ValueError('Missing or ambiguous checksum')
    if '<!-- messenger-abi -->' not in draft['body']:
        raise ValueError('Missing updater ABI marker')
    count = (apk.stat().st_size + PART_SIZE - 1) // PART_SIZE
    if not 0 < apk.stat().st_size <= 300 * 1024**2:
        raise ValueError('Unsupported APK size')
    params = dict(VERSION=v, APK=apk.name, SUMS=sums.name, RID=str(rid), TARGET=target,
                  REVISION=revision, APK_HASH=digest, SUM_HASH=checksum(sums),
                  PARTS=' '.join(f'{i:03d}.part' for i in range(count)))
    template = Path(__file__).with_name('attach.yml.in').read_text()
    return re.sub(r'@([A-Z_]+)@', lambda m: params[m[1]], template)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('previous', 'apk', 'sums'):
        parser.add_argument(key, type=Path)
    sub = parser.add_subparsers(dest='operation', required=True)
    sub.add_parser('split').add_argument('directory', type=Path)
    render = sub.add_parser('render')
    render.add_argument('draft', type=Path)
    render.add_argument('revision')
    render.add_argument('output', type=Path)
    args = parser.parse_args()
    verify(args.previous, args.apk)
    if args.operation == 'split':
        split(args.apk, args.directory)
        (args.directory / args.sums.name).write_bytes(args.sums.read_bytes())
    else:
        text = workflow(args.apk, args.sums, json.loads(args.draft.read_text()), args.revision)
        with args.output.open('x') as out:
            out.write(text)
