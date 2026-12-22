"""Offline gate for the GitHub release JSON, signed ARM64 APK and checksum asset.

Use --draft before publishing, then repeat against the public response and
downloaded files without --draft. Run verify_signed_update.py separately.
"""
import argparse
import json
from pathlib import Path
import re

from release_inventory import digest

BASE = "https://github.com/lwxifer10000/Messenger-/releases/download"


def check(release, apk, sums, *, draft=False, beta=False):
    tag = release.get("tag_name", "")
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
        raise ValueError("Invalid version tag")
    if release.get("draft") is not draft or release.get("prerelease") is not beta:
        raise ValueError("Unexpected visibility or update channel")
    name = f"Messenger-{tag}-arm64-v8a.apk"
    if apk.name != name or sums.name != f"SHA256SUMS-{tag[1:]}.txt":
        raise ValueError("Unexpected file name for tag")
    body = release["body"]
    if "<!-- messenger-abi -->" not in body:
        raise ValueError("Launcher would request the generic APK")
    hashes = {}
    asset_tag = None
    for path in (apk, sums):
        matches = [a for a in release["assets"] if a.get("name") == path.name]
        if len(matches) != 1:
            raise ValueError("Expected one asset per file")
        asset = matches[0]
        url = asset.get("browser_download_url")
        # GitHub assigns a temporary asset path until the draft is published.
        if asset_tag is None:
            asset_tag = tag
            if draft and isinstance(url, str):
                temp = re.fullmatch(re.escape(BASE) + r"/(untagged-[0-9a-f]{8,64})/"
                                    + re.escape(path.name), url)
                if temp:
                    asset_tag = temp[1]
        if url != f"{BASE}/{asset_tag}/{path.name}":
            raise ValueError("Noncanonical download URL")
        if (asset.get("state") != "uploaded" or path.stat().st_size == 0
                or asset.get("size") != path.stat().st_size):
            raise ValueError("Incomplete upload")
        with path.open("rb") as stream:
            hashes[path.name] = digest(stream)
        if asset.get("digest") != "sha256:" + hashes[path.name]:
            raise ValueError("GitHub digest does not match local file")
    for source in (body, sums.read_text(encoding="utf-8")):
        records = [parts[0].lower() for line in source.splitlines()
                   if len(parts := line.split()) == 2 and parts[1] == name]
        if records != [hashes[name]]:
            raise ValueError("Ambiguous, missing or incorrect APK checksum")
    return tag, hashes[name]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("metadata", "apk", "checksums"):
        parser.add_argument(key, type=Path)
    parser.add_argument("--draft", action="store_true")
    parser.add_argument("--beta", action="store_true")
    args = parser.parse_args()
    print(*check(json.loads(args.metadata.read_text(encoding="utf-8")),
                 args.apk, args.checksums, draft=args.draft, beta=args.beta))
