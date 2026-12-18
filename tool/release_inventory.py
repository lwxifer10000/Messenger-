#!/usr/bin/env python3
"""CycloneDX inventory. Distinguish declared inputs from observed APK files."""
import argparse
import hashlib
import json
from pathlib import Path
import re
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]


def digest(stream):
    h = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
        h.update(chunk)
    return h.hexdigest()


def component(name, origin, version=None, sha=None, kind="library"):
    entry = {"name": name, "type": kind, "properties": [
        {"name": "messenger:source", "value": origin}
    ]}
    if version:
        entry["version"] = version
    if sha:
        entry["hashes"] = [{"alg": "SHA-256", "content": sha}]
    return entry


def resolved_modules(report):
    """Read the selected versions, excluding plugin projects and constraints."""
    text = report.read_text()
    marker = "fullReleaseRuntimeClasspath - "
    if marker not in text or " FAILED" in text or "BUILD SUCCESSFUL" not in text:
        raise ValueError("Incomplete fullReleaseRuntimeClasspath report")
    modules = {}
    for line in text.split(marker, 1)[1].splitlines():
        if "--- " not in line or " (c)" in line:
            continue
        spec = line.split("--- ", 1)[1].split(" (", 1)[0]
        if spec.startswith("project "):
            continue
        requested, _, selected = spec.partition(" -> ")
        parts = requested.split(":")
        if selected:
            parts = selected.split(":") if ":" in selected else parts[:2] + [selected]
        if len(parts) != 3 or not all(re.fullmatch(r"[a-zA-Z0-9._-]+", x) for x in parts):
            raise ValueError("Unexpected Gradle coordinate: " + spec)
        name = ":".join(parts[:2])
        if modules.setdefault(name, parts[2]) != parts[2]:
            raise ValueError("Conflicting resolved versions for " + name)
    if not modules:
        raise ValueError("Empty Gradle graph")
    return sorted(modules.items())


def inventory(apk, base=None, runtime=None):
    raw = (ROOT / "pubspec.yaml").read_text()
    version = re.search(r"^version: (\S+)$", raw, re.M)[1]
    with apk.open("rb") as stream:
        app = component("org.meshchat.messenger", "APK", version, digest(stream), "application")
    if base:
        with base.open("rb") as stream:
            app["properties"].append({"name": "messenger:base-sha256", "value": digest(stream)})
    components = []
    # pub's generated lock file includes transitive, dev and SDK packages.
    lock = (ROOT / "pubspec.lock").read_text().split("\nsdks:")[0]
    packages = re.split(r"^  ([a-z0-9_]+):\s*$", lock, flags=re.M)
    if len(packages) < 3 or len(packages) // 2 != lock.count("\n    version:"):
        raise ValueError("Unrecognized pubspec.lock format")
    for name, spec in zip(packages[1::2], packages[2::2]):
        ver = re.search(r'    version: "?([^"\s]+)', spec)[1]
        sha = re.search(r'      sha256: "?([0-9a-f]{64})', spec)
        if "source: hosted" in spec and not sha:
            raise ValueError("Missing hosted package digest for " + name)
        components.append(component(name, "pubspec.lock", ver, sha and sha[1]))
    gradle = (ROOT / "android/app/build.gradle").read_text()
    for scope, name, ver in re.findall(
            r'^\s*(implementation|coreLibraryDesugaring|testImplementation|testRuntimeOnly) "([^":]+:[^":]+):([^"]+)"',
            gradle, re.M):
        if any(char in ver for char in "+[$,("):
            raise ValueError("Dynamic version for " + name)
        components.append(component(name, "Gradle declaration " + scope, ver))
    if runtime:
        for name, version in resolved_modules(runtime):
            components.append(component(name, "fullReleaseRuntimeClasspath", version))
    with ZipFile(apk) as archive:
        if len(archive.namelist()) != len(set(archive.namelist())):
            raise ValueError("Duplicate APK paths")
        for name in sorted(archive.namelist()):
            if not name.endswith((".so", ".dex")):
                continue
            with archive.open(name) as stream:
                sha = digest(stream)
            components.append(component(name, "APK entry", sha=sha, kind="file"))
    return {"bomFormat": "CycloneDX", "specVersion": "1.5", "version": 1,
            "metadata": {"component": app}, "components": components}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    parser.add_argument("--base", type=Path, help="previous APK, when reusing binary entries")
    parser.add_argument("--runtime", type=Path, help="Gradle fullReleaseRuntimeClasspath report")
    args = parser.parse_args()
    print(json.dumps(inventory(args.apk, args.base, args.runtime), indent=2))
