#!/bin/bash
# Publish an approved GitHub draft, then update the release guide on main.
set -euo pipefail

if [[ $# != 1 ]] || { [[ "$1" != --sync-only ]] && ! [[ "$1" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+$ ]]; }; then
    echo "Usage: bash scripts/publish-public-release.sh <release-tag> | --sync-only" >&2
    exit 2
fi
tag=$1
repo=MrFam0s/blitz-mac
export GH_HOST=github.com
script_dir=$(cd "$(dirname "$0")" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
git clone --quiet --single-branch --branch main "https://github.com/$repo.git" "$scratch/checkout"
cd "$scratch/checkout"
latest="$scratch/latest.json"

prepare_target() {
    # Bash disables errexit inside command substitutions by default.
    set -e
    git fetch --quiet --tags origin main
    gh api "repos/$repo/releases/latest" > "$latest"
    gh api "repos/$repo/releases/$release_id" > "$scratch/candidate.json"
    python3 - "$tag" "$repo" "$scratch" "$release_id" <<'PY'
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

tag, repo, directory, release_id = sys.argv[1:]
scratch = Path(directory)
release = json.loads((scratch / "candidate.json").read_bytes())
latest = json.loads((scratch / "latest.json").read_bytes())

def require(condition, message):
    if not condition:
        raise SystemExit(message)

def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()

require(str(release.get("id")) == release_id and release.get("tag_name") == tag, "Release ID or tag mismatch.")
require(release.get("prerelease") is False, "Refusing to promote a prerelease.")
latest_tag = latest.get("tag_name")
require(latest.get("draft") is False and latest.get("prerelease") is False
        and isinstance(latest_tag, str) and re.fullmatch(r"v?[0-9]+\.[0-9]+\.[0-9]+", latest_tag),
        "Could not identify the latest stable release.")
if release.get("draft") is False:
    require(latest_tag == tag and str(latest.get("id")) == release_id,
            "This published release is not the latest. Use --sync-only to update the guide.")
    sys.exit(0)
require(release.get("draft") is True, "Missing draft status.")
version = tag.removeprefix("v")

sha = release.get("target_commitish")
require(isinstance(sha, str) and re.fullmatch(r"[a-f0-9]{40}", sha),
        "The draft must target the full tested commit SHA.")
require(subprocess.run(["git", "merge-base", "--is-ancestor", sha, "origin/main"]).returncode == 0,
        "The draft commit is not on the fork's main branch.")
ref = f"refs/tags/{tag}"
if subprocess.run(["git", "show-ref", "--verify", "--quiet", ref]).returncode == 0:
    require(git("rev-parse", f"{ref}^{{commit}}") == sha, "Existing tag points to another commit.")
package = json.loads(git("show", f"{sha}:package.json"))
require(package.get("version") == version and re.fullmatch(r"[1-9][0-9]*", str(package.get("buildNumber"))),
        "The draft commit has a different package version or an invalid build number.")
latest_version = latest_tag.removeprefix("v")
if version == latest_version:
    previous = json.loads(git("show", f"refs/tags/{latest_tag}:package.json"))
    require(tag != latest_tag and previous.get("version") == latest_version
            and re.fullmatch(r"[1-9][0-9]*", str(previous.get("buildNumber")))
            and int(package["buildNumber"]) > int(previous["buildNumber"]),
            "A release of the same version requires a separate tag and a higher build number.")
else:
    require(tuple(map(int, version.split("."))) > tuple(map(int, latest_version.split("."))),
            "Refusing to promote an older version.")

dmg = f"BlitzNeo-{version}-arm64.dmg"
assets = release.get("assets", [])
require(isinstance(assets, list) and len(assets) == 2 and
        {asset["name"] for asset in assets} == {dmg, "SHA256SUMS"},
        "Expected only the versioned arm64 DMG and SHA256SUMS.")
for asset in assets:
    require(asset.get("state") == "uploaded" and type(asset.get("size")) is int and asset["size"] > 0
            and re.fullmatch(r"sha256:[0-9a-f]{64}", asset.get("digest") or ""),
            f"Incomplete upload or missing GitHub digest for {asset['name']}.")
digests = {a["name"]: a["digest"].removeprefix("sha256:") for a in assets}

def snapshot(item):
    fields = ("id", "tag_name", "target_commitish", "draft", "prerelease", "name", "body", "updated_at")
    asset_fields = ("name", "id", "state", "size", "digest", "updated_at")
    return [[item.get(k) for k in fields],
            sorted([[a.get(k) for k in asset_fields] for a in item["assets"]], key=lambda asset: asset[0])]

reviewed = scratch / "reviewed.json"
current = [snapshot(release), snapshot(latest)]
if reviewed.exists():
    require(json.loads(reviewed.read_bytes()) == current, "Release preparation changed. Review it before publishing.")
else:
    checksums = scratch / "SHA256SUMS"
    subprocess.run(["gh", "release", "download", tag, "--repo", repo, "--pattern", "SHA256SUMS",
                    "--output", str(checksums)], check=True)
    data = checksums.read_bytes()
    require(hashlib.sha256(data).hexdigest() == digests["SHA256SUMS"], "Checksum file digest mismatch.")
    require(re.fullmatch(digests[dmg] + r" [ *]" + re.escape(dmg) + r"(?:\r?\n)?", data.decode("ascii")),
            "SHA256SUMS does not match the uploaded DMG.")
    reviewed.write_text(json.dumps(current))
print(sha)
PY
}

if [[ "$tag" != --sync-only ]]; then
    release_id=$(gh release view "$tag" --repo "$repo" --json databaseId --jq .databaseId)
    [[ "$release_id" =~ ^[1-9][0-9]*$ ]] || { echo 'Missing GitHub release ID.' >&2; exit 1; }
    # An empty target means another publisher already completed this release.
    target=$(prepare_target)
    if [[ -n "$target" ]]; then
        target=$(prepare_target)
    fi
    if [[ -n "$target" ]]; then
        gh api --method PATCH "repos/$repo/releases/$release_id" -F draft=false -F prerelease=false \
            -f make_latest=true -f "target_commitish=$target" > /dev/null
        for poll in 1 2 3; do
            if gh api "repos/$repo/releases/$release_id" > "$scratch/published.json" &&
                gh api "repos/$repo/releases/latest" > "$latest" &&
                python3 - "$release_id" "$tag" "$scratch/published.json" "$latest" <<'PY'
import json, sys
for path in sys.argv[3:]:
    with open(path) as source:
        release = json.load(source)
    if (str(release.get("id")) != sys.argv[1] or release.get("tag_name") != sys.argv[2]
            or release.get("draft") is not False or release.get("prerelease") is not False):
        sys.exit(1)
PY
            then
                break
            fi
            if [[ "$poll" == 3 ]]; then
                echo "GitHub has not confirmed $tag as the latest regular release. Check it before retrying." >&2
                exit 1
            fi
            sleep 2
        done
        git fetch --quiet --tags origin main
        if [[ "$(git rev-parse --verify "refs/tags/$tag^{commit}")" != "$target" ]]; then
            echo "Published tag verification failed for $tag. Inspect the release before continuing." >&2
            exit 1
        fi
    fi
fi

document=docs/public-release.md
for attempt in 1 2 3; do
    gh api "repos/$repo/releases/latest" > "$latest"
    git fetch --quiet --tags origin refs/heads/main:refs/remotes/origin/main
    git switch --quiet --detach origin/main
    base=$(git rev-parse HEAD)
    python3 -B "$script_dir/sync-public-release-doc.py" --repo-root "$PWD" "$latest"
    if git diff --quiet -- "$document"; then
        exit 0
    fi
    git commit -m 'docs: sync current public release' -- "$document"
    if git push origin HEAD:refs/heads/main; then
        exit 0
    fi
    remote_head=$(git ls-remote --exit-code origin refs/heads/main | cut -f1)
    if [[ "$remote_head" == "$base" || "$attempt" == 3 ]]; then
        echo 'Documentation push failed. Re-run with --sync-only after resolving the push error.' >&2
        exit 1
    fi
    echo 'Main advanced. Checking the latest release again.'
done
