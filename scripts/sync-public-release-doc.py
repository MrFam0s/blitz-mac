#!/usr/bin/env python3
"""Update the public release guide from GitHub's latest release and its exact tag."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


START = "<!-- current-release:start -->"
END = "<!-- current-release:end -->"
VERSION = r"[0-9]+\.[0-9]+\.[0-9]+"


def published_version(release):
    if not isinstance(release, dict):
        raise ValueError("Expected a GitHub release object")
    tag = release.get("tag_name")
    if release.get("draft") is not False or release.get("prerelease") is not False:
        raise ValueError("Expected a published stable release")
    if not isinstance(tag, str) or not re.fullmatch("v?" + VERSION, tag):
        raise ValueError(f"Unexpected release tag: {tag!r}")
    return tag.removeprefix("v")


def update_document(document, release, package, asc_build_script):
    version = published_version(release)
    if package.get("version") != version:
        raise ValueError("The tag and package.json versions differ")
    build = str(package.get("buildNumber"))
    if not re.fullmatch(r"[1-9][0-9]*", build):
        raise ValueError("Missing or invalid build number in the tagged package.json")
    pins = re.findall(r'^ASC_VERSION="([^"]*)"$', asc_build_script, re.MULTILINE)
    if len(pins) != 1 or not re.fullmatch(VERSION, pins[0]):
        raise ValueError("Expected one stable ASC version in the tagged build script")

    dmg = f"BlitzNeo-{version}-arm64.dmg"
    assets = release.get("assets")
    if not isinstance(assets, list):
        raise ValueError("Expected a list of release assets")
    matches = [asset for asset in assets if isinstance(asset, dict) and asset.get("name") == dmg]
    if len(matches) != 1:
        raise ValueError(f"Expected one release asset named {dmg}")
    asset = matches[0]
    size = asset.get("size")
    if asset.get("state") != "uploaded" or type(size) is not int or size <= 0:
        raise ValueError(f"Expected a completed upload of {dmg}")

    if document.count(START) != 1 or document.count(END) != 1 or document.index(END) < document.index(START):
        raise ValueError("Expected one marked current-release section in docs/public-release.md")
    prefix, _, rest = document.partition(START)
    _, _, suffix = rest.partition(END)
    section = (f"The current public release is **{version}, build {build}**, with ASC {pins[0]}.\n"
               "Use this path from the repository root to reference the published DMG.\n\n"
               f'```bash\ndmg="build/public/{version}-build{build}/{dmg}"\n```')
    return f"{prefix}{START}\n{section}\n{END}{suffix}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("release_json", type=Path, help="response from GitHub's releases/latest REST endpoint")
    parser.add_argument("--check", action="store_true", help="report stale documentation without changing it")
    parser.add_argument("--repo-root", type=Path, default=Path(__file__).resolve().parents[1],
                        help="checkout containing the release tag and the documentation to update")
    args = parser.parse_args()
    root = args.repo_root.resolve()
    path = root / "docs/public-release.md"
    try:
        release = json.loads(args.release_json.read_bytes())
        published_version(release)
        tag = release["tag_name"]

        def tagged_file(name):
            return subprocess.check_output(["git", "show", f"refs/tags/{tag}:{name}"], cwd=root, text=True)

        original = path.read_bytes().decode("utf-8")
        updated = update_document(original, release, json.loads(tagged_file("package.json")),
                                  tagged_file("scripts/build-asc-helper.sh"))
        if updated == original:
            print(f"Release documentation already matches {tag}.")
            return
        if args.check:
            parser.exit(1, f"Release documentation differs from {tag}.\n")
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as output:
            temporary = Path(output.name)
        try:
            temporary.write_bytes(updated.encode("utf-8"))
            shutil.copymode(path, temporary)
            os.replace(temporary, path)
        finally:
            temporary.unlink(missing_ok=True)
        print(f"Updated release documentation for {tag}.")
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Cannot synchronize release documentation: {error}\n")


if __name__ == "__main__":
    main()
